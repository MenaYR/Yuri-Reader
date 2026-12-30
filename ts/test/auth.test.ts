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

function keepSettings(t: any, keys: string[]): void {
  const before = keys.map(key => settings.handleSettingsGet({ key }).value);
  t.after(() => {
    keys.forEach((key, i) => settings.handleSettingsSet({ key, value: before[i] }));
  });
}

function bodyParams(data: unknown): Record<string, string> {
  return Object.fromEntries(new URLSearchParams(String(data ?? '')));
}

function jsonBody(data: unknown): Record<string, any> {
  if (typeof data === 'string') {
    try {
      return JSON.parse(data);
    } catch {
      return {};
    }
  }
  return (data as Record<string, any>) ?? {};
}

test('Shikimori begin returns the vendored authorize address under shiki or shikimori', async () => {
  const begun = await auth.handleAuthBegin({ provider: 'shiki' });
  assert.equal(begun.provider, 'shiki');
  assert.equal(begun.redirectUri, 'https://malsync.moe/shikimori/oauth');
  assert.equal(typeof begun.state, 'string');
  assert.ok((begun.state as string).length > 0);

  const url = new URL(String(begun.url));
  assert.equal(url.origin + url.pathname, 'https://shikimori.io/oauth/authorize');
  assert.equal(url.searchParams.get('response_type'), 'code');
  assert.equal(url.searchParams.get('redirect_uri'), 'https://malsync.moe/shikimori/oauth');
  assert.ok((url.searchParams.get('client_id') ?? '').length > 0);

  const alias = await auth.handleAuthBegin({ provider: 'shikimori' });
  assert.equal(alias.provider, 'shiki');
  assert.equal(alias.url, begun.url);
  assert.equal(alias.redirectUri, begun.redirectUri);
});

test('Simkl begin returns the vendored provider authentication address', async () => {
  const begun = await auth.handleAuthBegin({ provider: 'simkl' });
  assert.equal(begun.provider, 'simkl');
  assert.equal(begun.redirectUri, 'https://simkl.com/apps/chrome/mal-sync/connected/');
  assert.equal(typeof begun.state, 'string');

  const url = new URL(String(begun.url));
  assert.equal(url.origin + url.pathname, 'https://simkl.com/oauth/authorize');
  assert.equal(url.searchParams.get('response_type'), 'code');
  assert.equal(
    url.searchParams.get('redirect_uri'),
    'https://simkl.com/apps/chrome/mal-sync/connected/',
  );
  assert.ok((url.searchParams.get('client_id') ?? '').length > 0);
});

test('MangaBaka begin returns the vendored PKCE authorize address', async () => {
  const begun = await auth.handleAuthBegin({ provider: 'mangabaka' });
  assert.equal(begun.provider, 'mangabaka');
  assert.equal(begun.redirectUri, 'https://malsync.moe/mangabaka/oauth');
  assert.equal(typeof begun.state, 'string');

  const url = new URL(String(begun.url));
  assert.equal(url.origin + url.pathname, 'https://mangabaka.org/auth/oauth2/authorize');
  assert.equal(url.searchParams.get('response_type'), 'code');
  assert.equal(url.searchParams.get('redirect_uri'), 'https://malsync.moe/mangabaka/oauth');
  assert.equal(url.searchParams.get('code_challenge_method'), 'S256');
  assert.ok((url.searchParams.get('code_challenge') ?? '').length > 0);
  assert.ok((url.searchParams.get('client_id') ?? '').length > 0);
  assert.ok((url.searchParams.get('state') ?? '').length > 0);
});

test('AnimeOshi begin returns the vendored PKCE authorize address', async () => {
  const begun = await auth.handleAuthBegin({ provider: 'animeoshi' });
  assert.equal(begun.provider, 'animeoshi');
  assert.equal(begun.redirectUri, 'https://malsync.moe/animeoshi/oauth');
  assert.equal(typeof begun.state, 'string');

  const url = new URL(String(begun.url));
  assert.equal(url.origin + url.pathname, 'https://www.animeoshi.com/oauth/consent');
  assert.equal(url.searchParams.get('response_type'), 'code');
  assert.equal(url.searchParams.get('redirect_uri'), 'https://malsync.moe/animeoshi/oauth');
  assert.equal(url.searchParams.get('client_id'), 'malsync');
  assert.equal(url.searchParams.get('code_challenge_method'), 'S256');
  assert.ok((url.searchParams.get('code_challenge') ?? '').length > 0);
});

test('Kitsu begin returns the vendored login form', async () => {
  const begun = await auth.handleAuthBegin({ provider: 'kitsu' });
  assert.equal(begun.provider, 'kitsu');
  assert.equal(begun.flow, 'form');
  assert.equal(begun.url, undefined);
  assert.equal(begun.redirectUri, undefined);
  assert.equal(typeof begun.state, 'string');
  assert.ok((begun.state as string).length > 0);
  const html = String(begun.html);
  assert.ok(html.includes('mal-sync-login'));
  assert.ok(html.includes('id="email"'));
  assert.ok(html.includes('id="pass"'));
  assert.ok(html.includes('mal-sync-button'));
});

test('every new service refuses a wrong state', async () => {
  for (const provider of ['shiki', 'simkl', 'mangabaka', 'animeoshi', 'kitsu']) {
    const begun = await auth.handleAuthBegin({ provider });
    const wrong = await auth.handleAuthComplete({
      provider,
      callbackUrl: 'https://malsync.moe/callback?code=abc',
      state: 'not-the-state',
    });
    assert.equal(wrong.status, 'error', `${provider} accepted a wrong state`);
    assert.equal(
      wrong.error,
      'The sign-in came back for a request this app did not make.',
      `${provider} gave an unexpected error`,
    );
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

test('Shikimori complete runs the vendored exchange, stores the token and names the account', async (t) => {
  keepSettings(t, ['syncMode', 'shikiToken', 'shikiOptions']);

  const tokenPosts: Record<string, any>[] = [];
  const originalXhr = api.request.xhr;
  api.request.xhr = (async (method: string, url: any) => {
    const address = typeof url === 'string' ? url : url.url;
    if (address === 'https://shikimori.io/oauth/token') {
      tokenPosts.push(jsonBody(url?.data));
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({
          access_token: 'shiki-token',
          refresh_token: 'shiki-refresh',
        }),
      };
    }
    if (address === 'https://shikimori.io/api/users/whoami') {
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({
          id: 7,
          nickname: 'shiki-user',
          image: { x80: 'https://example.test/shiki.png' },
          url: 'https://shikimori.io/shiki-user',
          locale: 'en',
        }),
      };
    }
    throw new Error(`unexpected xhr ${method} ${address}`);
  }) as typeof api.request.xhr;
  t.after(() => {
    api.request.xhr = originalXhr;
  });

  const begun = await auth.handleAuthBegin({ provider: 'shiki' });
  const answer = await auth.handleAuthComplete({
    provider: 'shiki',
    callbackUrl: 'https://malsync.moe/shikimori/oauth?code=fake-shiki',
    state: begun.state,
  });

  assert.equal(answer.status, 'ok');
  assert.equal(answer.name, 'shiki-user');
  assert.equal(answer.picture, 'https://example.test/shiki.png');
  assert.equal(answer.error, null);
  assert.deepEqual(settings.handleSettingsGet({ key: 'shikiToken' }).value, {
    access_token: 'shiki-token',
    refresh_token: 'shiki-refresh',
  });
  assert.equal(settings.handleSettingsGet({ key: 'syncMode' }).value, 'SHIKI');
  assert.equal(tokenPosts.length, 1);
  assert.equal(tokenPosts[0].grant_type, 'authorization_code');
  assert.equal(tokenPosts[0].code, 'fake-shiki');
});

test('Simkl complete runs the vendored class authentication and stores the token', async (t) => {
  keepSettings(t, ['syncMode', 'simklToken']);

  const tokenPosts: Record<string, any>[] = [];
  const originalXhr = api.request.xhr;
  api.request.xhr = (async (method: string, url: any) => {
    const address = typeof url === 'string' ? url : url.url;
    if (address === 'https://api.simkl.com/oauth/token') {
      tokenPosts.push(jsonBody(url?.data));
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({ access_token: 'simkl-token' }),
      };
    }
    if (address === 'https://api.simkl.com/users/settings') {
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({
          user: { name: 'simkl-user', avatar: 'https://example.test/simkl.png' },
          account: { id: 'simkl-1' },
        }),
      };
    }
    throw new Error(`unexpected xhr ${method} ${address}`);
  }) as typeof api.request.xhr;
  t.after(() => {
    api.request.xhr = originalXhr;
  });

  const begun = await auth.handleAuthBegin({ provider: 'simkl' });
  const answer = await auth.handleAuthComplete({
    provider: 'simkl',
    callbackUrl: 'https://simkl.com/apps/chrome/mal-sync/connected/?code=fake-simkl',
    state: begun.state,
  });

  assert.equal(answer.status, 'ok');
  assert.equal(answer.name, 'simkl-user');
  assert.equal(answer.picture, 'https://example.test/simkl.png');
  assert.equal(answer.error, null);
  assert.equal(settings.handleSettingsGet({ key: 'simklToken' }).value, 'simkl-token');
  assert.equal(settings.handleSettingsGet({ key: 'syncMode' }).value, 'SIMKL');
  assert.equal(tokenPosts.length, 1);
  assert.equal(tokenPosts[0].grant_type, 'authorization_code');
  assert.equal(tokenPosts[0].code, 'fake-simkl');
  assert.equal(
    tokenPosts[0].redirect_uri,
    'https://simkl.com/apps/chrome/mal-sync/connected/',
  );
});

test('MangaBaka complete runs the vendored PKCE exchange and stores its tokens', async (t) => {
  keepSettings(t, ['syncMode', 'mangabakaToken', 'mangabakaRefresh']);

  const tokenPosts: Record<string, string>[] = [];
  const originalXhr = api.request.xhr;
  api.request.xhr = (async (method: string, url: any) => {
    const address = typeof url === 'string' ? url : url.url;
    if (address === 'https://mangabaka.org/auth/oauth2/token') {
      tokenPosts.push(bodyParams(url?.data));
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({
          id_token: 'fake-id-token',
          access_token: 'mangabaka-token',
          refresh_token: 'mangabaka-refresh',
        }),
      };
    }
    if (address === 'https://mangabaka.org/auth/oauth2/userinfo') {
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({ name: 'baka-user', preferred_username: 'baka-user' }),
      };
    }
    throw new Error(`unexpected xhr ${method} ${address}`);
  }) as typeof api.request.xhr;
  t.after(() => {
    api.request.xhr = originalXhr;
  });

  const begun = await auth.handleAuthBegin({ provider: 'mangabaka' });
  const vendorState = new URL(String(begun.url)).searchParams.get('state') || '';
  const answer = await auth.handleAuthComplete({
    provider: 'mangabaka',
    callbackUrl: `https://malsync.moe/mangabaka/oauth?code=fake-baka&state=${vendorState}`,
    state: begun.state,
  });

  assert.equal(answer.status, 'ok');
  assert.equal(answer.name, 'baka-user');
  assert.equal(answer.picture, 'https://mangabaka.org/images/logo.png');
  assert.equal(answer.error, null);
  assert.equal(settings.handleSettingsGet({ key: 'mangabakaToken' }).value, 'mangabaka-token');
  assert.equal(
    settings.handleSettingsGet({ key: 'mangabakaRefresh' }).value,
    'mangabaka-refresh',
  );
  assert.equal(settings.handleSettingsGet({ key: 'syncMode' }).value, 'MANGABAKA');
  assert.equal(tokenPosts.length, 1);
  assert.equal(tokenPosts[0].grant_type, 'authorization_code');
  assert.equal(tokenPosts[0].code, 'fake-baka');
  assert.ok(tokenPosts[0].code_verifier.length > 0);
});

test('AnimeOshi complete runs the vendored PKCE exchange and stores its tokens', async (t) => {
  keepSettings(t, ['syncMode', 'animeoshiToken', 'animeoshiRefresh']);

  const tokenPosts: Record<string, string>[] = [];
  const originalXhr = api.request.xhr;
  api.request.xhr = (async (method: string, url: any) => {
    const address = typeof url === 'string' ? url : url.url;
    if (address === 'https://www.animeoshi.com/api/anime/v1/oauth/token') {
      tokenPosts.push(bodyParams(url?.data));
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({
          access_token: 'oshi-token',
          refresh_token: 'oshi-refresh',
        }),
      };
    }
    if (address === 'https://www.animeoshi.com/api/anime/v1/external/profile') {
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({
          username: 'oshi-user',
          avatar: 'https://example.test/oshi.png',
        }),
      };
    }
    throw new Error(`unexpected xhr ${method} ${address}`);
  }) as typeof api.request.xhr;
  t.after(() => {
    api.request.xhr = originalXhr;
  });

  const begun = await auth.handleAuthBegin({ provider: 'animeoshi' });
  const vendorState = new URL(String(begun.url)).searchParams.get('state') || '';
  const answer = await auth.handleAuthComplete({
    provider: 'animeoshi',
    callbackUrl: `https://malsync.moe/animeoshi/oauth?code=fake-oshi&state=${vendorState}`,
    state: begun.state,
  });

  assert.equal(answer.status, 'ok');
  assert.equal(answer.name, 'oshi-user');
  assert.equal(answer.picture, 'https://example.test/oshi.png');
  assert.equal(answer.error, null);
  assert.equal(settings.handleSettingsGet({ key: 'animeoshiToken' }).value, 'oshi-token');
  assert.equal(settings.handleSettingsGet({ key: 'animeoshiRefresh' }).value, 'oshi-refresh');
  assert.equal(settings.handleSettingsGet({ key: 'syncMode' }).value, 'ANIMEOSHI');
  assert.equal(tokenPosts.length, 1);
  assert.equal(tokenPosts[0].grant_type, 'authorization_code');
  assert.equal(tokenPosts[0].code, 'fake-oshi');
  assert.equal(tokenPosts[0].client_id, 'malsync');
  assert.ok(tokenPosts[0].code_verifier.length > 0);
});

test('Kitsu complete submits the vendored form with the given credentials', async (t) => {
  keepSettings(t, ['syncMode', 'kitsuToken', 'kitsuOptions']);

  const tokenPosts: string[] = [];
  const originalXhr = api.request.xhr;
  api.request.xhr = (async (method: string, url: any) => {
    const address = typeof url === 'string' ? url : url.url;
    if (address === 'https://kitsu.app/api/oauth/token') {
      tokenPosts.push(String(url?.data ?? ''));
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({ access_token: 'kitsu-token' }),
      };
    }
    if (address === 'https://kitsu.app/api/edge/users?filter[self]=true') {
      return {
        finalUrl: address,
        status: 200,
        responseText: JSON.stringify({
          data: [
            {
              id: '1',
              attributes: {
                name: 'kitsu-user',
                slug: 'kitsu-user',
                avatar: { large: 'https://example.test/kitsu.png' },
                titleLanguagePreference: 'canonical',
                sfwFilter: false,
                ratingSystem: 'simple',
              },
            },
          ],
        }),
      };
    }
    throw new Error(`unexpected xhr ${method} ${address}`);
  }) as typeof api.request.xhr;
  t.after(() => {
    api.request.xhr = originalXhr;
  });

  const begun = await auth.handleAuthBegin({ provider: 'kitsu' });
  const answer = await auth.handleAuthComplete({
    provider: 'kitsu',
    state: begun.state,
    email: 'kitsu@example.test',
    password: 'secret pass',
  });

  assert.equal(answer.status, 'ok');
  assert.equal(answer.name, 'kitsu-user');
  assert.equal(answer.picture, 'https://example.test/kitsu.png');
  assert.equal(answer.error, null);
  assert.equal(settings.handleSettingsGet({ key: 'kitsuToken' }).value, 'kitsu-token');
  assert.equal(settings.handleSettingsGet({ key: 'syncMode' }).value, 'KITSU');

  assert.equal(tokenPosts.length, 1);
  assert.ok(tokenPosts[0].includes('grant_type=password'));
  assert.ok(tokenPosts[0].includes('username=kitsu%40example.test'));
  assert.ok(tokenPosts[0].includes('password=secret%20pass'));
});
