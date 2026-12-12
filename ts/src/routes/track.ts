// SPDX-License-Identifier: GPL-3.0

import { search } from '../../vendor/malsync/src/_provider/searchFactory';
import { getSingle } from '../../vendor/malsync/src/_provider/singleFactory';
import * as definitions from '../../vendor/malsync/src/_provider/definitions';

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

  // 2. Get or create entry
  const single = getSingle(targetUrl);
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
