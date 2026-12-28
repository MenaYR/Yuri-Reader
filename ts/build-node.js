// build-node.js - bundle the tracker server for the Android in-app Node runtime.
//
// The Android runtime has no node_modules on the device, so the server and its
// dependencies are packed into one CommonJS file. The path matches what
// dart/lib/services/yuri_sync/yuri_sync_spawner.dart expects under the app's
// support directory. The locale file is read relative to the bundle, so it is
// copied next to it.
const fs = require('fs');
const path = require('path');
const esbuild = require('esbuild');

const outRoot = path.join(__dirname, 'dist', 'nodejs-project');
const outFile = path.join(outRoot, 'dist', 'src', 'server.js');
const messagesSrc = path.join(
  __dirname,
  'vendor',
  'malsync',
  'assets',
  '_locales',
  'en',
  'messages.json',
);
const messagesDst = path.join(
  outRoot,
  'vendor',
  'malsync',
  'assets',
  '_locales',
  'en',
  'messages.json',
);

esbuild
  .build({
    entryPoints: [path.join(__dirname, 'src', 'server.ts')],
    bundle: true,
    platform: 'node',
    format: 'cjs',
    target: 'node20',
    outfile: outFile,
    minify: false,
    sourcemap: false,
    logLevel: 'info',
  })
  .then(() => {
    fs.mkdirSync(path.dirname(messagesDst), { recursive: true });
    fs.copyFileSync(messagesSrc, messagesDst);
    console.log('node bundle: OK');
  })
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });
