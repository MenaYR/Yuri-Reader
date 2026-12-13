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
import { getSingle, singleClasses } from '../vendor/malsync/src/_provider/singleFactory';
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

test('signing out of a named service leaves the service the app is set to alone', async (t) => {
  // A service may be signed out without being the one the app shows, so all of
  // a reader's sign-ins can be cleared one by one. Only the named service's own
  // keys go: the selected one keeps its token and refresh, and the selection
  // itself does not move.
  const keys = ['syncMode', 'anilistToken', 'malToken', 'malRefresh'];
  const before = keys.map(key => settings.handleSettingsGet({ key }).value);
  t.after(() => {
    keys.forEach((key, i) => settings.handleSettingsSet({ key, value: before[i] }));
  });
  settings.handleSettingsSet({ key: 'syncMode', value: 'MAL' });
  settings.handleSettingsSet({ key: 'anilistToken', value: 'signed-in' });
  settings.handleSettingsSet({ key: 'malToken', value: 'signed-in' });
  settings.handleSettingsSet({ key: 'malRefresh', value: 'refresh' });

  const answer = await auth.handleAuthLogout({ provider: 'anilist' });
  assert.equal(answer.status, 'ok');
  assert.equal(settings.handleSettingsGet({ key: 'anilistToken' }).value, '');
  assert.equal(settings.handleSettingsGet({ key: 'malToken' }).value, 'signed-in');
  assert.equal(settings.handleSettingsGet({ key: 'malRefresh' }).value, 'refresh');
  assert.equal(settings.handleSettingsGet({ key: 'syncMode' }).value, 'MAL');

  // A service the tracker does not know is still refused.
  await assert.rejects(auth.handleAuthLogout({ provider: 'not-a-service' }));
  // A service with no sign-in answers cleanly, and changes nothing.
  const empty = await auth.handleAuthLogout({ provider: 'simkl' });
  assert.equal(empty.status, 'ok');
  assert.equal(settings.handleSettingsGet({ key: 'malToken' }).value, 'signed-in');
});

test('the AniList address starts the token sign-in on this app return', () => {
  // AniList refuses an authorize address that does not name its grant, so the
  // one the bridge hands out always names `token`, on a computer and on a
  // phone, and comes back to this app's own address rather than another
  // program's.
  const returns = 'http://localhost:43824/success?code=1337';
  const desktop = auth.handleAuthBegin({ provider: 'anilist' });
  const desktopUrl = new URL(String(desktop.url));
  assert.equal(desktopUrl.origin + desktopUrl.pathname, 'https://anilist.co/api/v2/oauth/authorize');
  assert.equal(desktopUrl.searchParams.get('client_id'), '13587');
  assert.equal(desktopUrl.searchParams.get('response_type'), 'token');
  assert.equal(desktopUrl.searchParams.get('redirect_uri'), returns);
  assert.equal(desktopUrl.searchParams.get('state'), desktop.state);
  assert.equal(desktop.port, 43824);

  const platform = process.platform;
  Object.defineProperty(process, 'platform', { value: 'android' });
  try {
    const phone = auth.handleAuthBegin({ provider: 'anilist' });
    const phoneUrl = new URL(String(phone.url));
    assert.equal(phoneUrl.searchParams.get('client_id'), '13588');
    assert.equal(phoneUrl.searchParams.get('response_type'), 'token');
    assert.equal(phoneUrl.searchParams.get('redirect_uri'), returns);
    assert.equal(phoneUrl.searchParams.get('state'), phone.state);
  } finally {
    Object.defineProperty(process, 'platform', { value: platform });
  }
});

test('no sign-in address handed out belongs to another program', () => {
  // Every address a caller can get is `auth.begin`'s, so it either starts its
  // own grant and returns here, or there is no address at all: an address that
  // goes back to malsync or to a service's own page would hand the answer to
  // that program instead of to this app.
  const begun = auth.handleAuthGetUrl({ provider: 'anilist' });
  const url = new URL(String(begun.url));
  assert.equal(url.hostname, 'anilist.co');
  assert.equal(url.searchParams.get('response_type'), 'token');
  assert.equal(url.searchParams.get('redirect_uri'), 'http://localhost:43824/success?code=1337');

  for (const provider of ['mal', 'kitsu', 'simkl', 'shikimori', 'mangabaka']) {
    const answer = auth.handleAuthGetUrl({ provider });
    assert.equal(answer.url, undefined, `${provider} still hands out an address`);
    assert.equal(typeof answer.error, 'string', `${provider} says no line`);
  }
});

test('a write that names a service leaves the service the lists read alone', async (t) => {
  // Naming a service is the app's way of writing to an account it is not set
  // to. It used to store that name as the one the lists are read from, so
  // reading a chapter moved the whole list - and the red `Main` badge - onto
  // that account. The name now picks the service for this one call.
  const before = settings.handleSettingsGet({ key: 'syncMode' }).value;
  const realMal = singleClasses.MAL;
  t.after(() => {
    singleClasses.MAL = realMal;
    settings.handleSettingsSet({ key: 'syncMode', value: before });
  });
  settings.handleSettingsSet({ key: 'syncMode', value: 'ANILIST' });

  const calls: string[] = [];
  class NamedMal {
    shortName = 'MyAnimeList';
    url: string;
    constructor(url: string) {
      this.url = url;
    }
    update = async () => {
      calls.push('update');
    };
    sync = async () => {
      calls.push('sync');
    };
    setEpisode = (episode: number) => {
      calls.push(`episode:${episode}`);
    };
    setVolume = () => {};
    setStatus = () => {};
    setScore = () => {};
    setStartDate = () => {};
    setFinishDate = () => {};
    _setTags = () => {};
    getPageId = () => this.url;
    getCacheKey = () => this.url;
    getUrl = () => this.url;
    getDisplayUrl = () => this.url;
    getTitle = () => 'A Title';
    getImage = () => '';
    getType = () => 'manga';
    getStatus = () => definitions.status.Watching;
    getScore = () => 0;
    getAbsoluteScore = () => 0;
    getEpisode = () => 1;
    getVolume = () => 0;
    getTotalEpisodes = () => 10;
    getTotalVolumes = () => 0;
    getStartDate = () => '';
    getFinishDate = () => '';
    getRewatchCount = () => 0;
    _getTags = () => '';
    isOnList = () => true;
    isAuthenticated = () => true;
  }
  singleClasses.MAL = NamedMal as unknown as typeof singleClasses.MAL;

  const answer = await entry.handleEntryUpdate({
    provider: 'MAL',
    url: 'https://myanimelist.net/manga/1',
    type: 'manga',
    progress: 4,
  });

  // The account the list screens read from is untouched...
  assert.equal(settings.handleSettingsGet({ key: 'syncMode' }).value, 'ANILIST');
  // ...and the write still went to the service the call named.
  assert.equal(answer.shortName, 'MyAnimeList');
  assert.equal(answer.url, 'https://myanimelist.net/manga/1');
  assert.deepEqual(calls, ['update', 'episode:4', 'sync']);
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

test('a write reaches every signed-in service, and one refusal does not stop the rest', async (t) => {
  // Signing in to a second service used to do nothing but switch which list the
  // app showed, so progress read on one account never reached the other. Both
  // sign-ins now get the same chapter, and one of them refusing (expired token,
  // no network) is one line in the reply rather than an end to the write.
  const before = {
    mal: settings.handleSettingsGet({ key: 'malToken' }).value,
    anilist: settings.handleSettingsGet({ key: 'anilistToken' }).value,
  };
  t.after(() => {
    settings.handleSettingsSet({ key: 'malToken', value: before.mal });
    settings.handleSettingsSet({ key: 'anilistToken', value: before.anilist });
  });
  settings.handleSettingsSet({ key: 'malToken', value: 'signed-in' });
  settings.handleSettingsSet({ key: 'anilistToken', value: 'signed-in' });

  const signedIn = track.signedInProviders('manga');
  assert.ok(signedIn.includes('MAL'), 'MyAnimeList was not found signed in');
  assert.ok(signedIn.includes('ANILIST'), 'AniList was not found signed in');

  const written: string[] = [];
  const entry = (name: string, refusal?: string) => ({
    shortName: name,
    update: async () => {},
    isOnList: () => false,
    getEpisode: () => 0,
    setEpisode: () => {},
    setStatus: () => {},
    handleScoreCheckbox: () => {},
    getStatus: () => definitions.status.Watching,
    getScore: () => 0,
    getTitle: () => 'A Title',
    getUrl: () => 'https://myanimelist.net/manga/1',
    getVolume: () => 0,
    getTotalVolumes: () => 0,
    getTotalEpisodes: () => 10,
    sync: async () => {
      if (refusal) throw new Error(refusal);
      written.push(name);
    },
  });

  const outcomes = await track.trackEach(
    [
      { provider: 'MyAnimeList', entry: () => entry('MAL') },
      { provider: 'AniList', entry: () => entry('AniList', 'Please authenticate with AniList') },
      { provider: 'Kitsu', entry: () => entry('Kitsu') },
    ],
    5,
    undefined,
    undefined,
    'manga',
  );

  assert.deepEqual(written.sort(), ['Kitsu', 'MAL']);
  assert.deepEqual(
    outcomes.map(outcome => outcome.status),
    ['added', 'failed', 'added'],
  );
  assert.match(String(outcomes[1].message), /authenticate/);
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
