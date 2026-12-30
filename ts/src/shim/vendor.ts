// SPDX-License-Identifier: GPL-3.0
// Loads vendored MALSync classes that import browser-only modules.

import * as path from 'path';

let installed = false;

/// Stubs for browser packages the vendored class modules import but never use
/// on the sign-in path.
const browserStubs: Record<string, any> = {
  'vue-dompurify-html': { __esModule: true, default: { install: () => {} } },
  dompurify: { __esModule: true, default: () => ({ sanitize: (value: unknown) => value }) },
  'hex-to-hsl': { __esModule: true, default: {}, hexToHsl: () => [0, 0, 0] },
  'webext-patterns': {
    __esModule: true,
    default: {},
    isValidPattern: () => true,
    patternToRegex: () => /.*/,
  },
  'fuse.js': {
    __esModule: true,
    default: class Fuse {
      constructor() {}
      search() {
        return [];
      }
    },
  },
};

/// Installs require hooks for the browser-only imports once per process.
/// Only missing `.vue`/`.less` files and the packages above are intercepted;
/// every other module resolves normally.
function installVendorRequireShims(): void {
  if (installed) return;
  installed = true;
  // eslint-disable-next-line @typescript-eslint/no-var-requires
  const ModuleAny: any = require('module');
  const originalLoad = ModuleAny._load;
  ModuleAny._load = function patchedLoad(
    request: string,
    parent: unknown,
    isMain: boolean,
  ) {
    if (Object.prototype.hasOwnProperty.call(browserStubs, request)) {
      return browserStubs[request];
    }
    // Generated at upstream build time and not part of the submodule; the
    // sign-in path never reads it.
    if (/(^|\/)quicklinks\.json$/i.test(request)) return [];
    if (/\.(vue|less|css)$/i.test(request) || request.startsWith('!')) {
      return { __esModule: true, default: {}, toString: () => '' };
    }
    return originalLoad.call(this, request, parent, isMain);
  };
}

/// Loads one vendored MALSync module by its path under `src/`, after the
/// browser-only require hooks are in place.
export function loadVendorModule(subpath: string): any {
  installVendorRequireShims();
  const resolved = path.resolve(__dirname, '../../vendor/malsync/src', subpath);
  // eslint-disable-next-line @typescript-eslint/no-var-requires
  return require(resolved);
}
