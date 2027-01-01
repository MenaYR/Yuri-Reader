// SPDX-License-Identifier: GPL-3.0
// A persistent localStorage for MALSync's own caches, backed by a JSON file in
// the same data folder as the service's settings and storage.

import * as fs from 'fs';
import * as path from 'path';
import { DATA_DIR } from './api';

const STORAGE_FILE = path.join(DATA_DIR, 'localstorage.json');

let loaded = false;
let store: Record<string, string> = {};

function load(): void {
  if (loaded) return;
  loaded = true;
  try {
    if (!fs.existsSync(STORAGE_FILE)) return;
    const parsed = JSON.parse(fs.readFileSync(STORAGE_FILE, 'utf-8'));
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      for (const [key, value] of Object.entries(parsed)) {
        if (typeof value === 'string') store[key] = value;
      }
    }
  } catch {
    // A corrupt file is treated as empty rather than crashing the service.
    store = {};
  }
}

function save(): void {
  try {
    fs.mkdirSync(DATA_DIR, { recursive: true });
    const tmp = `${STORAGE_FILE}.tmp`;
    fs.writeFileSync(tmp, JSON.stringify(store, null, 2));
    fs.renameSync(tmp, STORAGE_FILE);
  } catch (e: any) {
    console.error('Cannot save yuri-sync local storage:', e?.message ?? e);
  }
}

export const persistentLocalStorage = {
  getItem(key: string): string | null {
    load();
    const name = String(key);
    return Object.prototype.hasOwnProperty.call(store, name) ? store[name] : null;
  },

  setItem(key: string, value: string): void {
    load();
    store[String(key)] = String(value);
    save();
  },

  removeItem(key: string): void {
    load();
    const name = String(key);
    if (!Object.prototype.hasOwnProperty.call(store, name)) return;
    delete store[name];
    save();
  },

  clear(): void {
    load();
    store = {};
    save();
  },

  key(index: number): string | null {
    load();
    return Object.keys(store)[index] ?? null;
  },

  get length(): number {
    load();
    return Object.keys(store).length;
  },

  /// All stored keys, for the route cache to clear one media type.
  keys(): string[] {
    load();
    return Object.keys(store);
  },
};
