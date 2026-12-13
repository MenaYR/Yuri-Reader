// SPDX-License-Identifier: GPL-3.0

import type { listElement } from '../../vendor/malsync/src/_provider/listAbstract';
import {
  generateSync,
  getListProvider,
  retriveLists,
  syncList,
} from '../../vendor/malsync/src/utils/syncHandler';

type ListType = 'anime' | 'manga';

/// A list entry as malsync builds it, plus the fields its own list sync pages
/// add: a slave's planned change, and a missing entry's target service and the
/// error its write came back with.
type WireSource = listElement & {
  diff?: Record<string, unknown> | boolean;
  syncType?: string;
  error?: unknown;
};

/// One entry on the wire, under malsync's own names: the page that shows this
/// reads `watchedEp`, `readVol`, `rewatchCount` and a slave's `diff`, and the
/// whole answer is handed back to `syncList` on a run. Only what a list page
/// cannot use is left out: closures, images, totals, tags and caches.
function wireEntry(entry: WireSource): Record<string, unknown> {
  return {
    uid: entry.uid,
    malId: entry.malId,
    type: entry.type,
    title: entry.title,
    url: entry.url,
    score: entry.score,
    watchedEp: entry.watchedEp,
    readVol: entry.readVol,
    status: entry.status,
    startDate: entry.startDate,
    finishDate: entry.finishDate,
    rewatchCount: entry.rewatchCount,
    diff: entry.diff,
  };
}

function wireMissing(entry: WireSource): Record<string, unknown> {
  return { ...wireEntry(entry), syncType: entry.syncType, error: entry.error ?? null };
}

/// The page's own grouping: one card per title, its entries for the services
/// that lack it listed together. Flattened back out in group order, so the same
/// title's entries stay next to each other in the answer.
function groupByTitle(entries: WireSource[]): WireSource[] {
  const groups = new Map<unknown, WireSource[]>();
  for (const entry of entries) {
    const group = groups.get(entry.malId);
    if (group) group.push(entry);
    else groups.set(entry.malId, [entry]);
  }
  return [...groups.values()].flat();
}

/// The state line `retriveLists` left on a provider, as the page reads it. A
/// provider whose rejection carried no message (Simkl throws bare strings, and
/// malsync's error text is built from `error.message`) leaves `undefined`
/// there, and malsync's own page then shows nothing for it; JSON cannot carry
/// that, so it reads as an empty line rather than a missing provider.
function stateText(text: unknown): string {
  return typeof text === 'string' ? text : '';
}

/// A provider's list class, as this route reaches it: the class malsync's
/// providers are, narrowed to the two members a retrieval calls.
type ListProviderClass = new (
  status: number,
  listType: ListType,
) => {
  getCompleteList(): Promise<listElement[]>;
  errorMessage(error: unknown): unknown;
};

/// What `retriveLists` fetches a provider's list with, minus malsync's own
/// `getList`: that one logs every rejection with its stack, and on this page a
/// service that is not signed in, or that does not support the chosen type, is
/// an ordinary answer - its text is the state line the tile prints. So the
/// rejection is passed on silently, carrying the provider's own text exactly as
/// `getList` throws it, and the tile reads the same.
function retrieveQuietly(Prov: ListProviderClass, type: ListType): Promise<listElement[]> {
  const listProvider = new Prov(7, type);
  return listProvider.getCompleteList().catch(e => {
    throw listProvider.errorMessage(e);
  });
}

/// The last answer each type produced. A run may only write entries this
/// service handed out, so this is what a run is checked against; it is dropped
/// once used, because the answer it holds no longer describes the accounts.
const lastState: Record<ListType, { updates: unknown; missing: unknown } | null> = {
  anime: null,
  manga: null,
};

/// Key order differs between a map built here and one parsed from the app's
/// own JSON, and the values are what matter, so both sides are compared sorted.
function canonical(value: unknown): string {
  return JSON.stringify(value, (_key, item) =>
    item && typeof item === 'object' && !Array.isArray(item)
      ? Object.fromEntries(Object.entries(item).sort(([a], [b]) => (a < b ? -1 : 1)))
      : item,
  );
}

/// What the List Sync page shows before it syncs anything: one line per
/// service, the entries that carry a change, and the titles a service is
/// missing.
///
/// This walks the same steps as malsync's own page over the same seven
/// providers. A service that is not signed in is its own line: its list call
/// fails, the provider's text carries the reason, and the other six still
/// report. The text is passed on as `retriveLists` left it - "Done" and
/// "Please authenticate with ..." are that page's, not this route's.
export async function handleListSyncState(
  params: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const type: ListType = params.type === 'manga' ? 'manga' : 'anime';

  // Built fresh on every call: `retriveLists` writes each provider's state line
  // and list into these blocks, and a reused one would report a list an account
  // may no longer hold.
  const providerList = getListProvider({
    mal: { text: 'Init', list: null, master: false },
    anilist: { text: 'Init', list: null, master: false },
    kitsu: { text: 'Init', list: null, master: false },
    mangabaka: { text: 'Init', list: null, master: false },
    simkl: { text: 'Init', list: null, master: false },
    shiki: { text: 'Init', list: null, master: false },
    animeoshi: { text: 'Init', list: null, master: false },
  });

  const { master, slaves, typeArray } = await retriveLists(providerList, type, retrieveQuietly);

  const list: Record<string, { diff: boolean; master: WireSource; slaves: WireSource[] }> = {};
  const missing: WireSource[] = [];
  // The page syncs in mirror mode: the account the app is set to is the one
  // every other signed-in service is made to match. `master` is `false` when no
  // service is signed in, and the vendored signature only says `object`.
  generateSync(master as unknown as object, slaves, 'mirror', typeArray, list, missing);

  const updates: Record<string, unknown>[] = [];
  for (const key of Object.keys(list)) {
    const entry = list[key];
    if (!entry.diff) continue;
    updates.push({
      index: Number(key),
      master: wireEntry(entry.master),
      slaves: entry.slaves.map(wireEntry),
    });
  }

  const grouped = groupByTitle(missing).map(wireMissing);

  const providers = providerList.map(provider => ({
    providerType: provider.providerType,
    state: stateText(provider.providerSettings.text),
    count: provider.providerSettings.list ? provider.providerSettings.list.length : null,
    master: provider.providerSettings.master === true,
  }));

  lastState[type] = { updates, missing: grouped };

  return {
    // What the page counts as its item number: every entry that carries a
    // change, plus every missing title that has not been refused yet.
    items: updates.length + grouped.filter(entry => !entry.error).length,
    providers,
    updates,
    missing: grouped,
  };
}

/// Writes what `listsync.state` answered, and nothing else: the payload must be
/// that answer, entry for entry, so a caller cannot hand over a list of its own
/// and have it written to the accounts. The answer is used once - a second run
/// starts with a fresh state, because the accounts have moved since.
export async function handleListSyncRun(
  params: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const offeredList = params.list;
  const offeredMissing = params.missing;
  if (!Array.isArray(offeredList) || !Array.isArray(offeredMissing)) {
    throw new Error('list and missing are the arrays listsync.state answered with');
  }

  // Named when the caller says which type it looked at; otherwise whichever
  // stored answer the payload actually is.
  const named: ListType | null =
    params.type === 'manga' ? 'manga' : params.type === 'anime' ? 'anime' : null;
  const candidates: ListType[] = named ? [named] : ['anime', 'manga'];
  const type = candidates.find(candidate => {
    const state = lastState[candidate];
    return (
      state !== null &&
      canonical(state.updates) === canonical(offeredList) &&
      canonical(state.missing) === canonical(offeredMissing)
    );
  });
  if (!type) {
    throw new Error('This is not a list state this service handed out: call listsync.state first');
  }
  lastState[type] = null;

  const list: Record<string, { diff: boolean; master: unknown; slaves: unknown[] }> = {};
  for (const update of offeredList) {
    list[String(update.index)] = { diff: true, master: update.master, slaves: update.slaves };
  }
  const missing = offeredMissing.map(entry => ({ ...entry }));
  const before = missing.length;

  await syncList(list, missing);

  // `syncList` clears an entry's change flag once its write landed, and removes
  // a missing entry from the array once its entry was created.
  let written = 0;
  for (const key in list) {
    if (!list[key].diff) written += 1;
  }
  written += before - missing.length;

  return { status: 'ok', written };
}
