// SPDX-License-Identifier: GPL-3.0

import * as crypto from 'crypto';
import { getListbyType } from '../../vendor/malsync/src/_provider/listFactory';
import * as definitions from '../../vendor/malsync/src/_provider/definitions';
import { api } from '../shim/api';

/// One service's sign-in: the setting its token lives in, and the malsync mode
/// that consults it. The names are the ones `auth.getUrl` and `auth.exchange`
/// use, so the caller names a service the same way everywhere.
const providers: Record<string, { mode: string; tokenKey: string }> = {
  anilist: { mode: 'ANILIST', tokenKey: 'anilistToken' },
  mal: { mode: 'MAL', tokenKey: 'malToken' },
  kitsu: { mode: 'KITSU', tokenKey: 'kitsuToken' },
  simkl: { mode: 'SIMKL', tokenKey: 'simklToken' },
  shiki: { mode: 'SHIKI', tokenKey: 'shikiToken' },
  mangabaka: { mode: 'MANGABAKA', tokenKey: 'mangabakaToken' },
  animeoshi: { mode: 'ANIMEOSHI', tokenKey: 'animeoshiToken' },
};

/// Names the app's older screens use for a service, mapped to its canonical
/// key (the tile's lower-case name).
const providerAliases: Record<string, string> = {
  shikimori: 'shiki',
};

function canonicalProvider(provider: string): string {
  return providerAliases[provider] || provider;
}

/// The service each sync mode belongs to. MyAnimeList has two modes and one
/// account, so both name the same service.
const modeProviders: Record<string, string> = {
  MAL: 'mal',
  MALAPI: 'mal',
  ANILIST: 'anilist',
  KITSU: 'kitsu',
  SIMKL: 'simkl',
  SHIKI: 'shiki',
  MANGABAKA: 'mangabaka',
  ANIMEOSHI: 'animeoshi',
};

/// The account a provider's list class reads out of the service. Every one of
/// them has this call, and it is that service's own "who am I" endpoint: the
/// Viewer query on AniList, the signed-in user on Kitsu, the settings page on
/// Simkl, and the same for Shikimori and MangaBaka. MyAnimeList is asked by its
/// own address instead, see [askMyAnimeList].
interface AccountSource {
  getUserObject(): Promise<{ username?: unknown; picture?: unknown; href?: unknown }>;
}

/// MyAnimeList's list class also carries the service's own request helper, so
/// the account call can name the fields that helper puts on the address.
interface FieldAccountSource extends AccountSource {
  apiCall(options: { type: 'GET'; path: string; fields: string[] }): Promise<unknown>;
}

interface Profile {
  name: string | null;
  picture: string | null;
  href: string | null;
}

/// An answer as it is kept, with the token mark it was read with, so a
/// different sign-in is never answered with the previous account.
interface CachedProfile extends Profile {
  fingerprint: string;
}

function hasSignIn(value: unknown): boolean {
  if (typeof value === 'string') return value.length > 0;
  if (value && typeof value === 'object') {
    return Object.values(value as Record<string, unknown>).some(
      el => typeof el === 'string' && el.length > 0,
    );
  }
  return false;
}

/// A short, one-way mark of the stored token. The cache compares this instead
/// of the token, so the token itself is never written a second time.
function fingerprint(value: unknown): string {
  return crypto.createHash('sha256').update(JSON.stringify(value)).digest('hex').slice(0, 16);
}

function asText(value: unknown): string | null {
  return typeof value === 'string' && value.length > 0 ? value : null;
}

/// One line the caller can show, never an empty one: some of the engine's
/// errors carry no message at all.
function failureText(error: unknown): string {
  if (!(error instanceof Error)) return String(error);
  if (error.message) return error.message;
  if (error.name === 'NotAutenticatedError') return 'This service needs a fresh sign-in';
  return error.name;
}

/// The account behind [mode]'s sign-in, from the service's own account call.
async function askService(mode: string): Promise<Profile> {
  const list = getListbyType(
    mode,
    [definitions.status.All, 'anime'],
  ) as unknown as FieldAccountSource;
  if (mode === 'MAL' || mode === 'MALAPI') return askMyAnimeList(list);
  const account = await list.getUserObject();
  return {
    name: asText(account?.username),
    picture: asText(account?.picture),
    href: asText(account?.href),
  };
}

/// MyAnimeList's account, asked for by its own address with the picture field
/// named: the service leaves `picture` out of its answer unless the request
/// asks for it, and the engine's `users/@me` call asks for nothing. That list
/// class's request helper adds `fields=picture` to the address and sends the
/// token the sign-in already stored. The service names no profile page, so the
/// link is the one the engine builds from the name.
async function askMyAnimeList(list: FieldAccountSource): Promise<Profile> {
  const account = (await list.apiCall({
    type: 'GET',
    path: 'users/@me',
    fields: ['picture'],
  })) as { name?: unknown; picture?: unknown } | null | undefined;
  const name = asText(account?.name);
  return {
    name,
    picture: asText(account?.picture),
    href: name ? `https://myanimelist.net/profile/${name}` : null,
  };
}

/// Who the bridge is signed in as on one service, for the account block the
/// settings screen draws.
///
/// The answer is cached in the bridge's own settings under `profileCache`,
/// keyed by service, because that block is drawn on every settings build and a
/// second open should cost nothing. Each entry carries the mark of the token it
/// was read with, so signing in to a different account drops it without any
/// other bookkeeping. Only a real answer is kept: a service that could not be
/// reached is asked again next time. An account that has no picture is kept as
/// "no picture" rather than asked again forever.
///
/// No name and no error means nobody is signed in to that service: that is a
/// state, not a failure. A failure is named in one line, with no invented name
/// or picture beside it.
export async function handleProfileGet(
  params: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const requestedRaw = typeof params.provider === 'string' ? (params.provider as string) : '';
  const requested = requestedRaw ? canonicalProvider(requestedRaw) : '';
  if (requested && !providers[requested]) throw new Error(`Unknown provider: ${requested}`);

  const mode = `${api.settings.get('syncMode') ?? ''}`.toUpperCase();
  const provider = requested || modeProviders[mode] || null;
  if (!provider) return { provider: null, name: null, picture: null, href: null, error: null };

  const { mode: syncMode, tokenKey } = providers[provider];
  const token = api.settings.get(tokenKey);
  // Nobody signed in: nothing to ask, and nothing to report.
  if (!hasSignIn(token)) {
    return { provider, name: null, picture: null, href: null, error: null };
  }

  const mark = fingerprint(token);
  const stored = api.settings.get('profileCache');
  const cache =
    stored && typeof stored === 'object' ? (stored as Record<string, CachedProfile>) : {};
  const cached = cache[provider];
  if (cached && cached.fingerprint === mark) {
    return { provider, name: cached.name, picture: cached.picture, href: cached.href, error: null };
  }

  let profile: Profile;
  try {
    profile = await askService(syncMode);
  } catch (error) {
    return { provider, name: null, picture: null, href: null, error: failureText(error) };
  }

  await api.settings.set('profileCache', { ...cache, [provider]: { fingerprint: mark, ...profile } });
  return { provider, ...profile, error: null };
}
