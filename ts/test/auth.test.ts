// SPDX-License-Identifier: GPL-3.0
// Contract tests for the bridge's own sign-in: the address it hands out, the
// answer it accepts, the vendored flow it runs, and the sign-out it runs.
//
// Run with: npm test

// MUST load the test's own data folder before the shims
import './data_folder';
// MUST load shims before any MALSync vendor imports
import '../src/shim/index';

import assert from 'node:assert/strict';
import test from 'node:test';

import * as auth from '../src/routes/auth';
import * as settings from '../src/routes/settings';
import { api } from '../src/shim/api';

test('signing out of a named service leaves the service the app is set to alone', async (t) => {
  // A service may be signed out without being the one the app shows, so all of
  // a reader's sign-ins can be cleared one by one. Only the named service's own
  // keys go: the selected one keeps its token and refresh, and the selection
  // itself does not move.
  const keys = ['syncMode', 'anilistToken', 'malToken', 'malRefresh'];
  const before = keys.map(key => settings.handleSettingsGet({ key }).value);
  t.after(() => {
    keys.forEach((key, i) => settings.handleSettingsSet({ key, value: before[i] }));
  });
  settings.handleSettingsSet({ key: 'syncMode', value: 'MAL' });
  settings.handleSettingsSet({ key: 'anilistToken', value: 'signed-in' });
  settings.handleSettingsSet({ key: 'malToken', value: 'signed-in' });
  settings.handleSettingsSet({ key: 'malRefresh', value: 'refresh' });

  const answer = await auth.handleAuthLogout({ provider: 'anilist' });
  assert.equal(answer.status, 'ok');
  assert.equal(settings.handleSettingsGet({ key: 'anilistToken' }).value, '');
  assert.equal(settings.handleSettingsGet({ key: 'malToken' }).value, 'signed-in');
  assert.equal(settings.handleSettingsGet({ key: 'malRefresh' }).value, 'refresh');
  assert.equal(settings.handleSettingsGet({ key: 'syncMode' }).value, 'MAL');

  // A service the tracker does not know is still refused.
  await assert.rejects(auth.handleAuthLogout({ provider: 'not-a-service' }));
  // A service with no sign-in answers cleanly, and changes nothing.
  const empty = await auth.handleAuthLogout({ provider: 'simkl' });
  assert.equal(empty.status, 'ok');
  assert.equal(settings.handleSettingsGet({ key: 'malToken' }).value, 'signed-in');
});

test('services this bridge cannot finish still refuse without an address', async () => {
  for (const provider of ['kitsu', 'simkl', 'shikimori', 'mangabaka']) {
    const answer = await auth.handleAuthGetUrl({ provider });
    assert.equal(answer.url, undefined, `${provider} still hands out an address`);
    assert.equal(typeof answer.error, 'string', `${provider} says no line`);
  }
});

test('MyAnimeList begin returns the vendored PKCE authorize address', async () => {
  const begun = await auth.handleAuthBegin({ provider: 'mal' });
  assert.equal(begun.provider, 'mal');
  assert.equal(begun.redirectUri, 'https://malsync.moe/mal/oauth');
  assert.equal(begun.port, undefined);
  assert.equal(typeof begun.state, 'string');
  assert.ok((begun.state as string).length > 0);

  const url = new URL(String(begun.url));
  assert.equal(url.origin + url.pathname, 'https://myanimelist.net/v1/oauth2/authorize');
  assert.equal(url.searchParams.get('client_id'), '10093a3f9f0174b6b5577c40e9accdae');
  assert.equal(url.searchParams.get('response_type'), 'code');
  assert.equal(url.searchParams.get('code_challenge_method'), 'plain');
  assert.ok((url.searchParams.get('code_challenge') ?? '').length >= 43);
  assert.ok((url.searchParams.get('state') ?? '').length > 0);
});

test('AniList begin returns the vendored provider authentication address', async () => {
  const begun = await auth.handleAuthBegin({ provider: 'anilist' });
  assert.equal(begun.provider, 'anilist');
  assert.equal(begun.redirectUri, 'https://malsync.moe/anilist/oauth');
  assert.equal(begun.port, undefined);
  assert.equal(typeof begun.state, 'string');
  assert.ok((begun.state as string).length > 0);

  const url = new URL(String(begun.url));
  assert.equal(url.origin + url.pathname, 'https://anilist.co/api/v2/oauth/authorize');
  assert.equal(url.searchParams.get('client_id'), '1487');
  assert.equal(url.searchParams.get('response_type'), 'token');

  const viaGetUrl = await auth.handleAuthGetUrl({ provider: 'anilist' });
  assert.equal(viaGetUrl.url, begun.url);
});

test('MyAnimeList refuses a wrong or missing state', async () => {
  const begun = await auth.handleAuthBegin({ provider: 'mal' });
  const wrong = await auth.handleAuthComplete({
    provider: 'mal',
    callbackUrl: 'https://malsync.moe/mal/oauth?code=abc&state=whatever',
    state: 'not-the-state',
  });
  assert.equal(wrong.status, 'error');
  assert.equal(wrong.error, 'The sign-in came back for a request this app did not make.');

  const missing = await auth.handleAuthComplete({
    provider: 'mal',
    callbackUrl: 'https://malsync.moe/mal/oauth?code=abc&state=whatever',
    state: begun.state,
  });
  assert.equal(missing.status, 'error');
  assert.equal(missing.error, 'No sign-in to MyAnimeList was started from this app.');
});

test('AniList refuses a wrong or missing state', async () => {
  const begun = await auth.handleAuthBegin({ provider: 'anilist' });
  const wrong = await auth.handleAuthComplete({
    provider: 'anilist',
    callbackUrl: 'https://malsync.moe/anilist/oauth#access_token=abc',
    state: 'not-the-state',
  });
  assert.equal(wrong.status, 'error');
  assert.equal(wrong.error, 'The sign-in came back for a request this app did not make.');

  const missing = await auth.handleAuthComplete({
    provider: 'anilist',
    callbackUrl: 'https://malsync.moe/anilist/oauth#access_token=abc',
    state: begun.state,
  });
  assert.equal(missing.status, 'error');
  assert.equal(missing.error, 'No sign-in to AniList was started from this app.');
});

test('MyAnimeList complete runs the vendored PKCE exchange and stores its tokens', async (t) => {
  const keys = ['syncMode', 'malToken', 'malRefresh'];
  const before = keys.map(key => settings.handleSettingsGet({ key }).value);
  t.after(() => {
    keys.forEach((key, i) => settings.handleSettingsSet({ key, value: before[i] }));
  });

  const tokenPosts: Record<string, string>[] = [];
  const originalXhr = api.request.xhr;
  api.request.xhr = (async (method: string, url: any) => {
    const address = typeof url === 'string' ? url : url.url;
    if (address === 'https://myanimelist.net/v1/oauth2/token') {
      const body = String(url?.data ?? '');
      tokenPosts.push(Object.fromEntries(new URLSearchParams(body)));
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({
          access_token: 'mal-token',
          refresh_token: 'mal-refresh',
          expires_in: 3600,
        }),
      };
    }
    if (address.startsWith('https://api.myanimelist.net/v2/users/@me')) {
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({
          name: 'mal-user',
          picture: 'https://example.test/mal.png',
        }),
      };
    }
    throw new Error(`unexpected xhr ${method} ${address}`);
  }) as typeof api.request.xhr;
  t.after(() => {
    api.request.xhr = originalXhr;
  });

  const begun = await auth.handleAuthBegin({ provider: 'mal' });
  const beginUrl = new URL(String(begun.url));
  const vendorState = beginUrl.searchParams.get('state') || '';
  const challenge = beginUrl.searchParams.get('code_challenge') || '';

  const answer = await auth.handleAuthComplete({
    provider: 'mal',
    callbackUrl: `https://malsync.moe/mal/oauth?code=fake&state=${vendorState}`,
    state: begun.state,
  });

  assert.equal(answer.status, 'ok');
  assert.equal(answer.name, 'mal-user');
  assert.equal(answer.picture, 'https://example.test/mal.png');
  assert.equal(answer.error, null);
  assert.equal(settings.handleSettingsGet({ key: 'malToken' }).value, 'mal-token');
  assert.equal(settings.handleSettingsGet({ key: 'malRefresh' }).value, 'mal-refresh');
  assert.equal(settings.handleSettingsGet({ key: 'syncMode' }).value, 'MAL');

  assert.equal(tokenPosts.length, 1);
  assert.equal(tokenPosts[0].grant_type, 'authorization_code');
  assert.equal(tokenPosts[0].code, 'fake');
  assert.equal(tokenPosts[0].code_verifier, challenge);
  assert.equal(tokenPosts[0].client_id, '10093a3f9f0174b6b5577c40e9accdae');
});

test('AniList complete runs the vendored token handler and stores the token', async (t) => {
  const keys = ['syncMode', 'anilistToken'];
  const before = keys.map(key => settings.handleSettingsGet({ key }).value);
  t.after(() => {
    keys.forEach((key, i) => settings.handleSettingsSet({ key, value: before[i] }));
  });

  const originalXhr = api.request.xhr;
  api.request.xhr = (async (method: string, url: any) => {
    const address = typeof url === 'string' ? url : url.url;
    if (address === 'https://graphql.anilist.co') {
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({
          data: {
            Viewer: {
              name: 'ani-user',
              id: 42,
              avatar: { large: 'https://example.test/ani.png' },
              options: { displayAdultContent: false },
              mediaListOptions: { scoreFormat: 'POINT_10' },
            },
          },
        }),
      };
    }
    throw new Error(`unexpected xhr ${method} ${address}`);
  }) as typeof api.request.xhr;
  t.after(() => {
    api.request.xhr = originalXhr;
  });

  const begun = await auth.handleAuthBegin({ provider: 'anilist' });
  const answer = await auth.handleAuthComplete({
    provider: 'anilist',
    callbackUrl:
      'https://malsync.moe/anilist/oauth#access_token=ani-token&token_type=Bearer&expires_in=3600',
    state: begun.state,
  });

  assert.equal(answer.status, 'ok');
  assert.equal(answer.name, 'ani-user');
  assert.equal(answer.picture, 'https://example.test/ani.png');
  assert.equal(answer.error, null);
  assert.equal(settings.handleSettingsGet({ key: 'anilistToken' }).value, 'ani-token');
  assert.equal(settings.handleSettingsGet({ key: 'syncMode' }).value, 'ANILIST');
});
