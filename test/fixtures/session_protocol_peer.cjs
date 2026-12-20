'use strict';
// Synthetic loopback integration fixture. stdout is a private JSON-line control
// channel, never a log sink. No chat content, password or token is returned.
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const readline = require('node:readline');
const { createRequire } = require('node:module');
const serverRoot = process.argv[2];
const directory = process.argv[3];
const serverRequire = createRequire(path.join(serverRoot, 'package.json'));
const { createApplication } = serverRequire('./src/server');
const { io } = serverRequire('socket.io-client');
let app;
const peers = new Map();
let stopping = false;
const write = value => process.stdout.write(JSON.stringify(value) + '\n');
const send = (socket, event, payload = {}) => socket.timeout(3000).emitWithAck(event, payload);
async function stop(code) {
  if (stopping) return;
  stopping = true;
  for (const peer of peers.values()) peer.socket.disconnect();
  try { if (app) await app.close(); }
  finally {
    process.exit(code);
  }
}
setTimeout(() => stop(2), 90000).unref();
process.on('SIGTERM', () => stop(0));
process.on('SIGINT', () => stop(0));
async function main() {
  if (fs.realpathSync(path.dirname(directory)) !== fs.realpathSync(os.tmpdir()) ||
      !path.basename(directory).startsWith('xc-app-protocol-') ||
      !fs.lstatSync(directory).isDirectory() || fs.lstatSync(directory).isSymbolicLink() ||
      fs.readdirSync(directory).length !== 0) throw Error('INVALID_SYNTHETIC_DIRECTORY');
  const sourceV2Options = process.argv[4] === 'sources' ? {
    smokeMediaRooms: ['SMK218'],
    openlist: { baseUrl: 'https://openlist.invalid/', rootPrefix: '/rooms',
      mounts: { SMK218: ['quark1'] }, rules: [{ base: 'https://openlist.invalid/api/fs/' }],
      playbackRules: ['https://cdn.invalid/media/'] },
    transport: { lookup: async () => [{ address: '93.184.216.34' }],
      send: async () => { throw Error('NO_UPSTREAM_NETWORK'); } },
    adapters: { live: { kind: 'iptv', authorized: true,
      playbackRules: ['https://cdn.invalid/media/'],
      list: async () => ({ authorized: true, items: [{ contentId: 'channel1', title: 'Synthetic Live' }] }),
      resolve: async () => ({ authorized: true, url: 'https://cdn.invalid/media/live.m3u8?sign=synthetic',
        expiresAt: Date.now() + 60000 }) } },
  } : undefined;
  app = createApplication({ dataDir: directory, syncInterval: 30, sourceV2Options });
  for (const name of ['alice', 'bob', 'carol']) app.store.createAccount(name, 'synthetic-password');
  for (const [id, owner] of [['SMK218', 'alice'], ['RTWO', 'carol']]) {
    app.store.state.rooms[id] = { id, name: id, owner, type: 'ordinary', maxUsers: 9,
      accessGeneration: `synthetic-${id}`, password: null, queue: [], chat: [],
      playback: { fileId: '', currentTime: 0, isPlaying: false, playbackRate: 1, revision: 0 } };
    fs.mkdirSync(path.join(directory, 'media', id), { recursive: true });
    fs.writeFileSync(path.join(directory, 'media', id, 'synthetic.mp4'), Buffer.alloc(32));
  }
  await app.store.save();
  const url = await app.listen();
  for (const [name, roomId] of [['bob', 'SMK218'], ['carol', 'RTWO']]) {
    const socket = io(url, { transports: ['polling'], forceNew: true, reconnection: false });
    const peer = { socket, roomId, generation: null, events: [] };
    peers.set(name, peer);
    socket.onAny((event, raw) => {
      peer.events.push({ event, roomId: raw?.roomId, generation: raw?.generation,
        id: raw?.payload?.id });
    });
    await new Promise((resolve, reject) => {
      socket.once('connect', resolve); socket.once('connect_error', reject);
    });
    const auth = await send(socket, 'user-login', { username: name, password: 'synthetic-password',
      roomId, clientCapabilities: { roomEventEnvelope: 1 } });
    if (!auth.success) throw Error('PEER_AUTH_FAILED');
    peer.generation = auth.generation;
  }
  await send(peers.get('bob').socket, 'chat-message', {
    roomId: 'SMK218', generation: peers.get('bob').generation, text: 'synthetic-before-join' });
  write({ ready: true, url });
  const input = readline.createInterface({ input: process.stdin });
  let serial = Promise.resolve();
  input.on('line', line => {
    serial = serial.then(async () => {
      const request = JSON.parse(line);
      if (request.command === 'stop') return stop(0);
      if (request.command === 'stall-profile' || request.command === 'delay-profile') {
        const target = app.io.sockets.sockets.get(request.socketId);
        if (target?.data.session?.username !== 'alice') {
          return write({ id: request.id, result: { success: false } });
        }
        target.use((packet, next) => {
          if (packet[0] !== 'account-action' || packet[1]?.action !== 'get-profile') return next();
          if (request.command === 'delay-profile') setTimeout(next, 3300);
        });
        return write({ id: request.id, result: { success: true } });
      }
      if (request.command === 'reject-next-websocket') {
        let pending = true;
        app.io.engine.use((req, res, next) => {
          if (pending && req.headers.upgrade === 'websocket') {
            pending = false;
            return next(new Error('SYNTHETIC_OFFLINE'));
          }
          next();
        });
        return write({ id: request.id, result: { success: true } });
      }
      if (request.command === 'fail-next-resume') {
        app.io.once('connection', socket => {
          let pending = true;
          socket.use((packet, next) => {
            if (pending && packet[0] === 'session-resume') {
              pending = false;
              return packet.at(-1)({ success: false, code: 'REQUEST_FAILED' });
            }
            next();
          });
        });
        return write({ id: request.id, result: { success: true } });
      }
      if (request.command === 'drop-transport' || request.command === 'end-session') {
        // Drop only the synthetic app's transport. Keep both JS peers online.
        const target = app.io.sockets.sockets.get(request.socketId);
        if (target?.data.session?.username !== 'alice') {
          return write({ id: request.id, result: { success: false } });
        }
        if (request.command === 'end-session') target.disconnect(true);
        else target.conn.close();
        return write({ id: request.id, result: { success: true } });
      }
      if (request.command === 'restart') {
        const port = app.server.address().port;
        await app.close();
        app = createApplication({ dataDir: directory, syncInterval: 30, sourceV2Options });
        await app.listen(port);
        return write({ id: request.id, result: { success: true } });
      }
      if (request.command === 'protect') {
        const { passwordHash } = serverRequire('./src/store');
        app.store.state.rooms.SMK218.password = passwordHash('synthetic-room-password');
        await app.store.save();
        return write({ id: request.id, result: { success: true } });
      }
      if (request.command === 'events') {
        const events = peers.get(request.peer).events.splice(0);
        return write({ id: request.id, result: events });
      }
      const peer = peers.get(request.peer);
      const result = await send(peer.socket, request.event, {
        roomId: peer.roomId, generation: peer.generation, ...request.payload });
      // Public acknowledgements retain protocol fields required by assertions.
      const { token, message, ...safe } = result;
      write({ id: request.id, result: safe });
    }).catch(() => { write({ failed: true, code: 'FIXTURE_COMMAND_FAILED' }); stop(1); });
  });
  input.on('close', () => stop(0));
}
main().catch(() => { write({ failed: true, code: 'FIXTURE_START_FAILED' }); stop(1); });
