// SPDX-License-Identifier: GPL-3.0
// What a list row tells the app about how far a title is read, and what a
// single entry tells the title page. malsync counts an anime's episodes and a
// manga's chapters in the same field (`watchedEp`, `getEpisode`) and keeps the
// volumes apart, so a manga row built from the volume counters read "0/0" for
// almost every reader.
//
// Run with: npm test

// MUST load the test's own data folder before the shims
import './data_folder';
// MUST load shims before any MALSync vendor imports
import '../src/shim/index';

import assert from 'node:assert/strict';
import test from 'node:test';

import * as entry from '../src/routes/entry';
import * as listFactory from '../vendor/malsync/src/_provider/listFactory';
import type { listElement } from '../vendor/malsync/src/_provider/listAbstract';
import * as definitions from '../vendor/malsync/src/_provider/definitions';

/// One entry as malsync's list classes build it: chapters read in `watchedEp`,
/// volumes in `readVol`, chapter total in `totalEp`, volume total in `totalVol`.
function mangaRow(overrides: Partial<listElement> = {}): listElement {
  return {
    uid: 'manga-1',
    malId: 1,
    apiCacheKey: 1,
    cacheKey: 1,
    type: 'manga',
    title: 'A Read Title',
    url: 'https://myanimelist.net/manga/1',
    score: 7,
    watchedEp: 30,
    readVol: 3,
    totalEp: 42,
    totalVol: 5,
    status: 1,
    startDate: '2026-01-02',
    finishDate: null,
    rewatchCount: 0,
    image: 'https://example.test/cover.jpg',
    tags: '',
    ...overrides,
  } as unknown as listElement;
}

/// One service's answer, as the route reads it: a list whose every row is
/// [rows]. The factory is replaced for the length of the test - the route asks
/// it for a list on every call, and a real one would reach the network.
async function withRows<T>(rows: listElement[], run: () => Promise<T>): Promise<T> {
  const factory = listFactory as unknown as {
    getList: (...args: unknown[]) => Promise<{ getCompleteList(): Promise<listElement[]> }>;
  };
  const real = factory.getList;
  factory.getList = async () => ({ getCompleteList: async () => rows });
  try {
    return await run();
  } finally {
    factory.getList = real;
  }
}

test('a manga list row carries its chapters, and its volumes in their own slots', async () => {
  const answer = await withRows([mangaRow()], () =>
    entry.handleEntryList({ type: 'manga', status: definitions.status.All }),
  );
  const rows = answer.results as Record<string, unknown>[];
  assert.equal(rows.length, 1);

  const row = rows[0];
  // The row the app draws as "Chapter: 30/42".
  assert.equal(row.progress, 30);
  assert.equal(row.total, 42);
  // The volumes keep their own slots, with the entry's own numbers.
  assert.equal(row.volume, 3);
  assert.equal(row.totalVolume, 5);
  // Reading a row is not a write: the rest of it is the entry as it stands.
  assert.equal(row.title, 'A Read Title');
  assert.equal(row.score, 7);
  assert.equal(row.status, 1);
});

test('an anime row still carries its episodes, and no volumes', async () => {
  const anime = mangaRow({
    uid: 'anime-1',
    type: 'anime',
    title: 'A Watched Title',
    url: 'https://myanimelist.net/anime/1',
    watchedEp: 12,
    readVol: undefined,
    totalEp: 24,
    totalVol: undefined,
  });
  const answer = await withRows([anime], () =>
    entry.handleEntryList({ type: 'anime', status: definitions.status.All }),
  );
  const row = (answer.results as Record<string, unknown>[])[0];

  assert.equal(row.progress, 12);
  assert.equal(row.total, 24);
  // An anime has no volume counters of its own.
  assert.equal(row.volume, null);
  assert.equal(row.totalVolume, null);
});

test('the single entry the title page reads keeps chapters and volumes apart', async () => {
  // A manga's chapters are malsync's `episode` and its volumes the separate
  // `volume`, exactly as the write path sets them: a title page that opened a
  // manga must not read its volumes as the chapter it is on.
  const created = await entry.handleEntryUpdate({
    type: 'manga',
    title: 'Chapters Of Its Own',
    progress: 9,
    volume: 2,
    status: definitions.status.Watching,
  });
  const read = await entry.handleEntryGet({ url: String(created.url), type: 'manga' });

  assert.equal(read.episode, 9);
  assert.equal(read.volume, 2);
});
