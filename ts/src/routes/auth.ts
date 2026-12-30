// SPDX-License-Identifier: GPL-3.0

import * as crypto from 'crypto';
import { api } from '../shim/api';
import {
  hasPendingWork,
  resetJqueryCapture,
  setFieldValue,
  settleReady,
  takeAfterHtml,
  takeCapturedText,
  takePrependedHtml,
  triggerClick,
} from '../shim/jquery';
import { loadVendorModule } from '../shim/vendor';
import { oauth as malOauth } from '../../vendor/malsync/src/utils/oauth';
import { anilistOauth } from '../../vendor/malsync/src/anilist/oauth';
import { shikiOauth } from '../../vendor/malsync/src/_provider/Shikimori/oauth';
import { authUrl as shikiAuthUrl } from '../../vendor/malsync/src/_provider/Shikimori/helper';
import { mangabakaOauth } from '../../vendor/malsync/src/mangabaka/oauth';
import { animeoshiOauth } from '../../vendor/malsync/src/animeoshi/oauth';
import * as simklHelper from '../../vendor/malsync/src/_provider/Simkl/helper';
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

/// The sync mode each service signs in to. The canonical service name is the
/// tile's lower-case name; `shikimori` is accepted as an alias for `shiki`.
const providerModes: Record<string, string> = {
  anilist: 'ANILIST',
  mal: 'MAL',
  kitsu: 'KITSU',
  simkl: 'SIMKL',
  shiki: 'SHIKI',
  mangabaka: 'MANGABAKA',
  animeoshi: 'ANIMEOSHI',
};

const providerAliases: Record<string, string> = {
  shikimori: 'shiki',
};

const providerNames: Record<string, string> = {
  anilist: 'AniList',
  mal: 'MyAnimeList',
  kitsu: 'Kitsu',
  simkl: 'Simkl',
  shiki: 'Shikimori',
  mangabaka: 'MangaBaka',
  animeoshi: 'AnimeOshi',
};

/// The setting each service's token lives in once the vendored sign-in wrote
/// it.
const providerTokenKeys: Record<string, string> = {
  anilist: 'anilistToken',
  mal: 'malToken',
  kitsu: 'kitsuToken',
  simkl: 'simklToken',
  shiki: 'shikiToken',
  mangabaka: 'mangabakaToken',
  animeoshi: 'animeoshiToken',
};

function canonicalProvider(provider: string): string {
  return providerAliases[provider] || provider;
}

/// Stores [token] as [provider]'s sign-in, and makes that service the one the
/// lists are read from: signing in is the moment a reader says which account
/// they are on, and nothing else moves that setting.
function storeSignIn(
  provider: string,
  token: string,
  refreshToken?: string,
): Record<string, unknown> {
  const canonical = canonicalProvider(provider);
  const mode = providerModes[canonical];
  if (!mode) throw new Error(`Unknown provider: ${canonical}`);
  api.settings.set('syncMode', mode);

  switch (canonical) {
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
    case 'shiki':
      api.settings.set('shikiToken', { access_token: token, refresh_token: refreshToken || '' });
      break;
    case 'mangabaka':
      api.settings.set('mangabakaToken', token);
      if (refreshToken) api.settings.set('mangabakaRefresh', refreshToken);
      break;
    case 'animeoshi':
      api.settings.set('animeoshiToken', token);
      if (refreshToken) api.settings.set('animeoshiRefresh', refreshToken);
      break;
  }

  return { provider: canonical, status: 'ok' };
}

export function handleAuthExchange(params: Record<string, unknown>): Record<string, unknown> {
  return storeSignIn(
    params.provider as string,
    params.token as string,
    params.refreshToken as string,
  );
}

/// Where the vendored MALSync page code expects each sign-in to start and
/// return.
const malReturn = 'https://malsync.moe/mal/oauth';
const anilistReturn = 'https://malsync.moe/anilist/oauth';
const shikiReturn = 'https://malsync.moe/shikimori/oauth';
const simklReturn = 'https://simkl.com/apps/chrome/mal-sync/connected/';
const mangabakaReturn = 'https://malsync.moe/mangabaka/oauth';
const animeoshiReturn = 'https://malsync.moe/animeoshi/oauth';
const kitsuReturn = 'https://kitsu.app/404?mal-sync=authentication';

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

const vendorWorkTimeoutMs = 30000;

function withDeadline<T>(promise: Promise<T>, ms: number): Promise<T | undefined> {
  return new Promise(resolve => {
    let settled = false;
    const finish = (value: T | undefined) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      resolve(value);
    };
    const timer = setTimeout(() => finish(undefined), Math.max(0, ms));
    if (typeof (timer as any).unref === 'function') (timer as any).unref();
    promise.then(
      value => finish(value),
      () => finish(undefined),
    );
  });
}

function nextTurn(): Promise<void> {
  return new Promise(resolve => setImmediate(resolve));
}

/// Waits for the vendored code's ready/click promises and any `xhr` requests
/// it started without awaiting them, bounded so a stalled request cannot hang
/// the bridge.
async function settleVendorWork(activeXhr: Set<Promise<unknown>>): Promise<void> {
  const deadline = Date.now() + vendorWorkTimeoutMs;
  const remaining = () => deadline - Date.now();
  while (remaining() > 0) {
    await withDeadline(settleReady(), remaining());
    if (activeXhr.size > 0) {
      await withDeadline(Promise.allSettled(Array.from(activeXhr)), remaining());
    }
    await nextTurn();
    await withDeadline(settleReady(), remaining());
    if (activeXhr.size === 0 && !hasPendingWork()) {
      await nextTurn();
      await withDeadline(settleReady(), remaining());
      if (activeXhr.size === 0 && !hasPendingWork()) return;
    }
  }
}

interface VendorRunResult {
  settingsWrites: Record<string, any>;
  prependedHtml: string[];
  afterHtml: string[];
  texts: string[];
}

async function runVendorSignIn(
  href: string,
  sessionStorage: MemorySessionStorage,
  start: () => unknown,
  afterReady?: () => void,
): Promise<VendorRunResult> {
  return runInAuthQueue(async () => {
    const globals = global as any;
    const previousWindow = globals.window;
    const previousSessionStorage = globals.sessionStorage;
    const previousSettingsSet = api.settings.set;
    const previousXhr = api.request.xhr;
    const settingsWrites: Record<string, any> = {};
    const activeXhr = new Set<Promise<unknown>>();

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
    api.request.xhr = ((method: string, url: any, retry?: number) => {
      let pending: Promise<any>;
      try {
        pending = previousXhr.call(api.request, method, url, retry);
      } catch (error) {
        pending = Promise.reject(error);
      }
      activeXhr.add(pending);
      pending.then(
        () => activeXhr.delete(pending),
        () => activeXhr.delete(pending),
      );
      return pending;
    }) as typeof api.request.xhr;

    try {
      try {
        start();
      } catch (error) {
        console.error(error);
      }
      await settleVendorWork(activeXhr);
      if (afterReady) {
        try {
          afterReady();
        } catch (error) {
          console.error(error);
        }
        await settleVendorWork(activeXhr);
      }
      return {
        settingsWrites,
        prependedHtml: takePrependedHtml(),
        afterHtml: takeAfterHtml(),
        texts: takeCapturedText(),
      };
    } finally {
      api.request.xhr = previousXhr;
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

function vendorAuthentication(modulePath: string, className: string): any {
  const vendorModule = loadVendorModule(modulePath);
  const Class = vendorModule[className];
  if (!Class || !Class.prototype || typeof Class.prototype.authentication !== 'function') {
    throw new Error(`Vendored ${className} authentication is unavailable.`);
  }
  return Class;
}

/// The Kitsu form the vendored class inserts into the page.
async function runKitsuAuthentication(
  sessionStorage: MemorySessionStorage,
  email: string,
  password: string,
  submit: boolean,
): Promise<VendorRunResult> {
  const KitsuClass = vendorAuthentication('kitsu/kitsuClass', 'KitsuClass');
  return runVendorSignIn(
    kitsuReturn,
    sessionStorage,
    () => {
      setFieldValue('#mal-sync-login #email', email);
      setFieldValue('#mal-sync-login #pass', password);
      KitsuClass.prototype.authentication.call({});
    },
    submit
      ? () => {
          triggerClick('#mal-sync-login #mal-sync-button');
        }
      : undefined,
  );
}

/// What the app opens and listens for when a reader presses a service's `Here`.
///
/// The address, the return and the one-time value are all decided here: the
/// app never builds a service's address or holds any part of its own sign-in.
export async function handleAuthBegin(params: Record<string, unknown>): Promise<Record<string, unknown>> {
  const provider = canonicalProvider(params.provider as string);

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

  if (provider === 'shiki') {
    const state = crypto.randomBytes(24).toString('hex');
    pendingAttempts[provider] = { state, sessionStorage: new MemorySessionStorage() };
    return { provider, url: shikiAuthUrl, redirectUri: shikiReturn, state };
  }

  if (provider === 'simkl') {
    const state = crypto.randomBytes(24).toString('hex');
    pendingAttempts[provider] = { state, sessionStorage: new MemorySessionStorage() };
    return { provider, url: simklHelper.getAuthUrl(), redirectUri: simklReturn, state };
  }

  if (provider === 'mangabaka') {
    const state = crypto.randomBytes(24).toString('hex');
    const sessionStorage = new MemorySessionStorage();
    const run = await runVendorSignIn(mangabakaReturn, sessionStorage, () => mangabakaOauth());
    const anchor = run.prependedHtml.find(html => /<a\b/i.test(html)) ?? '';
    const match = /href="([^"]+)"/i.exec(anchor);
    if (!match) {
      throw new Error('MangaBaka sign-in address was not generated.');
    }
    pendingAttempts[provider] = { state, sessionStorage };
    return {
      provider,
      url: htmlAttribute(match[1]),
      redirectUri: mangabakaReturn,
      state,
    };
  }

  if (provider === 'animeoshi') {
    const state = crypto.randomBytes(24).toString('hex');
    const sessionStorage = new MemorySessionStorage();
    const run = await runVendorSignIn(animeoshiReturn, sessionStorage, () => animeoshiOauth());
    const anchor = run.prependedHtml.find(html => /<a\b/i.test(html)) ?? '';
    const match = /href="([^"]+)"/i.exec(anchor);
    if (!match) {
      throw new Error('AnimeOshi sign-in address was not generated.');
    }
    pendingAttempts[provider] = { state, sessionStorage };
    return {
      provider,
      url: htmlAttribute(match[1]),
      redirectUri: animeoshiReturn,
      state,
    };
  }

  if (provider === 'kitsu') {
    const state = crypto.randomBytes(24).toString('hex');
    const sessionStorage = new MemorySessionStorage();
    const run = await runKitsuAuthentication(sessionStorage, '', '', false);
    const html =
      run.afterHtml.find(block => /mal-sync-login/i.test(block)) ?? run.afterHtml[0] ?? '';
    if (!html) {
      throw new Error('Kitsu sign-in form was not generated.');
    }
    pendingAttempts[provider] = { state, sessionStorage };
    return { provider, flow: 'form', html, state };
  }

  throw new Error(`Unknown provider: ${provider}`);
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
export async function handleAuthComplete(
  params: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const provider = canonicalProvider(params.provider as string);
  const callbackUrl = typeof params.callbackUrl === 'string' ? params.callbackUrl : '';
  const state = typeof params.state === 'string' ? params.state : '';
  const refusal = (error: string) => ({ provider, status: 'error', name: null, picture: null, error });

  if (!providerModes[provider]) throw new Error(`Unknown provider: ${provider}`);

  const service = providerNames[provider];
  const attempt = pendingAttempts[provider];
  if (!attempt) return refusal(`No sign-in to ${service} was started from this app.`);
  delete pendingAttempts[provider];
  if (state !== attempt.state) {
    return refusal('The sign-in came back for a request this app did not make.');
  }

  let run: VendorRunResult;
  switch (provider) {
    case 'mal':
      run = await runVendorSignIn(callbackUrl, attempt.sessionStorage, () => malOauth());
      break;
    case 'anilist':
      run = await runVendorSignIn(callbackUrl, attempt.sessionStorage, () => anilistOauth());
      break;
    case 'shiki':
      run = await runVendorSignIn(callbackUrl, attempt.sessionStorage, () => shikiOauth());
      break;
    case 'mangabaka':
      run = await runVendorSignIn(callbackUrl, attempt.sessionStorage, () => mangabakaOauth());
      break;
    case 'animeoshi':
      run = await runVendorSignIn(callbackUrl, attempt.sessionStorage, () => animeoshiOauth());
      break;
    case 'simkl': {
      const SimklClass = vendorAuthentication('simkl/simklClass', 'SimklClass');
      const fake = {
        url: callbackUrl,
        call: simklHelper.call,
        errorHandling: simklHelper.errorHandling,
        logger: (global as any).con?.m?.('SimklClass', '#9b7400') ?? {
          error: () => {},
        },
      };
      run = await runVendorSignIn(callbackUrl, attempt.sessionStorage, () => {
        SimklClass.prototype.authentication.call(fake);
      });
      break;
    }
    case 'kitsu': {
      const email = typeof params.email === 'string' ? params.email : '';
      const password = typeof params.password === 'string' ? params.password : '';
      run = await runKitsuAuthentication(attempt.sessionStorage, email, password, true);
      break;
    }
    default:
      throw new Error(`Unknown provider: ${provider}`);
  }

  const tokenKey = providerTokenKeys[provider];
  const success = run.settingsWrites[tokenKey];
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
export async function handleAuthLogout(
  params: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const requestedRaw = typeof params.provider === 'string' ? params.provider : undefined;
  const requested = requestedRaw ? canonicalProvider(requestedRaw) : undefined;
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
