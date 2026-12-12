// SPDX-License-Identifier: GPL-3.0

import { search } from '../../vendor/malsync/src/_provider/searchFactory';
import { getSingle, singleClasses } from '../../vendor/malsync/src/_provider/singleFactory';
import * as definitions from '../../vendor/malsync/src/_provider/definitions';
import * as helper from '../../vendor/malsync/src/_provider/helper';
import type { SyncTypes } from '../../vendor/malsync/src/_provider/helper';
import type { SingleAbstract } from '../../vendor/malsync/src/_provider/singleAbstract';
import { buildProviderUrl } from '../../vendor/malsync/src/utils/slugs';
import { api } from '../shim/api';

/// The parts of a tracker entry one progress write touches, kept apart from the
/// vendored class so a refused write can be checked without a network call.
export interface ProgressEntry {
  isOnList(): boolean;
  getEpisode(): number;
  setEpisode(episode: number): unknown;
  setStatus(status: number): unknown;
  handleScoreCheckbox(score: number): unknown;
  sync(): Promise<void>;
}

/// One entry as the reply and the reader's bar need it read back: what the
/// service holds now, and what it held before the write.
export interface TrackedEntry extends ProgressEntry {
  shortName: string;
  update(): Promise<void>;
  getTitle(): string;
  getUrl(): string;
  getStatus(): number;
  getScore(): number;
  getVolume(): number;
  getTotalVolumes(): number;
  getTotalEpisodes(): number;
  errorMessage?(error: unknown): string;
}

/// Writes one progress bump, and refuses when the service already holds
/// [progress] or more. A refusal writes nothing at all: not the chapter, not
/// the status, not the score, and the service is not asked to update.
///
/// malsync's own update path refuses that write the same way (it bails when its
/// current episode is at or past the incoming one), and this bridge has to as
/// well: opening a chapter that is already read, or one of an entry that is
/// already Completed, used to send that older number and move the account
/// backwards.
export async function writeProgress(
  single: ProgressEntry,
  progress: number,
  status?: number,
  score?: number,
): Promise<boolean> {
  if (single.isOnList() && single.getEpisode() >= progress) return false;
  if (status !== undefined) single.setStatus(status);
  if (score !== undefined) single.handleScoreCheckbox(score);
  single.setEpisode(progress);
  await single.sync();
  return true;
}

/// The setting that holds each service's sign-in. A service is written to only
/// while its setting holds a token: asking one that is not signed in is a
/// refused call, not a write.
const accountSettings: { mode: SyncTypes; key: string }[] = [
  { mode: 'MAL', key: 'malToken' },
  { mode: 'ANILIST', key: 'anilistToken' },
  { mode: 'KITSU', key: 'kitsuToken' },
  { mode: 'SIMKL', key: 'simklToken' },
  // Shikimori keeps its sign-in as an object rather than a bare token.
  { mode: 'SHIKI', key: 'shikiToken' },
  { mode: 'MANGABAKA', key: 'mangabakaToken' },
  { mode: 'ANIMEOSHI', key: 'animeoshiToken' },
];

function hasSignIn(value: unknown): boolean {
  if (typeof value === 'string') return value.length > 0;
  if (value && typeof value === 'object') {
    return Object.values(value as Record<string, unknown>).some(
      el => typeof el === 'string' && el.length > 0,
    );
  }
  return false;
}

/// Every service that holds a sign-in and can hold this type of entry, in a
/// fixed order. [skip] keeps the service the list screens already read out of
/// the fan-out, so one write is never sent to the same account twice.
export function signedInProviders(type: 'anime' | 'manga', skip: SyncTypes[] = []): SyncTypes[] {
  return accountSettings
    .filter(
      ({ mode, key }) =>
        !skip.includes(mode) &&
        helper.providers[mode][type] === true &&
        hasSignIn(api.settings.get(key)),
    )
    .map(({ mode }) => mode);
}

/// The address another service knows this entry by. Every provider's entry
/// accepts MyAnimeList's link and resolves its own id from it, so that one link
/// reaches them all; with no MAL id, only the services that also read an AniList
/// link can be reached, and the rest are left alone rather than guessed at.
function entryUrlFor(mode: SyncTypes, primary: SingleAbstract): string | null {
  const malUrl = primary.getMalUrl();
  if (malUrl) return malUrl;

  const ani = primary.getIds().ani;
  if (!ani) return null;
  const acceptsAniList: SyncTypes[] = ['ANILIST', 'MANGABAKA', 'ANIMEOSHI'];
  if (!acceptsAniList.includes(mode)) return null;
  return buildProviderUrl('ANILIST', primary.getType()!, ani);
}

/// Writes one progress bump to one entry and reports what the service holds
/// afterwards: the reply, the bar and the Undo state all come from here.
async function trackSingle(
  single: TrackedEntry,
  progress: number,
  status: number | undefined,
  score: number | undefined,
  type: 'anime' | 'manga',
): Promise<Record<string, unknown>> {
  await single.update();

  const wasOnList = single.isOnList();
  // What the entry held before this call. The bar's Undo puts these back
  // instead of stepping one chapter down: a status or a score this call set
  // otherwise stays, and chapter one would undo to zero. An entry that was
  // not on the list is restored by removing it again.
  const previous = {
    onList: wasOnList,
    progress: single.getEpisode(),
    status: single.getStatus(),
    score: single.getScore(),
  };
  // A new entry starts as "watching"; a status the caller sent (Completed,
  // from the "Set as completed?" answer) wins over it.
  const statusToWrite = status ?? (wasOnList ? undefined : definitions.status.Watching);
  const written = await writeProgress(single, progress, statusToWrite, score);

  // Read the entry back only after a write: the app has to know whether it
  // landed, not just that the call did not throw. `progress` below is what the
  // provider reports now, and `requested` is what was asked for.
  if (written) await single.update();

  const result: Record<string, unknown> = {
    status: written ? (wasOnList ? 'updated' : 'added') : 'stale',
    title: single.getTitle(),
    url: single.getUrl(),
    progress: single.getEpisode(),
    requested: progress,
    type,
    provider: single.shortName,
    // The entry state MAL-Sync shows in its result line:
    // Title | Status | Volume X/Y | Chapter X/Y | Score Z
    entryStatus: single.getStatus(),
    volume: single.getVolume(),
    totalVolumes: single.getTotalVolumes(),
    totalEpisodes: single.getTotalEpisodes(),
    score: single.getScore(),
    // The state to restore when the bar's Undo is pressed.
    previous,
  };
  // The app shows this instead of a progress bar that would pretend to have
  // moved: the service already holds the chapter the caller asked for, or more.
  if (!written) {
    result.message = `Already at or past this ${type === 'anime' ? 'episode' : 'chapter'}`;
  }
  return result;
}

/// Applies the same change to each service in [targets], one at a time, and
/// reports one line per service. A service that refuses or cannot be reached is
/// that line and nothing else: the rest still write.
export async function trackEach(
  targets: { provider: string; entry: () => TrackedEntry }[],
  progress: number,
  status: number | undefined,
  score: number | undefined,
  type: 'anime' | 'manga',
): Promise<Record<string, unknown>[]> {
  const outcomes: Record<string, unknown>[] = [];
  for (const { provider, entry } of targets) {
    let single: TrackedEntry | undefined;
    try {
      single = entry();
      const written = await trackSingle(single, progress, status, score, type);
      outcomes.push({
        provider: written.provider,
        status: written.status,
        progress: written.progress,
        message: written.message,
      });
    } catch (error) {
      const text =
        (single && single.errorMessage?.(error)) ||
        (error instanceof Error ? error.message : String(error));
      outcomes.push({ provider: single?.shortName ?? provider, status: 'failed', message: text });
    }
  }
  return outcomes;
}

export async function handleTrackAuto(params: Record<string, unknown>): Promise<Record<string, unknown>> {
  // Nothing named means the configured service, and this call must not change
  // it: an empty mode is how malsync's search asks for whatever is set. It
  // used to fall back to MyAnimeList and write that, so reading a chapter
  // could move a user onto an account they were not signed in to.
  const provider = typeof params.provider === 'string' ? (params.provider as string) : '';
  const type = (params.type as 'anime' | 'manga') || 'anime';
  const title = params.title as string;
  const chapter = params.chapter as number | undefined;
  const episode = params.episode as number | undefined;
  const progress = chapter ?? episode ?? 1;
  // The match the user picked by hand wins over a fresh title search: writing
  // to whatever the search returns first updates a different entry than the
  // one the app shows, and the user's own entry never moves.
  const chosen = typeof params.url === 'string' ? (params.url as string) : '';
  // An explicit status (e.g. Completed after the "Set as completed?" question).
  const status = typeof params.status === 'number' ? (params.status as number) : undefined;
  // An explicit score, chosen in the "Set as completed?" bar.
  const score = typeof params.score === 'number' ? (params.score as number) : undefined;

  // 1. Resolve the entry: the chosen match, or the first title-search result.
  let targetUrl = chosen;
  if (!targetUrl) {
    const results = await search(title, type, {}, false, provider);
    if (!results.length) {
      return { status: 'not_found', title, type, provider };
    }
    targetUrl = results[0].url;
  }

  // 2. The selected service's write. Its reply stays the one the list screens
  // read, and it is reported as one line among the services written to.
  const primary = getSingle(targetUrl);
  let result: Record<string, unknown>;
  try {
    result = await trackSingle(primary, progress, status, score, type);
  } catch (error) {
    const text =
      primary.errorMessage(error) || (error instanceof Error ? error.message : String(error));
    result = {
      status: 'failed',
      title,
      url: targetUrl,
      progress: 0,
      requested: progress,
      type,
      provider: primary.shortName,
      message: text,
    };
  }
  const providers: Record<string, unknown>[] = [
    { provider: result.provider, status: result.status, progress: result.progress },
  ];

  // A call that names one service writes to that one only: naming one is how
  // the app writes to a service it is not set to.
  if (provider) return { ...result, providers };

  // 3. The same change to every other service that is signed in. The selected
  // service is not in this list - it was written above, whether or not it holds
  // a sign-in, and signing in elsewhere does not take it out of the write.
  const primaryMode = helper.getSyncMode(type);
  const skip: SyncTypes[] = [primaryMode];
  // MyAnimeList's two modes share one account, so they are one sign-in.
  if (primaryMode === 'MAL' || primaryMode === 'MALAPI') skip.push('MAL', 'MALAPI');

  const targets: { provider: string; entry: () => TrackedEntry }[] = [];
  for (const mode of signedInProviders(type, skip)) {
    const name = helper.providers[mode].title;
    const url = entryUrlFor(mode, primary);
    if (!url) {
      providers.push({ provider: name, status: 'skipped', message: 'No shared entry link' });
      continue;
    }
    targets.push({ provider: name, entry: () => new singleClasses[mode](url) });
  }
  providers.push(...(await trackEach(targets, progress, status, score, type)));

  return { ...result, providers };
}
