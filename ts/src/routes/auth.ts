// SPDX-License-Identifier: GPL-3.0

import * as crypto from 'crypto';
import axios from 'axios';
import { api } from '../shim/api';
import { getListbyType } from '../../vendor/malsync/src/_provider/listFactory';
import * as definitions from '../../vendor/malsync/src/_provider/definitions';

/// The address a service's sign-in starts on, answered by `auth.begin` and
/// nothing else. An address that names another program's return cannot be
/// handed out here: its answer would go to that program rather than to this
/// app, so no such address is kept.
export function handleAuthGetUrl(params: Record<string, unknown>): Record<string, unknown> {
  return handleAuthBegin(params);
}

/// The sync mode each service signs in to.
const providerModes: Record<string, string> = {
  anilist: 'ANILIST',
  mal: 'MAL',
  kitsu: 'KITSU',
  simkl: 'SIMKL',
  shikimori: 'SHIKI',
  mangabaka: 'MANGABAKA',
};

/// Stores [token] as [provider]'s sign-in, and makes that service the one the
/// lists are read from: signing in is the moment a reader says which account
/// they are on, and nothing else moves that setting.
function storeSignIn(
  provider: string,
  token: string,
  refreshToken?: string,
): Record<string, unknown> {
  const mode = providerModes[provider];
  if (!mode) throw new Error(`Unknown provider: ${provider}`);
  api.settings.set('syncMode', mode);

  switch (provider) {
    case 'anilist':
      api.settings.set('anilistToken', token);
      break;
    case 'mal':
      api.settings.set('malToken', token);
      if (refreshToken) api.settings.set('malRefresh', refreshToken);
      break;
    case 'kitsu':
      api.settings.set('kitsuToken', token);
      break;
    case 'simkl':
      api.settings.set('simklToken', token);
      break;
    case 'shikimori':
      api.settings.set('shikiToken', { access_token: token, refresh_token: refreshToken || '' });
      break;
    case 'mangabaka':
      api.settings.set('mangabakaToken', token);
      if (refreshToken) api.settings.set('mangabakaRefresh', refreshToken);
      break;
  }

  return { provider, status: 'ok' };
}

export function handleAuthExchange(params: Record<string, unknown>): Record<string, unknown> {
  return storeSignIn(
    params.provider as string,
    params.token as string,
    params.refreshToken as string,
  );
}

/// AniList's own entry for this app: one client on a computer and one on a
/// phone, and the same address coming back for both. That address carries a
/// literal `code` of its own, which is what the app was registered with.
const anilistReturn = 'http://localhost:43824/success?code=1337';
const anilistClients = { desktop: '13587', mobile: '13588' };
/// AniList's own password for each of those clients. A shipped program cannot
/// keep a secret - anyone who has the program can read it out of it - so this
/// is not a protected value: it identifies this app to AniList, which refuses
/// the code-for-token exchange without it.
const anilistClientSecrets: Record<string, string> = {
  desktop: 'tJA13cAR2tCCXrJCwwvmwEDbWRoIaahFiJTXToHd',
  mobile: 'G2fFUiGtgFd60D0lCkhgGKvMmrCfDmZXADQIzWXr',
};
/// The literal `code` inside that return address: this app's registration,
/// never AniList's answer.
const anilistRegisteredCode = new URL(anilistReturn).searchParams.get('code') || '';
/// Where a sign-in code is exchanged for the token.
const anilistTokenUrl = 'https://anilist.co/api/v2/oauth/token';
/// Where the app has to listen for that address to come back: the port inside
/// it, so the two can never say different things.
const anilistPort = Number(new URL(anilistReturn).port);

/// True when this build runs on a computer rather than a phone, which is what
/// decides which of AniList's two clients a sign-in names.
function onComputer(): boolean {
  const platform = `${process.platform}`;
  return platform !== 'android' && platform !== 'ios';
}

/// The AniList client this build signs in as, and that client's password.
function anilistClient(): { id: string; secret: string } {
  const kind = onComputer() ? 'desktop' : 'mobile';
  return { id: anilistClients[kind], secret: anilistClientSecrets[kind] };
}

/// The one-time value each service's last `auth.begin` handed out. Kept per
/// service, so two sign-ins can never answer for each other, and dropped the
/// moment an answer is taken, so one value cannot be used twice.
const pendingStates: Record<string, string> = {};

/// MyAnimeList's public client, the one MAL-Sync itself signs in with. Its
/// code grant uses PKCE and needs no secret: the app makes the challenge, opens
/// MyAnimeList's sign-in in its own web view and catches the return before
/// that page loads.
const malClientId = '10093a3f9f0174b6b5577c40e9accdae';
const malReturn = 'https://malsync.moe/mal/oauth';
const malAuthorizeUrl = 'https://myanimelist.net/v1/oauth2/authorize';
const malTokenUrl = 'https://myanimelist.net/v1/oauth2/token';
const malChallengeChars =
  'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';

/// One PKCE verifier: 50 characters from [malChallengeChars]. MyAnimeList
/// accepts the plain challenge method, where the verifier is sent as the
/// challenge too.
function malVerifier(): string {
  const bytes = crypto.randomBytes(50);
  let value = '';
  for (const byte of bytes) value += malChallengeChars[byte % malChallengeChars.length];
  return value;
}

/// The services this bridge cannot finish a sign-in for, and the one line that
/// says why. None of them can be worked around here: Kitsu reads its sign-in
/// out of a request the app cannot make without a secret it does not hold, and
/// Simkl, Shikimori and Mangabaka send the browser back to their own page or to
/// malsync's rather than to this app.
const refusedSignIns: Record<string, string> = {
  kitsu: 'Kitsu needs an app secret this bridge does not hold, so it cannot sign in here.',
  simkl: 'Simkl sends the browser back to Simkl instead of this app, so it cannot sign in here.',
  shikimori:
    'Shikimori sends the browser back to malsync instead of this app, so it cannot sign in here.',
  mangabaka:
    'Mangabaka sends the browser back to malsync instead of this app, so it cannot sign in here.',
};

/// The PKCE verifier saved for a MyAnimeList sign-in that has not come back
/// yet, dropped with the one-time value when the answer arrives.
const pendingMalVerifiers: Record<string, string> = {};

/// What the app opens and listens for when a reader presses a service's `Here`.
///
/// The address, the port and the one-time value are all decided here: the app
/// never builds a service's address or holds any part of its own sign-in. A
/// service this bridge cannot finish answers with a line naming it and nothing
/// to open, which is the sentence its tile shows.
export function handleAuthBegin(params: Record<string, unknown>): Record<string, unknown> {
  const provider = params.provider as string;

  if (provider === 'anilist') {
    const state = crypto.randomBytes(24).toString('hex');
    pendingStates[provider] = state;
    const client = anilistClient();
    // The code-returning grant: AniList's client for this app is confidential,
    // so it answers with a code that is exchanged for the token rather than
    // with the token itself.
    const url =
      'https://anilist.co/api/v2/oauth/authorize' +
      `?client_id=${client.id}` +
      `&redirect_uri=${encodeURIComponent(anilistReturn)}` +
      '&response_type=code' +
      `&state=${state}`;
    return { provider, url, port: anilistPort, state };
  }

  if (provider === 'mal') {
    const state = crypto.randomBytes(16).toString('hex');
    const challenge = malVerifier();
    pendingStates[provider] = state;
    pendingMalVerifiers[provider] = challenge;
    const url =
      `${malAuthorizeUrl}` +
      '?response_type=code' +
      `&client_id=${malClientId}` +
      `&state=${state}` +
      `&code_challenge=${challenge}` +
      '&code_challenge_method=plain' +
      `&redirect_uri=${encodeURIComponent(malReturn)}`;
    return { provider, url, redirectUri: malReturn, state };
  }

  const refusal = refusedSignIns[provider];
  if (!refusal) throw new Error(`Unknown provider: ${provider}`);
  return { provider, error: refusal };
}

/// One value out of the address the browser came back on. The answer is read
/// from the query, and an address that carries none there is read from its
/// fragment, so both places are looked at the same way.
function addressValue(url: string, name: string): string | null {
  let address: URL;
  try {
    address = new URL(url);
  } catch {
    return null;
  }
  const fromQuery = new URLSearchParams(address.search).get(name);
  if (fromQuery) return fromQuery;
  return new URLSearchParams(address.hash.replace(/^#/, '')).get(name) || null;
}

/// AniList's answer code out of the address the browser came back on.
///
/// The return address already ends in a `code` of its own, so AniList's own
/// code lands beside it and the query can carry two. The answer is therefore
/// the last code that is not the registered one, and an address carrying only
/// the registered one carries no answer at all. The fragment is read the same
/// way, for an address that comes back with the code there instead.
export function anilistSignInCode(url: string): string | null {
  const answered = (parameters: URLSearchParams) =>
    parameters.getAll('code').filter(code => code && code !== anilistRegisteredCode);

  let address: URL;
  try {
    address = new URL(url);
  } catch {
    return null;
  }
  const fromQuery = answered(new URLSearchParams(address.search));
  if (fromQuery.length > 0) return fromQuery[fromQuery.length - 1];
  const fromFragment = answered(new URLSearchParams(address.hash.replace(/^#/, '')));
  return fromFragment.length > 0 ? fromFragment[fromFragment.length - 1] : null;
}

/// What AniList answered to a token request, as the request itself saw it.
export interface AniListTokenAnswer {
  status: number;
  body: unknown;
}

/// Sends the token request and answers with AniList's body, decoded when it is
/// JSON. A refused request is an answer too, so no status is thrown away.
export type AniListTokenPost = (fields: Record<string, string>) => Promise<AniListTokenAnswer>;

async function postAniListToken(fields: Record<string, string>): Promise<AniListTokenAnswer> {
  const response = await axios.post(anilistTokenUrl, new URLSearchParams(fields).toString(), {
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    validateStatus: () => true,
  });
  let body: unknown = response.data;
  if (typeof body === 'string') {
    try {
      body = JSON.parse(body);
    } catch {
      // An answer that is not JSON is shown as the text it is, if anything.
    }
  }
  return { status: response.status, body };
}

/// AniList's own sentence for a refused token request: the most specific text
/// it sent, and a line naming the refusal when it sent none.
function anilistRefusal(body: unknown, status: number): string {
  const line = (value: unknown) => (typeof value === 'string' && value ? value : null);
  if (body && typeof body === 'object') {
    const record = body as Record<string, unknown>;
    const sentence = line(record.hint) || line(record.message) || line(record.error);
    if (sentence) return sentence;
  }
  const text = line(body);
  if (text) return text;
  return `AniList refused the sign-in (HTTP ${status}).`;
}

/// Exchanges the code from the return address for AniList's token.
///
/// The password travels with the code because AniList's client for this app is
/// confidential: this grant is the only one it allows. The return address is
/// sent exactly as it was handed out, and the answer is either the
/// `access_token` or AniList's own sentence saying why it refused.
export async function exchangeAniListCode(
  code: string,
  post: AniListTokenPost = postAniListToken,
): Promise<{ token: string | null; error: string | null }> {
  const client = anilistClient();
  let answered: AniListTokenAnswer;
  try {
    answered = await post({
      grant_type: 'authorization_code',
      client_id: client.id,
      client_secret: client.secret,
      redirect_uri: anilistReturn,
      code,
    });
  } catch (error) {
    const line = error instanceof Error && error.message ? error.message : String(error);
    return { token: null, error: line };
  }

  const body =
    answered.body && typeof answered.body === 'object'
      ? (answered.body as Record<string, unknown>)
      : {};
  const token =
    typeof body.access_token === 'string' && body.access_token ? body.access_token : null;
  if (token) return { token, error: null };
  return { token: null, error: anilistRefusal(answered.body, answered.status) };
}

/// MyAnimeList's token answer, as the request itself saw it.
export interface MalTokenAnswer {
  status: number;
  body: unknown;
}

export type MalTokenPost = (fields: Record<string, string>) => Promise<MalTokenAnswer>;

async function postMalToken(fields: Record<string, string>): Promise<MalTokenAnswer> {
  const response = await axios.post(malTokenUrl, new URLSearchParams(fields).toString(), {
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    validateStatus: () => true,
  });
  let body: unknown = response.data;
  if (typeof body === 'string') {
    try {
      body = JSON.parse(body);
    } catch {
      // An answer that is not JSON is shown as the text it is, if anything.
    }
  }
  return { status: response.status, body };
}

/// Exchanges the code from MyAnimeList's return address for its token, using
/// the PKCE verifier made when the sign-in started. No secret is involved:
/// MyAnimeList's public client accepts the verifier as proof of the same app.
export async function exchangeMalCode(
  code: string,
  verifier: string,
  post: MalTokenPost = postMalToken,
): Promise<{ token: string | null; refreshToken: string | null; error: string | null }> {
  let answered: MalTokenAnswer;
  try {
    answered = await post({
      grant_type: 'authorization_code',
      client_id: malClientId,
      code,
      code_verifier: verifier,
      redirect_uri: malReturn,
    });
  } catch (error) {
    const line = error instanceof Error && error.message ? error.message : String(error);
    return { token: null, refreshToken: null, error: line };
  }

  const body =
    answered.body && typeof answered.body === 'object'
      ? (answered.body as Record<string, unknown>)
      : {};
  const token =
    typeof body.access_token === 'string' && body.access_token ? body.access_token : null;
  const refreshToken =
    typeof body.refresh_token === 'string' && body.refresh_token ? body.refresh_token : null;
  if (token) return { token, refreshToken, error: null };

  const line = (value: unknown) => (typeof value === 'string' && value ? value : null);
  const sentence =
    line(body.error_description) ||
    line(body.message) ||
    line(body.error) ||
    `MyAnimeList refused the sign-in (HTTP ${answered.status}).`;
  return { token: null, refreshToken: null, error: sentence };
}

/// The account the service itself names for the sign-in just stored. It is the
/// service's own "who am I" call, so the name and picture are that account's.
async function accountBehind(mode: string): Promise<{ name: string | null; picture: string | null }> {
  interface AccountSource {
    getUserObject(): Promise<{ username?: unknown; picture?: unknown }>;
  }
  const list = getListbyType(mode, [
    definitions.status.All,
    'anime',
  ]) as unknown as AccountSource;
  const account = await list.getUserObject();
  const name = typeof account?.username === 'string' && account.username ? account.username : null;
  const picture =
    typeof account?.picture === 'string' && account.picture ? account.picture : null;
  return { name, picture };
}

/// The end of a browser sign-in: the address the browser came back on and the
/// value `auth.begin` answered with.
///
/// The value is checked before anything is read out of the address, and it is
/// spent by the check, so an answer can only ever be taken once. A service that
/// puts its own value in the address has to send back the same one; one that
/// sends none cannot be compared, and is accepted once, as the value it belongs
/// to can no longer be used. The code is then exchanged for the token, which is
/// stored, and the service it belongs to becomes the one the lists are read
/// from.
export async function handleAuthComplete(
  params: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const provider = params.provider as string;
  const callbackUrl = typeof params.callbackUrl === 'string' ? params.callbackUrl : '';
  const state = typeof params.state === 'string' ? params.state : '';
  const refusal = (error: string) => ({ provider, status: 'error', name: null, picture: null, error });

  if (!providerModes[provider]) throw new Error(`Unknown provider: ${provider}`);
  if (provider !== 'anilist' && provider !== 'mal') {
    return refusal('This service cannot finish a sign-in in this app.');
  }

  const service = provider === 'mal' ? 'MyAnimeList' : 'AniList';
  const expected = pendingStates[provider];
  if (!expected) return refusal(`No sign-in to ${service} was started from this app.`);
  delete pendingStates[provider];
  const verifier = pendingMalVerifiers[provider];
  delete pendingMalVerifiers[provider];
  if (state !== expected) {
    return refusal('The sign-in came back for a request this app did not make.');
  }
  const answered = addressValue(callbackUrl, 'state');
  if (answered !== null && answered !== expected) {
    return refusal('The sign-in came back for a request this app did not make.');
  }

  if (provider === 'mal') {
    if (!verifier) {
      return refusal('No sign-in to MyAnimeList was started from this app.');
    }
    const code = addressValue(callbackUrl, 'code');
    if (!code) return refusal('MyAnimeList came back without its code.');
    const exchanged = await exchangeMalCode(code, verifier);
    if (!exchanged.token) {
      return refusal(exchanged.error || 'MyAnimeList refused the sign-in.');
    }
    storeSignIn(provider, exchanged.token, exchanged.refreshToken ?? undefined);
    try {
      const account = await accountBehind('MAL');
      return { provider, status: 'ok', name: account.name, picture: account.picture, error: null };
    } catch (error) {
      const line = error instanceof Error && error.message ? error.message : String(error);
      return { provider, status: 'ok', name: null, picture: null, error: line };
    }
  }

  const code = anilistSignInCode(callbackUrl);
  if (!code) return refusal('AniList came back without its code.');

  const exchanged = await exchangeAniListCode(code);
  if (!exchanged.token) return refusal(exchanged.error || 'AniList refused the sign-in.');

  storeSignIn(provider, exchanged.token);

  // The sign-in stands whether or not the account can be named: the token is
  // stored and the lists are read with it. A service that will not answer says
  // so in one line, with no invented name or picture beside it.
  try {
    const account = await accountBehind('ANILIST');
    return { provider, status: 'ok', name: account.name, picture: account.picture, error: null };
  } catch (error) {
    const line = error instanceof Error && error.message ? error.message : String(error);
    return { provider, status: 'ok', name: null, picture: null, error: line };
  }
}

export function handleAuthRefresh(params: Record<string, unknown>): Record<string, unknown> {
  const provider = params.provider as string;
  const refreshToken = params.refreshToken as string;
  return { provider, refreshToken, status: 'not_implemented' };
}

/// Signing out lives on each of malsync's list classes, and the factory's union
/// return type does not name it.
interface Deauthable {
  deauth(): void | Promise<unknown>;
}

/// The original's sign out: the settings screen calls a provider's own
/// `deauth()`, which clears that provider's keys and nothing else - the sync
/// mode stays, and no entry, list or cache is touched.
///
/// The provider may be named, so each service's own sign-in can be forgotten
/// while the others stay signed in. Without a name it is the service the app is
/// set to, as before. A service the engine does not know is refused; one with no
/// sign-in still answers, because there is simply nothing to clear.
export async function handleAuthLogout(
  params: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const requested = params.provider as string | undefined;
  if (requested && !providerModes[requested]) throw new Error(`Unknown provider: ${requested}`);

  const active = api.settings.get('syncMode') as string;
  // MyAnimeList's two modes share its token, so either one names it.
  const selected =
    active === 'MALAPI'
      ? 'mal'
      : Object.keys(providerModes).find(provider => providerModes[provider] === active);
  const provider = requested || selected;
  // Not a service with a sign-in (local list, nothing chosen): nothing to forget.
  if (!provider) return { provider: null, status: 'ok' };

  // The engine's own sign-out for that service, built without fetching any list.
  const list = getListbyType(providerModes[provider], [
    definitions.status.All,
    'anime',
  ]) as unknown as Deauthable;
  await list.deauth();
  return { provider, status: 'ok' };
}
