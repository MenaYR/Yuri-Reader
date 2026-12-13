// SPDX-License-Identifier: GPL-3.0
// The entries this program keeps itself: a series with no account writes one
// through `entry.update` with no service named, reads it back by its local
// address, and finds it in the same list as any account's entries.
//
// Run with: npm test

// MUST load the test's own data folder before the shims
import './data_folder';
// MUST load shims before any MALSync vendor imports
import '../src/shim/index';

import assert from 'node:assert/strict';
import test from 'node:test';

import * as entry from '../src/routes/entry';
import * as settings from '../src/routes/settings';

import { singleClasses } from '../vendor/malsync/src/_provider/singleFactory';
import * as definitions from '../vendor/malsync/src/_provider/definitions';

test('an update that names no service keeps its entry here, under an address', async () => {
  // A series with no account has no service to name. The tracker's own local
  // list is where such an entry lives: malsync folds it into every list while
  // `localSync` is on, which is that setting's default (src/shim/api.ts).
  assert.equal(settings.handleSettingsGet({ key: 'localSync' }).value, true);

  const created = await entry.handleEntryUpdate({
    type: 'manga',
    title: 'A Shelf Of Its Own',
    status: definitions.status.Watching,
    progress: 3,
    score: 8,
    startDate: '2026-01-02',
    finishDate: '2026-02-03',
    image: 'https://example.test/cover.jpg',
  });
  const address = String(created.url);
  assert.match(address, /^local:\/\/local\/manga\/[0-9a-f]{16}$/);
  assert.equal(created.title, 'A Shelf Of Its Own');
  assert.equal(created.episode, 3);
  assert.equal(created.score, 8);
  assert.equal(created.startDate, '2026-01-02');
  assert.equal(created.finishDate, '2026-02-03');
  assert.equal(created.image, 'https://example.test/cover.jpg');
  assert.equal(created.onList, true);

  // The same title reaches the same entry, and what a call does not mention
  // keeps its value.
  const again = await entry.handleEntryUpdate({
    type: 'manga',
    title: 'A Shelf Of Its Own',
    progress: 4,
  });
  assert.equal(again.url, address);
  assert.equal(again.episode, 4);
  assert.equal(again.score, 8);
  assert.equal(again.startDate, '2026-01-02');

  // Reading it by its address is the same read as any other entry's.
  const read = await entry.handleEntryGet({ url: address, type: 'manga' });
  assert.equal(read.title, 'A Shelf Of Its Own');
  assert.equal(read.episode, 4);
  assert.equal(read.finishDate, '2026-02-03');
  assert.equal(read.image, 'https://example.test/cover.jpg');
});

test('the list holds a local entry, and an account that cannot answer does not hide it', async (t) => {
  const keys = ['syncMode', 'anilistToken'];
  const before = keys.map(key => settings.handleSettingsGet({ key }).value);
  t.after(() => keys.forEach((key, i) => settings.handleSettingsSet({ key, value: before[i] })));
  // AniList's list refuses a call with no token before it reaches the network.
  settings.handleSettingsSet({ key: 'syncMode', value: 'ANILIST' });
  settings.handleSettingsSet({ key: 'anilistToken', value: '' });

  const created = await entry.handleEntryUpdate({
    type: 'manga',
    title: 'Listed Without An Account',
    status: definitions.status.Watching,
    progress: 2,
    score: 6,
    startDate: '2026-03-04',
    finishDate: '2026-04-05',
  });

  const answer = await entry.handleEntryList({ type: 'manga' });
  const found = (answer.results as Record<string, unknown>[]).find(
    item => item.url === created.url,
  );
  assert.ok(found, 'the local entry is not in the list');
  assert.equal(found.score, 6);
  assert.equal(found.status, definitions.status.Watching);
  assert.equal(found.startDate, '2026-03-04');
  assert.equal(found.finishDate, '2026-04-05');
  // The account's half is reported in its own line, not as an empty list.
  assert.equal(typeof answer.error, 'string');

  // A state none of the local entries is in answers an empty list, not that
  // line: switching the state filter is not an account failure.
  const completed = await entry.handleEntryList({
    type: 'manga',
    status: definitions.status.Completed,
  });
  assert.deepEqual(completed.results, []);
});

test('addresses answer which entries exist, without saying which kind they are', async (t) => {
  const realMal = singleClasses.MAL;
  const before = settings.handleSettingsGet({ key: 'syncMode' }).value;
  t.after(() => {
    singleClasses.MAL = realMal;
    settings.handleSettingsSet({ key: 'syncMode', value: before });
  });
  settings.handleSettingsSet({ key: 'syncMode', value: 'MAL' });

  class NamedMal {
    shortName = 'MyAnimeList';
    constructor(readonly url: string) {}
    update = async () => {};
    isOnList = () => this.url.endsWith('/1');
  }
  singleClasses.MAL = NamedMal as unknown as typeof singleClasses.MAL;

  const created = await entry.handleEntryUpdate({ type: 'manga', title: 'Asked About Later' });
  const gone = `local://local/manga/${'0'.repeat(16)}`;
  const answer = await entry.handleEntryExists({
    urls: [
      created.url,
      gone,
      'https://myanimelist.net/manga/1',
      'https://myanimelist.net/manga/2',
    ],
  });
  assert.deepEqual(answer.results, [
    { url: created.url, exists: true },
    { url: gone, exists: false },
    { url: 'https://myanimelist.net/manga/1', exists: true },
    { url: 'https://myanimelist.net/manga/2', exists: false },
  ]);
  // The shape says nothing about which kind an address is.
  for (const item of answer.results as Record<string, unknown>[]) {
    assert.deepEqual(Object.keys(item).sort(), ['exists', 'url']);
  }
});
