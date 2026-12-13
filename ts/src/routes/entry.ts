// SPDX-License-Identifier: GPL-3.0

import {
  getSingle,
  singleClasses,
} from '../../vendor/malsync/src/_provider/singleFactory';
import { getList } from '../../vendor/malsync/src/_provider/listFactory';
import { UserList as LocalList } from '../../vendor/malsync/src/_provider/Local/list';
import { search } from '../../vendor/malsync/src/_provider/searchFactory';
import { urlToSlug } from '../../vendor/malsync/src/utils/slugs';
import type { listElement } from '../../vendor/malsync/src/_provider/listAbstract';
import type { SingleAbstract } from '../../vendor/malsync/src/_provider/singleAbstract';
import type { SyncTypes } from '../../vendor/malsync/src/_provider/helper';
import * as definitions from '../../vendor/malsync/src/_provider/definitions';
import * as helper from '../../vendor/malsync/src/_provider/helper';
import { api } from '../shim/api';

/// A call may name the service it is meant for. These calls used to fall back to
/// MyAnimeList when nothing was named, and then wrote that fallback over the
/// configured service - so saving progress, or opening an entry, could quietly
/// move a user off the account they had chosen.
function namedProvider(params: Record<string, unknown>): string | null {
  const provider = params.provider;
  return typeof provider === 'string' && provider ? provider : null;
}

/// The service a caller names, as the mode the engine knows it by. A name is
/// how one call picks its service; it is never stored.
function namedMode(params: Record<string, unknown>): SyncTypes | null {
  const provider = namedProvider(params);
  if (!provider) return null;
  const mode = provider.toUpperCase() as SyncTypes;
  return singleClasses[mode] ? mode : null;
}

/// The service a call ends up using, for the reply and for building a URL when
/// the caller did not give one.
function effectiveProvider(params: Record<string, unknown>, type: 'anime' | 'manga'): string {
  return namedProvider(params) ?? helper.getSyncMode(type);
}

/// The entries this program keeps itself, which no account holds: malsync's
/// local list stores each one under `local://<page>/<type>/<id>` in the same
/// storage the list factory folds into every list when `localSync` is on. The
/// page is where the series was seen, here the site the app named; the id is
/// the series' own id there, or one this bridge derives from the title.
const LOCAL_ADDRESS = /^local:\/\//i;

/// The storage key of a local address. A brand new entry's address may carry
/// the title as a fifth part - that is how malsync learns a new entry's name -
/// but the entry itself is the four parts before it.
function localKey(url: string): string | null {
  if (!LOCAL_ADDRESS.test(url)) return null;
  const parts = url.split('/');
  const page = parts[2] ?? '';
  const id = parts[4] ?? '';
  if (!page || !id) return null;
  const type = parts[3] === 'anime' ? 'anime' : 'manga';
  return `local://${page}/${type}/${id}`;
}

/// The site an address belongs to, used as the page of a local entry.
function localPage(url: string): string {
  try {
    const host = new URL(url).hostname.replace(/^www\./i, '');
    return host || 'local';
  } catch {
    return 'local';
  }
}

/// A stable id for an entry that has no id of its own, so asking about the same
/// series a second time reaches the entry the first ask made.
function localId(seed: string): string {
  let hash = 0xcbf29ce484222325n;
  for (const byte of Buffer.from(seed, 'utf-8')) {
    hash ^= BigInt(byte);
    hash = (hash * 0x100000001b3n) & 0xffffffffffffffffn;
  }
  return hash.toString(16).padStart(16, '0');
}

/// Whether a call means a local entry: it names no service, and the address it
/// carries - if any - is not one the tracker's services answer for. An address
/// that names an online service keeps being written to that service.
function localRequest(params: Record<string, unknown>): boolean {
  if (namedProvider(params)) return false;
  if (params.mediaId !== undefined && params.mediaId !== null) return false;
  const url = typeof params.url === 'string' ? params.url : '';
  if (!url) return true;
  if (LOCAL_ADDRESS.test(url)) return true;
  return !urlToSlug(url).path;
}

/// The address a local entry is stored under.
function localAddress(params: Record<string, unknown>, type: 'anime' | 'manga'): string {
  const url = typeof params.url === 'string' ? params.url : '';
  const existing = localKey(url);
  if (existing) return existing;
  if (url) return `local://${localPage(url)}/${type}/${localId(url)}`;
  const title = typeof params.title === 'string' ? params.title.trim() : '';
  if (!title) throw new Error('An entry with no service needs a title');
  return `local://local/${type}/${localId(`${type}\n${title}`)}`;
}

/// One entry of the tracked list, in the shape a list needs: what to draw
/// (title, cover, progress) and how to open it (url, mediaId).
///
/// malsync counts both kinds in `watchedEp`: the episodes watched for an anime
/// and the chapters read for a manga. The volume counters are the separate
/// `readVol` / `totalVol`, and almost no account fills them in, so a manga row
/// built from them read "Chapter: 0/0". The app draws `progress` / `total` as
/// chapters for a manga, and the volumes stay in their own slots beside it.
function listEntryToJson(entry: listElement): Record<string, unknown> {
  const isAnime = entry.type === 'anime';
  return {
    uid: entry.uid,
    malId: entry.malId,
    type: entry.type,
    title: entry.title,
    url: entry.url,
    score: entry.score,
    progress: entry.watchedEp,
    total: entry.totalEp ?? 0,
    volume: isAnime ? null : entry.readVol ?? 0,
    totalVolume: isAnime ? null : entry.totalVol ?? 0,
    status: entry.status,
    startDate: entry.startDate,
    finishDate: entry.finishDate,
    rewatchCount: entry.rewatchCount,
    image: entry.image,
    tags: entry.tags,
    airingState: entry.airingState ?? null,
  };
}

/// The list as the app reads it. A local entry answers from the same stored
/// record malsync writes, because its list carries no dates of its own.
async function listJson(entries: listElement[]): Promise<Record<string, unknown>[]> {
  return Promise.all(
    entries.map(async entry => {
      const json = listEntryToJson(entry);
      const address = localKey(String(entry.url ?? ''));
      if (!address) return json;
      const stored = (await api.storage.get(address)) ?? {};
      return {
        ...json,
        uid: address,
        url: address,
        startDate: stored.startDate ?? null,
        finishDate: stored.finishDate ?? null,
      };
    }),
  );
}

/// Whether this program holds any local entry of [type], whatever its state.
async function hasLocalEntries(type: 'anime' | 'manga'): Promise<boolean> {
  const stored = (await api.storage.list('sync')) ?? {};
  const pattern = new RegExp(`^local://[^/]*/${type}`, 'i');
  return Object.keys(stored).some(key => pattern.test(key));
}

/// The tracked list of the service the app is set to, the same list the
/// MAL-Sync app itself shows: malsync's own list classes do the fetching.
/// [status] is malsync's
/// numbering (1 watching, 2 completed, 3 on hold, 4 dropped, 6 plan to watch,
/// 7 everything).
///
/// The list is the one the app is set to. Reading it is not a reason to change
/// that setting: malsync's list classes pick it themselves, and only signing in
/// (or the settings row) says which account is the main one. The local entries
/// are folded in by malsync's own factory, and an account that cannot answer
/// does not hide them: its line is in `error`, and the list is what this
/// program still holds. A state that matches none of them is an empty list, not
/// that error.
export async function handleEntryList(params: Record<string, unknown>): Promise<Record<string, unknown>> {
  const provider = namedProvider(params);
  const type = (params.type as 'anime' | 'manga') || 'anime';
  const status =
    typeof params.status === 'number' ? (params.status as number) : definitions.status.All;

  const list = await getList(status, type);

  try {
    const entries = await list.getCompleteList();
    return { provider, type, status, results: await listJson(entries) };
  } catch (error) {
    const local = new LocalList(status, type);
    local.modes.initProgress = true;
    const entries = await local.getCompleteList();
    if (!entries.length && !(await hasLocalEntries(type))) throw error;
    return {
      provider,
      type,
      status,
      results: await listJson(entries),
      error: list.errorMessage(error),
    };
  }
}

function malUrl(type: 'anime' | 'manga', id: number | string): string {
  return `https://myanimelist.net/${type}/${id}`;
}

function anilistUrl(type: 'anime' | 'manga', id: number | string): string {
  return `https://anilist.co/${type}/${id}`;
}

function buildUrl(provider: string, type: 'anime' | 'manga', mediaId: string | number): string {
  switch (provider.toLowerCase()) {
    case 'anilist':
      return anilistUrl(type, mediaId);
    case 'mal':
    default:
      return malUrl(type, mediaId);
  }
}

/// The entry [url] belongs to, in the service this call names. Naming a service
/// used to be stored as the one the lists are read from first, which moved the
/// list every other screen shows; it now picks that service for this call only.
function entrySingle(params: Record<string, unknown>, url: string): SingleAbstract {
  const mode = namedMode(params);
  return mode ? new singleClasses[mode](url) : getSingle(url);
}

function singleToJson(single: any): Record<string, unknown> {
  // `id` is the id of whichever service the entry is on. A caller that needs
  // a MyAnimeList id, or an AniList one, gets the ids the engine resolved on
  // its own, because a title matched on another service still names them.
  const ids = single.ids ?? {};
  return {
    id: single.getPageId(),
    malId: Number.isFinite(ids.mal) ? ids.mal : null,
    aniId: Number.isFinite(ids.ani) ? ids.ani : null,
    cacheKey: single.getCacheKey(),
    url: single.getUrl(),
    displayUrl: single.getDisplayUrl(),
    title: single.getTitle(),
    image: single.getImage(),
    type: single.getType(),
    status: single.getStatus(),
    score: single.getScore(),
    absoluteScore: single.getAbsoluteScore(),
    episode: single.getEpisode(),
    volume: single.getVolume(),
    totalEpisodes: single.getTotalEpisodes(),
    totalVolumes: single.getTotalVolumes(),
    startDate: single.getStartDate(),
    finishDate: single.getFinishDate(),
    rewatchCount: single.getRewatchCount(),
    tags: single._getTags ? single._getTags() : '',
    onList: single.isOnList(),
    authenticated: single.isAuthenticated(),
    shortName: single.shortName,
  };
}

/// One entry as the app reads it. A local entry answers from the record malsync
/// stores for it, so its name, cover and dates survive a read even though the
/// local single has no setter for them.
async function entryJson(single: any): Promise<Record<string, unknown>> {
  const json = singleToJson(single);
  const address = localKey(String(json.url ?? ''));
  if (!address) return json;
  const stored = (await api.storage.get(address)) ?? {};
  return {
    ...json,
    url: address,
    title: typeof stored.name === 'string' ? stored.name : json.title,
    image: typeof stored.image === 'string' ? stored.image : json.image,
    startDate: stored.startDate ?? null,
    finishDate: stored.finishDate ?? null,
  };
}

/// Writes an entry this program keeps itself. malsync's local single stores the
/// status, the progress, the volume, the score and the tags; the name, the
/// cover and the two dates are kept beside them in the same record, because
/// that single has no setter for them.
async function writeLocal(
  params: Record<string, unknown>,
  type: 'anime' | 'manga',
  whenNew: boolean,
): Promise<Record<string, unknown>> {
  const address = localAddress(params, type);
  const title = typeof params.title === 'string' ? params.title.trim() : '';
  // A new entry's name is read from the address' fifth part, so the title
  // travels there; the entry is still stored and answered as the address.
  const single = getSingle(title ? `${address}/${encodeURIComponent(title)}` : address);
  await single.update();

  if (whenNew && !single.isOnList()) single.setStatus(definitions.status.Watching);
  const progress = params.progress as number | undefined;
  if (typeof progress === 'number') single.setEpisode(progress);
  const volume = params.volume as number | undefined;
  if (typeof volume === 'number') single.setVolume(volume);
  const status = params.status as number | undefined;
  if (typeof status === 'number') single.setStatus(status);
  const score = params.score as number | undefined;
  if (typeof score === 'number') single.setScore(score);
  const tags = params.tags as string | undefined;
  if (tags !== undefined) single._setTags(tags);
  await single.sync();

  const extra: Record<string, unknown> = {};
  if (title) extra.name = title;
  if (typeof params.image === 'string' && params.image) extra.image = params.image;
  if (params.startDate !== undefined) extra.startDate = params.startDate;
  if (params.finishDate !== undefined) extra.finishDate = params.finishDate;
  if (Object.keys(extra).length) {
    const stored = (await api.storage.get(address)) ?? {};
    await api.storage.set(address, { ...stored, ...extra });
  }

  return entryJson(single);
}

/// The entry a title currently matches, without touching the account.
///
/// The app asks this when it opens a title's page, so it can show that title's
/// controls. It searches and reads, and never adds a status, progress or entry:
/// a page that is merely opened must not change the list. [provider] is not
/// stored here for the same reason - only signing in changes which service is
/// the main one.
export async function handleEntryFind(params: Record<string, unknown>): Promise<Record<string, unknown>> {
  const provider = namedProvider(params);
  const type = (params.type as 'anime' | 'manga') || 'anime';
  const title = (params.title as string) || '';
  // A match the user picked by hand wins over a fresh title search: that is
  // what the app stores when the search picks the wrong title.
  const chosen = (params.url as string) || '';

  if (chosen) {
    const single = entrySingle(params, chosen);
    await single.update();
    return {
      provider,
      type,
      found: true,
      entry: await entryJson(single),
      rating: await single.getRating(),
      statusOptions: single.getStatusCheckbox(),
      scoreOptions: single.getScoreCheckbox(),
    };
  }

  if (!title) return { provider, type, found: false, entry: null };

  const results = await search(title, type, {}, false, provider ?? '');
  if (!results.length) return { provider, type, found: false, entry: null };

  const single = entrySingle(params, results[0].url);
  await single.update();

  return {
    provider,
    type,
    found: true,
    entry: await entryJson(single),
    rating: await single.getRating(),
    statusOptions: single.getStatusCheckbox(),
    scoreOptions: single.getScoreCheckbox(),
  };
}

export async function handleEntryGet(params: Record<string, unknown>): Promise<Record<string, unknown>> {
  const type = (params.type as 'anime' | 'manga') || 'anime';
  const provider = effectiveProvider(params, type);
  const mediaId = params.mediaId as string | number;
  const url = (params.url as string) || buildUrl(provider, type, mediaId);

  const single = entrySingle(params, url);
  await single.update();
  return entryJson(single);
}

export async function handleEntryUpdate(params: Record<string, unknown>): Promise<Record<string, unknown>> {
  const type = (params.type as 'anime' | 'manga') || 'anime';
  // A call that names no service keeps its entry here instead of on an
  // account: the same fields, in the same list, under an address the app can
  // ask about again.
  if (localRequest(params)) return writeLocal(params, type, false);

  const provider = effectiveProvider(params, type);
  const mediaId = params.mediaId as string | number;
  const url = (params.url as string) || buildUrl(provider, type, mediaId);

  const single = entrySingle(params, url);
  await single.update();

  const progress = params.progress as number | undefined;
  const status = params.status as number | undefined;
  const score = params.score as number | undefined;
  const volume = params.volume as number | undefined;
  const startDate = params.startDate as string | null | undefined;
  const finishDate = params.finishDate as string | null | undefined;
  const tags = params.tags as string | undefined;

  if (typeof progress === 'number') single.setEpisode(progress);
  if (typeof volume === 'number') single.setVolume(volume);
  if (typeof status === 'number') single.setStatus(status);
  if (typeof score === 'number') single.setScore(score);
  if (startDate !== undefined) single.setStartDate(startDate);
  if (finishDate !== undefined) single.setFinishDate(finishDate);
  if (tags !== undefined) single._setTags(tags);

  await single.sync();
  return entryJson(single);
}

export async function handleEntryAdd(params: Record<string, unknown>): Promise<Record<string, unknown>> {
  const type = (params.type as 'anime' | 'manga') || 'anime';
  if (localRequest(params)) return writeLocal(params, type, true);

  const provider = effectiveProvider(params, type);
  const mediaId = params.mediaId as string | number;
  const url = (params.url as string) || buildUrl(provider, type, mediaId);

  const single = entrySingle(params, url);
  await single.update();

  if (!single.isOnList()) {
    single.setStatus(definitions.status.Watching);
    const progress = params.progress as number | undefined;
    if (typeof progress === 'number') single.setEpisode(progress);
    const status = params.status as number | undefined;
    if (typeof status === 'number') single.setStatus(status);
    await single.sync();
  }

  return entryJson(single);
}

export async function handleEntryDelete(params: Record<string, unknown>): Promise<Record<string, unknown>> {
  const type = (params.type as 'anime' | 'manga') || 'anime';
  const provider = effectiveProvider(params, type);
  const mediaId = params.mediaId as string | number;
  const url = (params.url as string) || buildUrl(provider, type, mediaId);

  const single = entrySingle(params, url);
  await single.update();
  await single.delete();

  return { provider, mediaId, status: 'deleted' };
}

/// Whether one address already has an entry: the local list answers from the
/// record it stores, an account from its own list. An address no service
/// answers for cannot have an entry.
async function addressExists(url: string): Promise<boolean> {
  const address = localKey(url);
  if (address) return Boolean(await api.storage.get(address));
  if (!urlToSlug(url).path) return false;
  const single = getSingle(url);
  await single.update();
  return single.isOnList();
}

/// Which of these addresses already have an entry. Online and local addresses
/// answer the same way, and the answer says nothing about which kind an
/// address is.
export async function handleEntryExists(
  params: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  if (!Array.isArray(params.urls)) throw new Error('urls must be the addresses to ask about');
  const results: { url: unknown; exists: boolean }[] = [];
  for (const url of params.urls) {
    if (typeof url !== 'string' || !url) {
      results.push({ url, exists: false });
      continue;
    }
    results.push({ url, exists: await addressExists(url) });
  }
  return { results };
}
