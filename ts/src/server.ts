// SPDX-License-Identifier: GPL-3.0
// Yuri-Sync — MALSync-based tracking service for Yuri-Reader

// MUST load shims before any MALSync vendor imports
import './shim/index';

import * as net from 'net';
import { handleMessage } from './protocol';

const HOST = '127.0.0.1';

const server = net.createServer((socket) => {
  let buffer = '';

  socket.on('data', (data) => {
    buffer += data.toString();
    const lines = buffer.split('\n');
    buffer = lines.pop() || '';

    for (const line of lines) {
      if (!line.trim()) continue;
      try {
        const message = JSON.parse(line);
        handleMessage(message).then((response) => {
          socket.write(JSON.stringify(response) + '\n');
        }).catch((err) => {
          socket.write(
            JSON.stringify({
              jsonrpc: '2.0',
              error: { code: -32603, message: err.message || String(err) },
              id: null,
            }) + '\n',
          );
        });
      } catch (e) {
        socket.write(
          JSON.stringify({
            jsonrpc: '2.0',
            error: { code: -32700, message: 'Parse error' },
            id: null,
          }) + '\n',
        );
      }
    }
  });

  socket.on('error', (err) => {
    console.error('Socket error:', err.message);
  });

  socket.on('close', () => {});
});

server.listen({ host: HOST, port: 0 }, () => {
  const address = server.address() as net.AddressInfo;
  console.log(`READY:${address.port}`);
});

// Closing the listening socket waits for open connections, so a client that
// never hangs up must not keep the child alive: exit regardless, shortly.
function shutdown(): void {
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(0), 2000).unref();
}

process.on('SIGTERM', shutdown);

process.on('SIGINT', shutdown);

// Only the desktop sidecar is given a stdin pipe held open by its parent. The
// Android in-app runtime runs inside the app process and has no such pipe, so
// its stdin reaches EOF at once; treating that as "parent gone" would shut the
// service down right after it binds. Skip the watchdog unless we are in-process.
if (process.env.YURISYNC_IN_PROCESS !== '1') {
  // The app holds the other end of this pipe for as long as it lives, so EOF is
  // the only sign the service gets that the app is gone. Left behind, it would
  // keep its loopback port and the next launch would run a second one.
  process.stdin.on('end', shutdown);
  process.stdin.on('close', shutdown);
  // A broken pipe reports an error on some platforms instead of an end.
  process.stdin.on('error', shutdown);
  // A paused stream never reports its end; this is what turns EOF into an event.
  process.stdin.resume();
}

