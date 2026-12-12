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
import { spawn, spawnSync } from 'node:child_process';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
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
    auth.handleAuthUser,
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

test('the account call reports not signed in instead of failing', async () => {
  // AniList refuses at the token check, before any request, so an account the
  // bridge holds no login for is an answer: the settings screen shows
  // "Not signed in" rather than an error.
  settings.handleSettingsSet({ key: 'syncMode', value: 'ANILIST' });
  settings.handleSettingsSet({ key: 'anilistToken', value: '' });
  const profile = await auth.handleAuthUser();
  assert.equal(profile.authenticated, false);
  assert.equal(profile.name, '');
  settings.handleSettingsSet({ key: 'syncMode', value: 'MAL' });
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

test('the service keeps its files in the folder it is told', () => {
  // A phone has no home directory the app may write to, so the folder comes
  // from the environment and is created there. Loaded in a child process: the
  // folder is read once, when the shim is imported.
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'yurisync-'));
  const dataDir = path.join(root, 'data');
  const shim = path.join(__dirname, '..', 'src', 'shim', 'index');
  const child = spawnSync(process.execPath, ['-e', `require(${JSON.stringify(shim)})`], {
    env: { ...process.env, YURISYNC_DATA_DIR: dataDir },
    encoding: 'utf8',
  });
  assert.equal(child.status, 0, child.stderr);
  assert.ok(fs.existsSync(dataDir), 'the folder it was told was not created');
  fs.rmSync(root, { recursive: true, force: true });
});

test('the service exits when its app closes the input pipe', { timeout: 15000 }, async (t) => {
  // The app holds the other end of stdin for as long as it lives, so closing
  // it is how the service learns the app is gone. Left behind, it would keep
  // its loopback port and the next launch would run a second one.
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'yurisync-'));
  const child = spawn(
    process.execPath,
    [path.join(__dirname, '..', 'src', 'server.js')],
    {
      env: { ...process.env, YURISYNC_DATA_DIR: path.join(root, 'data') },
      stdio: ['pipe', 'pipe', 'pipe'],
    },
  );
  t.after(() => {
    child.kill();
    fs.rmSync(root, { recursive: true, force: true });
  });
  child.stderr.resume();

  await new Promise<void>((resolve, reject) => {
    let out = '';
    child.stdout.on('data', (chunk) => {
      out += chunk.toString();
      if (out.includes('READY:')) resolve();
    });
    child.once('exit', (code) => reject(new Error(`exited before ready (${code})`)));
  });

  const exited = new Promise<number | null>((resolve) => child.once('exit', resolve));
  child.stdin.end();
  assert.equal(await exited, 0);
});
