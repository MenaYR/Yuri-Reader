// SPDX-License-Identifier: GPL-3.0

import * as crypto from 'crypto';
import { api } from '../shim/api';
import { getListbyType } from '../../vendor/malsync/src/_provider/listFactory';
import * as definitions from '../../vendor/malsync/src/_provider/definitions';

const authUrls: Record<string, string> = {
  anilist: 'https://anilist.co/api/v2/oauth/authorize?client_id=1487&response_type=token',
  mal: 'https://malsync.moe/mal/oauth',
  kitsu: 'https://kitsu.app/404?mal-sync=authentication',
  simkl: 'https://simkl.com/oauth/authorize?response_type=code&client_id=c898d1d7e4f1760f6c8cc94d95f7b92e&redirect_uri=https://simkl.com/apps/chrome/mal-sync/connected/',
  shikimori: 'https://shikimori.one/oauth/authorize?client_id=z3NJ84kK9iy5NU6SnhdCDB38rr4-jFIJ67bMIUDzdoo&redirect_uri=https%3A%2F%2Fmalsync.moe%2Fshikimori%2Foauth&response_type=code&scope=user_rates',
  mangabaka: 'https://malsync.moe/mangabaka/oauth',
};

export function handleAuthGetUrl(params: Record<string, unknown>): Record<string, unknown> {
  const provider = params.provider as string;
  const url = authUrls[provider];
  if (!url) throw new Error(`Unknown provider: ${provider}`);
  return { url };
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
/// Where the app has to listen for that address to come back: the port inside
/// it, so the two can never say different things.
const anilistPort = Number(new URL(anilistReturn).port);

/// True when this build runs on a computer rather than a phone, which is what
/// decides which of AniList's two clients a sign-in names.
function onComputer(): boolean {
  const platform = `${process.platform}`;
  return platform !== 'android' && platform !== 'ios';
}

/// The one-time value each service's last `auth.begin` handed out. Kept per
/// service, so two sign-ins can never answer for each other, and dropped the
/// moment an answer is taken, so one value cannot be used twice.
const pendingStates: Record<string, string> = {};

/// The services this bridge cannot finish a sign-in for, and the one line that
/// says why. None of them can be worked around here: MyAnimeList and Kitsu read
/// their sign-in out of a request the app cannot make without a secret it does
/// not hold, and Simkl sends the browser back to Simkl's own page rather than to
/// this app.
const refusedSignIns: Record<string, string> = {
  mal: 'MyAnimeList needs an app secret this bridge does not hold, so it cannot sign in here.',
  kitsu: 'Kitsu needs an app secret this bridge does not hold, so it cannot sign in here.',
  simkl: 'Simkl sends the browser back to Simkl instead of this app, so it cannot sign in here.',
};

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
    const client = onComputer() ? anilistClients.desktop : anilistClients.mobile;
    // The token-returning grant: AniList answers with the token itself, so no
    // secret is asked for and none is held here.
    const url =
      'https://anilist.co/api/v2/oauth/authorize' +
      `?client_id=${client}` +
      `&redirect_uri=${encodeURIComponent(anilistReturn)}` +
      '&response_type=token' +
      `&state=${state}`;
    return { provider, url, port: anilistPort, state };
  }

  const refusal = refusedSignIns[provider];
  if (!refusal) throw new Error(`Unknown provider: ${provider}`);
  return { provider, error: refusal };
}

/// One value out of the address the browser came back on. A token-returning
/// sign-in puts its answer in the fragment, and an address that carries none is
/// read from its query, so both places are looked at the same way.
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
/// to can no longer be used. The token is then read, stored, and the service it
/// belongs to becomes the one the lists are read from.
export async function handleAuthComplete(
  params: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const provider = params.provider as string;
  const callbackUrl = typeof params.callbackUrl === 'string' ? params.callbackUrl : '';
  const state = typeof params.state === 'string' ? params.state : '';
  const refusal = (error: string) => ({ provider, status: 'error', name: null, picture: null, error });

  if (!providerModes[provider]) throw new Error(`Unknown provider: ${provider}`);
  if (provider !== 'anilist') return refusal('Only AniList can finish a sign-in in this app.');

  const expected = pendingStates[provider];
  if (!expected) return refusal('No sign-in to AniList was started from this app.');
  delete pendingStates[provider];
  if (state !== expected) {
    return refusal('The sign-in came back for a request this app did not make.');
  }
  const answered = addressValue(callbackUrl, 'state');
  if (answered !== null && answered !== expected) {
    return refusal('The sign-in came back for a request this app did not make.');
  }

  const token = addressValue(callbackUrl, 'access_token');
  if (!token) return refusal('AniList came back without its token.');

  storeSignIn(provider, token);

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
