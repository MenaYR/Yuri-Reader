// SPDX-License-Identifier: GPL-3.0
// Contract test for the bridge against the vendored MALSync code.
//
// The malsync submodule is synced as a whole, and nothing in its own build
// tells us when a factory, a status value or a settings helper stops existing.
// This file asserts only what the bridge itself depends on, so a sync that
// breaks it fails here instead of in the app.
//
// Run with: npm test

// MUST load shims before any MALSync vendor imports
import '../src/shim/index';

import assert from 'node:assert/strict';
import test from 'node:test';

import * as auth from '../src/routes/auth';
import * as entry from '../src/routes/entry';
import * as meta from '../src/routes/meta';
import * as search from '../src/routes/search';
import * as settings from '../src/routes/settings';
import * as track from '../src/routes/track';

import { getList } from '../vendor/malsync/src/_provider/listFactory';
import { getOverview } from '../vendor/malsync/src/_provider/metaDataFactory';
import { search as malsyncSearch } from '../vendor/malsync/src/_provider/searchFactory';
import { getSingle } from '../vendor/malsync/src/_provider/singleFactory';
import * as definitions from '../vendor/malsync/src/_provider/definitions';
import * as helper from '../vendor/malsync/src/_provider/helper';

test('every bridge operation is still exported', () => {
  const handlers = [
    auth.handleAuthGetUrl,
    auth.handleAuthExchange,
    auth.handleAuthRefresh,
    auth.handleAuthLogout,
    entry.handleEntryList,
    entry.handleEntryFind,
    entry.handleEntryGet,
    entry.handleEntryUpdate,
    entry.handleEntryAdd,
    entry.handleEntryDelete,
    meta.handleEntryMeta,
    search.handleSearch,
    settings.handleSettingsSet,
    settings.handleSettingsGet,
    settings.handleSettingsList,
    track.handleTrackAuto,
  ];
  for (const handler of handlers) {
    assert.equal(typeof handler, 'function');
  }
});

test('the tracker factories the bridge calls still exist', () => {
  assert.equal(typeof malsyncSearch, 'function');
  assert.equal(typeof getSingle, 'function');
  assert.equal(typeof getList, 'function');
  assert.equal(typeof getOverview, 'function');
  assert.equal(typeof helper.getSyncMode, 'function');
});

test('the tracker status values the bridge writes still exist', () => {
  // These numbers are stored in the app's database, so a change here would
  // silently rewrite a reader's progress.
  assert.equal(definitions.status.Watching, 1);
  assert.equal(definitions.status.Completed, 2);
  assert.equal(definitions.status.Onhold, 3);
  assert.equal(definitions.status.Dropped, 4);
  assert.equal(definitions.status.PlanToWatch, 6);
});

test('settings survive a round trip through the bridge', () => {
  settings.handleSettingsSet({ key: 'syncMode', value: 'MAL' });
  const read = settings.handleSettingsGet({ key: 'syncMode' });
  assert.equal(read.value, 'MAL');
  const listed = settings.handleSettingsList();
  assert.equal(typeof listed.settings, 'object');
});

test('signing out is refused for a service the bridge is not set to', async () => {
  // Only the active service has a sign-in to forget, so a request for another
  // one must not clear anything. AniList is checked while MAL is active: the
  // call stops before it can touch either account's keys.
  settings.handleSettingsSet({ key: 'syncMode', value: 'MAL' });
  await assert.rejects(auth.handleAuthLogout({ provider: 'anilist' }));
  await assert.rejects(auth.handleAuthLogout({ provider: 'not-a-service' }));
});

test('a write below the known progress is refused, and the service is not updated', async () => {
  // Reading an older chapter, or opening a chapter of an entry that is already
  // Completed, must not move the account backwards. The guard sits on the one
  // write path, so a lower number never reaches the service: no chapter, no
  // status and no score are written, and no sync is made.
  const single = {
    isOnList: () => true,
    getEpisode: () => 42,
    setEpisode: () => assert.fail('an older chapter was written'),
    setStatus: () => assert.fail('a status was written'),
    handleScoreCheckbox: () => assert.fail('a score was written'),
    sync: async () => assert.fail('the service was asked to update'),
  };
  assert.equal(await track.writeProgress(single, 10, definitions.status.Completed, 8), false);
});
