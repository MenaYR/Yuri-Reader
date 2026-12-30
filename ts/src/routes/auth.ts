// SPDX-License-Identifier: GPL-3.0

import * as crypto from 'crypto';
import { api } from '../shim/api';
import {
  resetJqueryCapture,
  settleReady,
  takeCapturedText,
  takePrependedHtml,
} from '../shim/jquery';
import { oauth as malOauth } from '../../vendor/malsync/src/utils/oauth';
import { anilistOauth } from '../../vendor/malsync/src/anilist/oauth';
import { getListbyType } from '../../vendor/malsync/src/_provider/listFactory';
import * as definitions from '../../vendor/malsync/src/_provider/definitions';

/// The address a service's sign-in starts on, answered by `auth.begin` and
/// nothing else. An address that names another program's return cannot be
/// handed out here: its answer would go to that program rather than to this
/// app, so no such address is kept.
export async function handleAuthGetUrl(
  params: Record<string, unknown>,
): Promise<Record<string, unknown>> {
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

/// Where the vendored MALSync page code expects MyAnimeList and AniList
/// sign-ins to start and return.
const malReturn = 'https://malsync.moe/mal/oauth';
const anilistReturn = 'https://malsync.moe/anilist/oauth';

/// A browser-like `sessionStorage` kept for one sign-in attempt, so the
/// vendored page code can store its PKCE challenge on start and read it back
/// when the browser returns.
class MemorySessionStorage {
  private values = new Map<string, string>();

  getItem(key: string): string | null {
    const value = this.values.get(String(key));
    return value === undefined ? null : value;
  }

  setItem(key: string, value: string): void {
    this.values.set(String(key), String(value));
  }

  removeItem(key: string): void {
    this.values.delete(String(key));
  }

  clear(): void {
    this.values.clear();
  }
}

interface SignInAttempt {
  state: string;
  sessionStorage: MemorySessionStorage;
}

/// The one in-progress sign-in per service. Its state is handed to the app and
/// checked when the app answers, and its sessionStorage is what the vendored
/// page code left behind.
const pendingAttempts: Record<string, SignInAttempt> = {};

/// Runs vendored sign-in page code with a simulated page and waits for its
/// ready callbacks to finish. The page globals are swapped only for the length
/// of the run, and runs are queued so two sign-ins cannot share them.
let authQueue: Promise<unknown> = Promise.resolve();

function runInAuthQueue<T>(work: () => Promise<T>): Promise<T> {
  const run = authQueue.then(work, work);
  authQueue = run.then(
    () => undefined,
    () => undefined,
  );
  return run;
}

interface VendorRunResult {
  settingsWrites: Record<string, any>;
  prependedHtml: string[];
  texts: string[];
}

async function runVendorSignIn(
  href: string,
  sessionStorage: MemorySessionStorage,
  start: () => unknown,
): Promise<VendorRunResult> {
  return runInAuthQueue(async () => {
    const globals = global as any;
    const previousWindow = globals.window;
    const previousSessionStorage = globals.sessionStorage;
    const previousSettingsSet = api.settings.set;
    const settingsWrites: Record<string, any> = {};

    resetJqueryCapture();
    const pageWindow = {
      ...(previousWindow || {}),
      location: { href },
      history: { replaceState: () => {} },
    };

    globals.window = pageWindow;
    globals.sessionStorage = sessionStorage;
    api.settings.set = (name: string, value: any): Promise<void> => {
      settingsWrites[name] = value;
      return previousSettingsSet.call(api.settings, name, value);
    };

    try {
      try {
        start();
      } catch (error) {
        console.error(error);
      }
      await settleReady();
      return {
        settingsWrites,
        prependedHtml: takePrependedHtml(),
        texts: takeCapturedText(),
      };
    } finally {
      api.settings.set = previousSettingsSet;
      globals.window = previousWindow;
      globals.sessionStorage = previousSessionStorage;
    }
  });
}

function htmlAttribute(value: string): string {
  return value.replace(/&amp;/g, '&');
}

function vendorErrorLine(texts: string[]): string | null {
  for (let i = texts.length - 1; i >= 0; i -= 1) {
    const text = texts[i].trim();
    if (text) return text;
  }
  return null;
}

/// The AniList sign-in address is the vendored provider's own.
function anilistAuthenticationUrl(): string {
  interface AniListList {
    authenticationUrl: string;
  }
  const list = getListbyType('ANILIST', [
    definitions.status.All,
    'anime',
  ]) as unknown as AniListList;
  return list.authenticationUrl;
}

/// What the app opens and listens for when a reader presses a service's `Here`.
///
/// The address, the return and the one-time value are all decided here: the
/// app never builds a service's address or holds any part of its own sign-in.
/// A service this bridge cannot finish answers with a line naming it and
/// nothing to open, which is the sentence its tile shows.
export async function handleAuthBegin(params: Record<string, unknown>): Promise<Record<string, unknown>> {
  const provider = params.provider as string;

  if (provider === 'mal') {
    const state = crypto.randomBytes(24).toString('hex');
    const sessionStorage = new MemorySessionStorage();
    const run = await runVendorSignIn(malReturn, sessionStorage, () => malOauth());
    const anchor = run.prependedHtml.find(html => /<a\b/i.test(html)) ?? '';
    const match = /href="([^"]+)"/i.exec(anchor);
    if (!match) {
      throw new Error('MyAnimeList sign-in address was not generated.');
    }
    pendingAttempts[provider] = { state, sessionStorage };
    return {
      provider,
      url: htmlAttribute(match[1]),
      redirectUri: malReturn,
      state,
    };
  }

  if (provider === 'anilist') {
    const state = crypto.randomBytes(24).toString('hex');
    const url = anilistAuthenticationUrl();
    pendingAttempts[provider] = { state, sessionStorage: new MemorySessionStorage() };
    return { provider, url, redirectUri: anilistReturn, state };
  }

  const refusal = refusedSignIns[provider];
  if (!refusal) throw new Error(`Unknown provider: ${provider}`);
  return { provider, error: refusal };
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
/// Our one-time value is checked before the vendored page code runs, and it is
/// spent by the check, so an answer can only ever be taken once. The vendored
/// code then reads the service's answer, exchanges it and writes the token
/// into the settings; the bridge only records which service the lists are read
/// from and asks the service who the account is.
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
  const attempt = pendingAttempts[provider];
  if (!attempt) return refusal(`No sign-in to ${service} was started from this app.`);
  delete pendingAttempts[provider];
  if (state !== attempt.state) {
    return refusal('The sign-in came back for a request this app did not make.');
  }

  const run =
    provider === 'mal'
      ? await runVendorSignIn(callbackUrl, attempt.sessionStorage, () => malOauth())
      : await runVendorSignIn(callbackUrl, attempt.sessionStorage, () => anilistOauth());

  const success = provider === 'mal' ? run.settingsWrites.malToken : run.settingsWrites.anilistToken;
  if (!success) {
    const fallback = `${service} did not complete the sign-in.`;
    return refusal(vendorErrorLine(run.texts) || fallback);
  }

  const mode = providerModes[provider];
  await api.settings.set('syncMode', mode);

  // The sign-in stands whether or not the account can be named: the token is
  // stored and the lists are read with it. A service that will not answer says
  // so in one line, with no invented name or picture beside it.
  try {
    const account = await accountBehind(mode);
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
