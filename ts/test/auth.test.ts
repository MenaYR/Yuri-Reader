// SPDX-License-Identifier: GPL-3.0
// Contract tests for the bridge's own sign-in: the address it hands out, the
// answer it accepts, the exchange it makes, and the sign-out it runs.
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

test('the AniList address starts the code sign-in on this app return', () => {
  // AniList refuses an authorize address that does not name its grant, and its
  // client for this app only allows the code grant, so the address always names
  // `code`, on a computer and on a phone, and comes back to this app's own
  // address rather than another program's.
  const returns = 'http://localhost:43824/success?code=1337';
  const desktop = auth.handleAuthBegin({ provider: 'anilist' });
  const desktopUrl = new URL(String(desktop.url));
  assert.equal(desktopUrl.origin + desktopUrl.pathname, 'https://anilist.co/api/v2/oauth/authorize');
  assert.equal(desktopUrl.searchParams.get('client_id'), '13587');
  assert.equal(desktopUrl.searchParams.get('response_type'), 'code');
  assert.equal(desktopUrl.searchParams.get('redirect_uri'), returns);
  assert.equal(desktopUrl.searchParams.get('state'), desktop.state);
  assert.equal(desktop.port, 43824);

  const platform = process.platform;
  Object.defineProperty(process, 'platform', { value: 'android' });
  try {
    const phone = auth.handleAuthBegin({ provider: 'anilist' });
    const phoneUrl = new URL(String(phone.url));
    assert.equal(phoneUrl.searchParams.get('client_id'), '13588');
    assert.equal(phoneUrl.searchParams.get('response_type'), 'code');
    assert.equal(phoneUrl.searchParams.get('redirect_uri'), returns);
    assert.equal(phoneUrl.searchParams.get('state'), phone.state);
  } finally {
    Object.defineProperty(process, 'platform', { value: platform });
  }
});

test('no sign-in address handed out belongs to another program', () => {
  // Every address a caller can get is `auth.begin`'s, so it either starts its
  // own grant and returns here, or there is no address at all: an address that
  // goes back to malsync or to a service's own page would hand the answer to
  // that program instead of to this app.
  const begun = auth.handleAuthGetUrl({ provider: 'anilist' });
  const url = new URL(String(begun.url));
  assert.equal(url.hostname, 'anilist.co');
  assert.equal(url.searchParams.get('response_type'), 'code');
  assert.equal(url.searchParams.get('redirect_uri'), 'http://localhost:43824/success?code=1337');

  for (const provider of ['kitsu', 'simkl', 'shikimori', 'mangabaka']) {
    const answer = auth.handleAuthGetUrl({ provider });
    assert.equal(answer.url, undefined, `${provider} still hands out an address`);
    assert.equal(typeof answer.error, 'string', `${provider} says no line`);
  }
});

test('MyAnimeList sign-in uses its public client and returns to the address the app watches', () => {
  const begun = auth.handleAuthBegin({ provider: 'mal' });
  const url = new URL(String(begun.url));
  assert.equal(url.origin + url.pathname, 'https://myanimelist.net/v1/oauth2/authorize');
  assert.equal(url.searchParams.get('client_id'), '10093a3f9f0174b6b5577c40e9accdae');
  assert.equal(url.searchParams.get('response_type'), 'code');
  assert.equal(url.searchParams.get('state'), begun.state);
  assert.equal(url.searchParams.get('code_challenge_method'), 'plain');
  assert.ok((url.searchParams.get('code_challenge') ?? '').length >= 43);
  assert.equal(url.searchParams.get('redirect_uri'), 'https://malsync.moe/mal/oauth');
  assert.equal(begun.redirectUri, 'https://malsync.moe/mal/oauth');
  assert.equal(begun.port, undefined);
});

test('MyAnimeList sign-in with a state this app did not send is refused', async () => {
  const begun = auth.handleAuthBegin({ provider: 'mal' });
  const answer = await auth.handleAuthComplete({
    provider: 'mal',
    callbackUrl: 'https://malsync.moe/mal/oauth?code=abc&state=wrong',
    state: begun.state,
  });
  assert.equal(answer.status, 'error');
  assert.equal(answer.error, 'The sign-in came back for a request this app did not make.');
});

test('MyAnimeList code is exchanged with its PKCE verifier, and a refusal keeps its sentence', async () => {
  const asked: Record<string, string>[] = [];
  const accepted = await auth.exchangeMalCode('answered', 'challenge-value', async (fields) => {
    asked.push(fields);
    return {
      status: 200,
      body: { access_token: 'the-token', refresh_token: 'the-refresh', expires_in: 3600 },
    };
  });
  assert.equal(accepted.token, 'the-token');
  assert.equal(accepted.refreshToken, 'the-refresh');
  assert.equal(accepted.error, null);
  assert.equal(asked.length, 1);
  assert.equal(asked[0].grant_type, 'authorization_code');
  assert.equal(asked[0].client_id, '10093a3f9f0174b6b5577c40e9accdae');
  assert.equal(asked[0].code, 'answered');
  assert.equal(asked[0].code_verifier, 'challenge-value');
  assert.equal(asked[0].redirect_uri, 'https://malsync.moe/mal/oauth');

  const refused = await auth.exchangeMalCode('a-spent-code', 'challenge-value', async () => ({
    status: 400,
    body: { error: 'invalid_request', message: 'The authorization code has expired.' },
  }));
  assert.equal(refused.token, null);
  assert.equal(refused.error, 'The authorization code has expired.');
});

test('the code is the answer AniList adds to the registered return address', () => {
  // The return address ends in a `code` of its own, which is the app's
  // registration, so the query can carry two codes once AniList appends its
  // own. The answer is the last one that is not the registered value.
  const registered = 'http://localhost:43824/success?code=1337';
  assert.equal(auth.anilistSignInCode(`${registered}&code=answered`), 'answered');
  assert.equal(auth.anilistSignInCode(`${registered}&code=first&code=second`), 'second');
  // The fragment is read the way the token used to be, for an address that
  // comes back with the code there.
  assert.equal(auth.anilistSignInCode(`${registered}#code=from-fragment`), 'from-fragment');
  // Nothing but the registration is no answer.
  assert.equal(auth.anilistSignInCode(registered), null);
  assert.equal(auth.anilistSignInCode('not an address'), null);
});

test('a sign-in that comes back with only the registered code is refused', async () => {
  const begun = auth.handleAuthBegin({ provider: 'anilist' });
  const answer = await auth.handleAuthComplete({
    provider: 'anilist',
    callbackUrl: 'http://localhost:43824/success?code=1337',
    state: begun.state,
  });
  assert.equal(answer.status, 'error');
  assert.equal(answer.error, 'AniList came back without its code.');
});

test('the code is exchanged for AniList\'s token, and a refusal keeps its sentence', async () => {
  // The client is confidential, so the code is exchanged at AniList's token
  // address with the password, the client and the return address exactly as
  // they were handed out, and the token in the answer is what is stored.
  const asked: Record<string, string>[] = [];
  const accepted = await auth.exchangeAniListCode('answered', async (fields) => {
    asked.push(fields);
    return { status: 200, body: { access_token: 'the-token', expires_in: 3600 } };
  });
  assert.equal(accepted.token, 'the-token');
  assert.equal(accepted.error, null);
  assert.equal(asked.length, 1);
  assert.deepEqual(Object.keys(asked[0]).sort(), [
    'client_id',
    'client_secret',
    'code',
    'grant_type',
    'redirect_uri',
  ]);
  assert.equal(asked[0].grant_type, 'authorization_code');
  assert.equal(asked[0].code, 'answered');
  assert.equal(asked[0].redirect_uri, 'http://localhost:43824/success?code=1337');
  assert.ok(asked[0].client_secret.length > 0, 'the request carries no password');

  // A refusal answers with AniList's own sentence, not one invented here.
  const refused = await auth.exchangeAniListCode('a-spent-code', async () => ({
    status: 400,
    body: {
      error: 'invalid_request',
      message: 'The request is invalid.',
      hint: 'Cannot decrypt the authorization code',
    },
  }));
  assert.equal(refused.token, null);
  assert.equal(refused.error, 'Cannot decrypt the authorization code');
});
