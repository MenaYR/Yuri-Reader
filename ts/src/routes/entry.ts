// SPDX-License-Identifier: GPL-3.0

import {
  getSingle,
  singleClasses,
} from '../../vendor/malsync/src/_provider/singleFactory';
import { getList } from '../../vendor/malsync/src/_provider/listFactory';
import { search } from '../../vendor/malsync/src/_provider/searchFactory';
import type { listElement } from '../../vendor/malsync/src/_provider/listAbstract';
import type { SingleAbstract } from '../../vendor/malsync/src/_provider/singleAbstract';
import type { SyncTypes } from '../../vendor/malsync/src/_provider/helper';
import * as definitions from '../../vendor/malsync/src/_provider/definitions';
import * as helper from '../../vendor/malsync/src/_provider/helper';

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

/// One entry of the tracked list, in the shape a list needs: what to draw
/// (title, cover, progress) and how to open it (url, mediaId).
function listEntryToJson(entry: listElement): Record<string, unknown> {
  const isAnime = entry.type === 'anime';
  return {
    uid: entry.uid,
    malId: entry.malId,
    type: entry.type,
    title: entry.title,
    url: entry.url,
    score: entry.score,
    progress: isAnime ? entry.watchedEp : entry.readVol ?? 0,
    total: isAnime ? entry.totalEp : entry.totalVol ?? 0,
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

/// The tracked list of the service the app is set to, the same list the
/// MAL-Sync app itself shows: malsync's own list classes do the fetching.
/// [status] is malsync's
/// numbering (1 watching, 2 completed, 3 on hold, 4 dropped, 6 plan to watch,
/// 7 everything).
///
/// The list is the one the app is set to. Reading it is not a reason to change
/// that setting: malsync's list classes pick it themselves, and only signing in
/// (or the settings row) says which account is the main one.
export async function handleEntryList(params: Record<string, unknown>): Promise<Record<string, unknown>> {
  const provider = namedProvider(params);
  const type = (params.type as 'anime' | 'manga') || 'anime';
  const status =
    typeof params.status === 'number' ? (params.status as number) : definitions.status.All;

  const list = await getList(status, type);
  const entries = await list.getCompleteList();

  return { provider, type, status, results: entries.map(listEntryToJson) };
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
      entry: singleToJson(single),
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
    entry: singleToJson(single),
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
  return singleToJson(single);
}

export async function handleEntryUpdate(params: Record<string, unknown>): Promise<Record<string, unknown>> {
  const type = (params.type as 'anime' | 'manga') || 'anime';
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
  return singleToJson(single);
}

export async function handleEntryAdd(params: Record<string, unknown>): Promise<Record<string, unknown>> {
  const type = (params.type as 'anime' | 'manga') || 'anime';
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

  return singleToJson(single);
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
