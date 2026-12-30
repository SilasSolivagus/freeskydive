import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { createInterface } from 'node:readline';
import { setTimeout as sleep } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const child = spawn(fileURLToPath(new URL('./bin/freeskydive-native', import.meta.url)), {
  stdio: ['pipe', 'pipe', 'inherit'],
});
const exited = once(child, 'close');
const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
const timeout = setTimeout(() => {
  console.error('Native test timed out');
  process.exitCode = 1;
  child.kill('SIGKILL');
}, 15000);

async function read() {
  const line = await lines.next();
  assert(!line.done, 'Unexpected EOF');
  const message = JSON.parse(line.value);
  assert(Number.isFinite(message.ts));
  return message;
}

let id = 0;
async function send(cmd, fields = {}, expected = true) {
  child.stdin.write(JSON.stringify({ id: ++id, cmd, ...fields }) + '\n');
  const reply = await read();
  assert.equal(reply.id, id);
  assert.equal(reply.ok, expected, cmd + ' ' + (reply.error ?? ''));
  return reply;
}

try {
  const ready = await read();
  assert.equal(ready.event, 'ready');
  assert.equal(ready.platform, 'darwin');
  assert.equal(ready.overlaySupported, true);
  assert(Array.isArray(ready.monitors));
  for (const monitor of ready.monitors) {
    for (const field of ['id', 'x', 'y', 'width', 'height']) assert(Number.isFinite(monitor[field]));
    assert.equal(typeof monitor.isMain, 'boolean');
  }
  const { accessibility, screenRecording } = ready.permissions;
  assert.equal(typeof accessibility, 'boolean');
  assert.equal(typeof screenRecording, 'boolean');
  console.log('ready', ready.permissions, 'monitors', ready.monitors.length);
  await send('ping');
  async function status(active, expectedCount) {
    const reply = await send('overlay_status');
    assert.equal(reply.overlaySupported, true);
    assert.equal(reply.active, active);
    assert(Array.isArray(reply.annotations));
    if (expectedCount !== undefined) assert.equal(reply.annotations.length, expectedCount);
  }
  await status(false, 0);
  const p1 = await send('overlay_point', { x: 500, y: 300, radius: 28, label: '点这里', durationMs: 4000 });
  assert.match(p1.annotationId, /^m\d+$/);
  const p2 = await send('overlay_box', { x: -1840, y: 42, width: 160, height: 44, label: '搜索框', durationMs: 4000 });
  assert.match(p2.annotationId, /^m\d+$/);
  assert.notEqual(p1.annotationId, p2.annotationId);
  await status(true, 2);
  await send('overlay_clear', { annotationId: p1.annotationId });
  await status(true, 1);
  await send('overlay_clear');
  await status(false, 0);
  await send('overlay_point', { x: 100, y: 100, durationMs: 80 });
  await sleep(250);
  await status(false, 0);
  const capture = { maxWidth: 1280, quality: 75, includeElements: true, align14: true };
  if (screenRecording) {
    const first = await send('hash');
    assert.match(first.hash, /^[0-9a-f]{16}$/);
    assert.equal(first.hammingDiff, 0);
    assert(first.ms >= 0);
    const second = await send('hash');
    const xor = BigInt('0x' + first.hash) ^ BigInt('0x' + second.hash);
    assert.equal(second.hammingDiff, xor.toString(2).replaceAll('0', '').length);
    const frame = await send('capture', { ...capture, crosshair: { x: 400, y: 300 } });
    assert(frame.width > 0 && frame.width <= capture.maxWidth && frame.height > 0);
    assert.equal(frame.width % 14, 0, 'width should be 14px aligned');
    assert.equal(frame.height % 14, 0, 'height should be 14px aligned');
    assert.equal(frame.privacyBlocked, false);
    assert(frame.frontApp && typeof frame.frontApp.name === 'string');
    assert(Array.isArray(frame.elements));
    assert.deepEqual(frame.monitors, ready.monitors);
    const jpeg = Buffer.from(frame.jpegBase64, 'base64');
    assert.equal(jpeg.readUInt16BE(0), 0xffd8);
    assert.equal(jpeg.readUInt16BE(jpeg.length - 2), 0xffd9);
    assert(frame.ms >= 0);
    // Privacy blacklist check using current frontmost app name
    if (frame.frontApp.name) {
      const blocked = await send('capture', { ...capture, privacyApps: [frame.frontApp.name] });
      assert.equal(blocked.privacyBlocked, true);
      assert.equal(blocked.reason, 'privacy_app');
      assert.equal(blocked.jpegBase64, undefined);
      await send('capture', { ...capture, privacyApps: [] });
    }
    // Timeline buffer smoke check
    await send('timeline_start', { intervalMs: 250, maxFrames: 3 });
    await sleep(350);
    const snap = await send('timeline_snapshot', { limit: 3 });
    assert(Array.isArray(snap.frames));
    await send('timeline_stop');
    await send('timeline_clear');
    // Visual caret detector smoke check
    const caret = await send('verify_caret', { x: 400, y: 300, sampleDelayMs: 80 });
    assert.equal(typeof caret.caretDetected, 'boolean');
    assert(['blinked', 'none'].includes(caret.kind));
    console.log('hash ms', second.ms, 'capture ms', frame.ms, 'size', `${frame.width}x${frame.height}`, 'elements', frame.elements.length, 'timeline', snap.frames.length);
  } else {
    for (const cmd of ['hash', 'capture']) {
      assert.match((await send(cmd, capture, false)).error, /Screen Recording permission required/i);
    }
    console.log('Verified hash and capture permission errors. Live frames unavailable.');
  }
  child.stdin.end();
  assert.deepEqual(await exited, [0, null]);
  console.log('Native smoke test passed');
} finally {
  if (child.exitCode === null && child.signalCode === null) child.kill('SIGKILL');
  clearTimeout(timeout);
}
