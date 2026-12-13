// SPDX-License-Identifier: GPL-3.0
// A folder of its own for the tracker's files, made before anything imports the
// shim. The shim reads YURISYNC_DATA_DIR once, when it loads, and would
// otherwise keep its settings and its storage in the real ~/.yuri-sync, so a
// test that writes an entry would change the running app's data.

import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'yurisync-test-'));
process.env.YURISYNC_DATA_DIR = path.join(root, 'data');
process.on('exit', () => fs.rmSync(root, { recursive: true, force: true }));
