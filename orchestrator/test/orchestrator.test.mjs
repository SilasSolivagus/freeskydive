import test from 'node:test'
import assert from 'node:assert/strict'
import { once } from 'node:events'
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { mkdtempSync, readFileSync, readdirSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { stripEchoPrefix, classifyBargeIn } from '../src/router.js'
import { FreeSkydiveOrchestrator, mockPeer, Peer } from '../src/orchestrator.js'
import { resolveCoordMode, toScreenPoint } from '../src/coords.js'
import { evaluateActionRisk, classifyConfirmation } from '../src/safety.js'
import { BarehandsBridge } from '../src/barehands-bridge.js'
import { createMcpServer } from '../src/mcp-server.js'
import { PassThrough } from 'node:stream'
import { EventEmitter } from 'node:events'

function setup(planner) {
  const calls = []
  const audio = mockPeer(), native = mockPeer()
  for (const peer of [native, audio]) {
    const send = peer.request
    peer.request = (cmd, args) => {
      calls.push([cmd, args])
      return send(cmd, args)
    }
  }
  const session = new FreeSkydiveOrchestrator({ mock: true, planner, native, audio })
  const transcript = (text, itemId = 'u1') => session.handleEvent({ event: 'transcript.final', text, itemId })
  return { session, calls, transcript, commands: () => calls.map(([cmd]) => cmd) }
}

test('echo normalization preserves the original remainder and word boundaries', () => {
  assert.equal(stripEchoPrefix(' 正在，打开 浏览器。先等等！', '正在打开浏览器！'), '先等等！')
  assert.equal(stripEchoPrefix('HELLO, world! Actually, no.', 'Hello world.'), 'Actually, no.')
  assert.equal(stripEchoPrefix('hello there', 'Hello, there!'), '')
  assert.equal(stripEchoPrefix('stopwatch', 'stop'), 'stopwatch')
  assert.equal(stripEchoPrefix('部分匹配', '部分不同'), '部分匹配')
})

test('fast routes and optional semantic classification', async () => {
  for (const [route, samples] of Object.entries({
    ignore: ['嗯','呃','啊','uh','Um...','x','！'],
    stop: ['停','停下','先停一下','别动','取消','STOP!','cancel','wait','halt'],
    steer: ['不是','换成蓝色','改为明天','顺便查一下','先','等等','instead','actually','the blue one'],
    retarget: ['打开地图','open mail','帮我查一下北京明天的天气']
  })) {
    for (const text of samples) assert.deepEqual(classifyBargeIn(text, {}), { route, cleanedText: text })
  }
  assert.equal(classifyBargeIn('打开地图', null).route, 'new')
  assert.equal((await classifyBargeIn('blue one', {}, async () => 'retarget')).route, 'retarget')
  assert.equal((await classifyBargeIn('blue one', {}, async () => { throw Error() })).route, 'steer')
})

test('NDJSON peer handles fragmented events, out-of-order responses and errors', async () => {
  const child = Object.assign(new EventEmitter(), { stdin: new PassThrough(), stdout: new PassThrough(), kill() {} })
  const peer = new Peer(() => child)
  const event = once(peer, 'event')
  const a = peer.request('capture'), b = peer.request('ping')
  assert.equal(child.stdin.read().toString().trim().split('\n').length, 2)
  child.stdout.write('{"event":"take')
  child.stdout.write('over"}\n{"id":2,"ok":true}\n{"id":1,"ok":false,"error":"denied"}\n')
  await assert.rejects(a, /denied/)
  assert.equal((await b).id, 2)
  assert.equal((await event)[0].event, 'takeover')
  peer.close()
})

test('140ms warmup shares an in-flight capture and consumes it only once', async () => {
  const frames = []
  const { session, transcript, commands } = setup(({ frame }) => { frames.push(frame); return { done: true } })
  const pending = Promise.withResolvers()
  const send = session.native.request
  session.native.request = (cmd, args) => {
    const result = send(cmd, args)
    return cmd === 'capture' && !frames.length ? pending.promise : result
  }
  const warm = session.handleEvent({ event: 'vad.warmup_140ms', itemId: 'u1' })
  assert.ok(session.hotFrame.timestamp <= Date.now())
  const run = transcript('打开文件')
  assert.deepEqual(commands(), ['capture'])
  pending.resolve({ jpegBase64: 'abc' })
  await Promise.all([warm, run])
  assert.equal(frames[0].jpegBase64, 'abc')
  await transcript('打开文件', 'u2')
  assert.equal(commands().filter(cmd => cmd === 'capture').length, 2)
})

test('steer defers done and drops the stale click', async () => {
  const first = Promise.withResolvers(), ready = Promise.withResolvers()
  const { session, transcript, commands } = setup(({ voice }) => {
    if (!voice.length) { ready.resolve(); return first.promise }
    assert.deepEqual(voice, ['换成蓝色'])
    return { done: true }
  })
  const deferred = once(session, 'defer_done_for_voice')
  const run = transcript('选择颜色')
  await ready.promise
  await transcript('换成蓝色')
  assert.deepEqual(session.liveVoiceQueue, ['换成蓝色'])
  first.resolve({ done: true, action: { action: 'click', x: 1, y: 2 } })
  await run
  assert.equal(session.liveVoiceQueue.length, 0)
  assert.ok(!commands().includes('act'))
  await deferred
})

test('stop and takeover immediately interrupt speech and prevent a stale action', async () => {
  for (const takeover of [false, true]) {
    const { session, commands, transcript } = setup(() => ({ action: { action: 'click', x: 0, y: 1 }, done: true }))
    const guard = Promise.withResolvers(), armed = Promise.withResolvers()
    const send = session.native.request
    session.native.request = (cmd, args) => {
      if (cmd === 'arm_guard') { armed.resolve(); return guard.promise }
      return send(cmd, args)
    }
    const run = transcript('点击按钮')
    await armed.promise
    const stop = takeover ? session.handleEvent({ event: 'takeover', reason: 'esc' }) : transcript('停')
    assert.deepEqual(commands().slice(-2), ['stop_speaking', 'disarm_guard'])
    guard.resolve()
    await Promise.all([run, stop])
    assert.equal(commands().includes('act'), false)
    assert.equal(session.takeover, takeover)
  }
})

test('retarget carries completed steps and cancels the previous planner', async () => {
  const ready = Promise.withResolvers()
  const { transcript } = setup(({ steps, signal }) => {
    if (!steps.length) return { action: { action: 'move', x: 1, y: 2 } }
    if (ready.started) return { done: true }
    ready.started = true
    ready.resolve()
    return new Promise((_, reject) => signal.addEventListener('abort', () => reject(signal.reason)))
  })
  const old = transcript('打开浏览器')
  await ready.promise
  const result = await transcript('打开地图')
  assert.match(result.steps[0], /^\[DONE\].*move/)
  await old
})

test('show mode turns clicks into overlays and never arms the guard', async () => {
  const { session, commands } = setup(({ steps }) => steps.length
    ? { action: { action: 'box', x: 1, y: 2, width: 10, height: 20 }, done: true }
    : { action: { action: 'click', x: -10, y: 5 } })
  await session.run('show', { mode: 'show' })
  assert.deepEqual(commands(), ['capture','overlay_point','capture','overlay_box'])
})

test('MCP stdio handles initialize, initialized notification and nine tools without daemons', () => {
  const input = ['initialize','notifications/initialized','tools/list'].map((method, i) =>
    JSON.stringify({ jsonrpc: '2.0', method, id: i === 1 ? undefined : i })).join('\n') + '\n'
  const result = spawnSync(process.execPath, [fileURLToPath(new URL('../bin/freeskydive.js', import.meta.url)), 'mcp'],
    { input, encoding: 'utf8', timeout: 5000 })
  assert.equal(result.status, 0, result.stderr)
  const replies = result.stdout.trim().split('\n').map(line => JSON.parse(line))
  assert.deepEqual(replies.map(r => r.id), [0,2])
  assert.ok(replies[0].result.capabilities.tools)
  assert.deepEqual(replies[1].result.tools.map(t => t.name),
    ['screen_capture','show_me_point','show_me_box','show_me_clear','desktop_act','voice_speak','session_status','confirm_action','verify_caret'])
})

test('MCP tools/call validates arguments and dispatches overlays', async () => {
  const { session, commands } = setup()
  const rpc = createMcpServer(session)
  const call = args => rpc({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'show_me_point', arguments: args } })
  assert.equal((await call({ x: 1 })).error.code, -32602)
  assert.ok((await call({ x: -1, y: 2 })).result.content.length)
  assert.deepEqual(commands(), ['overlay_point'])
})

test('Barehands writes a rolling waveform and mapped state atomically', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'barehands-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const { session } = setup()
  const detach = new BarehandsBridge(dir).attach(session)
  const read = name => readFileSync(join(dir, 'state', name), 'utf8')
  assert.equal(read('state'), 'idle')
  session.transition('acting')
  assert.equal(read('state'), 'thinking')
  for (const rms of [0.2,0.7]) await session.handleEvent({ event: 'audio.level', rms })
  const wave = JSON.parse(read('wave.json'))
  assert.equal(wave.length, 64)
  assert.deepEqual(wave.slice(-2), [0.2,0.7])
  assert.deepEqual(readdirSync(join(dir, 'state')).sort(), ['state','wave.json'])
  detach()
})

test('steering during guard setup prevents a stale click and a false DONE step', async () => {
  const armed = Promise.withResolvers(), release = Promise.withResolvers()
  const { session, transcript, commands } = setup(({ voice }) => voice.length
    ? { done: true } : { done: true, action: { action: 'click', x: 1, y: 2 } })
  const send = session.native.request
  session.native.request = (cmd, args) => {
    if (cmd === 'arm_guard') { armed.resolve(); return release.promise }
    return send(cmd, args)
  }
  const run = transcript('点击按钮')
  await armed.promise
  await transcript('换成右边')
  release.resolve()
  assert.deepEqual((await run).steps, [])
  assert.ok(!commands().includes('act'))
})

test('HTTP planner sends the screen and configured model through the compatible API', async t => {
  const { httpPlanner } = await import('../src/orchestrator.js')
  const env = { FREESKYDIVE_API_BASE: 'http://localhost:11434/v1/', FREESKYDIVE_MODEL: 'mock-model', FREESKYDIVE_API_KEY: 'test-key' }
  for (const [name, value] of Object.entries(env)) {
    const old = process.env[name]
    t.after(() => { if (old === undefined) delete process.env[name]; else process.env[name] = old })
    process.env[name] = value
  }
  t.mock.method(globalThis, 'fetch', async (url, options) => {
    assert.equal(url, 'http://localhost:11434/v1/chat/completions')
    assert.equal(options.headers.Authorization, 'Bearer test-key')
    const body = JSON.parse(options.body)
    assert.equal(body.model, 'mock-model')
    assert.equal(body.messages[1].content[1].image_url.url, 'data:image/jpeg;base64,YQ==')
    return Response.json({ choices: [{ message: { content: '{"done":true}' } }] })
  })
  const plan = await httpPlanner({ goal: 'test', mode: 'show', frame: { jpegBase64: 'YQ==' },
    signal: new AbortController().signal })
  assert.equal(plan.done, true)
})

test('dual coordinate mode auto-detects model family and maps click + next crosshair', async () => {
  assert.equal(resolveCoordMode('deepseek-v4.1-flash', 'auto'), 'pixel')
  assert.equal(resolveCoordMode('glm-4v', 'auto'), 'pixel')
  assert.equal(resolveCoordMode('gpt-4.1', 'auto'), 'norm1000')
  assert.equal(resolveCoordMode('gemini-2.5-flash', 'auto'), 'norm1000')
  assert.equal(resolveCoordMode('doubao-vision', 'auto'), 'norm1000')
  assert.deepEqual(
    toScreenPoint(500, 250, { mode: 'norm1000', frame: { width: 1274, height: 826, monitors: [{ isMain: true, x: 0, y: 0, width: 1512, height: 982 }] } }),
    { x: 756, y: 246 }
  )

  const { session, calls } = setup(({ steps }) => steps.length === 0
    ? { action: { action: 'click', x: 500, y: 500 } }
    : { done: true })
  session.coordMode = 'norm1000'
  const orig = session.native.request
  session.native.request = (cmd, args) => {
    if (cmd === 'capture') {
      calls.push([cmd, args])
      return Promise.resolve({ ok: true, width: 1274, height: 826, elements: [], monitors: [{ isMain: true, x: 0, y: 0, width: 1600, height: 1000 }] })
    }
    return orig(cmd, args)
  }
  await session.run('点中间')
  const actCall = calls.find(([c]) => c === 'act')
  assert.deepEqual({ x: actCall[1].x, y: actCall[1].y }, { x: 800, y: 500 })
  const secondCapture = calls.filter(([c]) => c === 'capture')[1]
  assert.deepEqual(secondCapture[1].crosshair, { x: 800, y: 500 })
})

test('keyboard activity forwards typing gate and screen lock mutes mic', async () => {
  const { session, calls } = setup()
  await session.handleEvent({ event: 'keyboard.activity' })
  assert.deepEqual(calls.at(-1), ['suppress_typing', { durationMs: 1250 }])
  await session.handleEvent({ event: 'privacy.state', locked: true, reason: 'screen_lock' })
  assert.equal(session.privacyLocked, true)
  assert.equal(session.micMuted, true)
  assert.deepEqual(calls.at(-1), ['set_mic_muted', { muted: true }])
  await session.handleEvent({ event: 'privacy.state', locked: false, reason: 'screen_lock' })
  assert.equal(session.privacyLocked, false)
  assert.equal(session.micMuted, false)
  assert.deepEqual(calls.at(-1), ['set_mic_muted', { muted: false }])
})

test('high-risk safety brake pauses for voice confirm, cancel, timeout and hard-blocks secrets', async () => {
  assert.equal(evaluateActionRisk({ action: 'type', text: 'sk-1234567890abcdefghijklmno' }).risk, 'block')
  assert.equal(classifyConfirmation('确认'), 'confirm')
  assert.equal(classifyConfirmation('算了'), 'cancel')

  // Voice confirm approves
  const a = setup(({ steps }) => steps.length === 0
    ? { action: { action: 'type', text: 'rm -rf /tmp/test' }, done: true }
    : { done: true })
  const ask1 = once(a.session, 'action.confirm_required')
  const run1 = a.session.run('清理目录')
  await ask1
  await a.transcript('确认', 'u2')
  const res1 = await run1
  assert.equal(res1.cancelled, undefined)
  assert.ok(a.commands().includes('act'))

  // Voice cancel aborts without acting
  const b = setup(() => ({ action: { action: 'click', x: 10, y: 20, label: '立即支付' }, done: true }))
  const ask2 = once(b.session, 'action.confirm_required')
  const run2 = b.session.run('付款')
  await ask2
  await b.transcript('取消', 'u3')
  const res2 = await run2
  assert.equal(res2.cancelled, true)
  assert.ok(!b.commands().includes('act'))

  // Timeout aborts automatically
  const c = setup(() => ({ action: { action: 'click', x: 10, y: 20, label: '永久删除' }, done: true }))
  c.session.confirmTimeoutMs = 40
  const res3 = await c.session.run('删除')
  assert.equal(res3.cancelled, true)
  assert.ok(!c.commands().includes('act'))
})

test('privacy app blocks capture and aborts task', async () => {
  const { session } = setup()
  session.native.request = async cmd => cmd === 'capture'
    ? { ok: true, privacyBlocked: true, reason: 'privacy_app', frontApp: { name: '1Password', bundleId: 'com.1password.1password', pid: 99 } }
    : { ok: true }
  await assert.rejects(session.run('看屏幕'), /Privacy screen blocked/)
})

test('do mode mixes annotations with clicks and clears by annotationId', async () => {
  const seenAnnotations = []
  const { session, calls } = setup(({ steps, annotations }) => {
    seenAnnotations.push(annotations)
    if (steps.length === 0) return { action: { action: 'annotate_point', x: 100, y: 200, label: '入口' } }
    if (steps.length === 1) return { action: { action: 'click', x: 100, y: 200 } }
    if (steps.length === 2) return { action: { action: 'clear_annotations', annotationId: annotations[0].id }, done: true }
    return { done: true }
  })
  await session.run('先圈再点')
  assert.equal(seenAnnotations[1].length, 1)
  assert.equal(seenAnnotations[1][0].id, 'm1')
  assert.equal(session.activeAnnotations.length, 0)
  const clearCall = calls.find(([c]) => c === 'overlay_clear')
  assert.deepEqual(clearCall[1], { annotationId: 'm1' })
})

test('zero-AX WeChat typing requires visual caret and blocks unverified Enter send', async () => {
  const wechatFrame = {
    ok: true, width: 1274, height: 826, elements: [], privacyBlocked: false,
    frontApp: { bundleId: 'com.tencent.xinWeChat', name: 'WeChat', pid: 777 }
  }
  let caretDetected = false
  const { session } = setup()
  session.native.request = async (cmd, args) => {
    if (cmd === 'capture') return wechatFrame
    if (cmd === 'verify_caret') return { ok: true, caretDetected, kind: caretDetected ? 'blinked' : 'none', frontApp: wechatFrame.frontApp }
    return { ok: true, ...args }
  }
  session.lastClick = { x: 400, y: 700 }
  // Without blinking caret -> blocked
  const blocked = await session.act({ action: 'type', text: '你好' }, null, wechatFrame)
  assert.equal(blocked.blocked, true)
  assert.equal(blocked.reason, 'no_caret_detected')

  // With blinking caret -> typing allowed, immediate Enter blocked until fresh capture
  caretDetected = true
  const typed = await session.act({ action: 'type', text: '你好' }, null, wechatFrame)
  assert.equal(typed.ok, true)
  const unverifiedSend = await session.act({ action: 'key', key: 'return' }, null, wechatFrame)
  assert.equal(unverifiedSend.blocked, true)
  assert.equal(unverifiedSend.reason, 'draft_not_verified')

  // After fresh capture verifies draft -> Enter allowed
  await session.capture()
  const sent = await session.act({ action: 'key', key: 'return' }, null, wechatFrame)
  assert.equal(sent.ok, true)
})

test('temporal speech reference attaches timeline_snapshot frames on first step', async () => {
  let receivedTimeline = null
  const { session } = setup(({ timelineFrames }) => {
    receivedTimeline = timelineFrames
    return { done: true }
  })
  const orig = session.native.request
  session.native.request = (cmd, args) => cmd === 'timeline_snapshot'
    ? Promise.resolve({ ok: true, frames: [{ ts: 1, width: 960, height: 616, jpegBase64: 'AA==' }] })
    : orig(cmd, args)
  await session.run('点刚才那个弹窗')
  assert.equal(receivedTimeline.length, 1)
  assert.equal(receivedTimeline[0].jpegBase64, 'AA==')
})

test('repeat-action loop brake stops after 3 identical actions', async () => {
  const { session } = setup(() => ({ action: { action: 'click', x: 300, y: 400 } }))
  const looped = once(session, 'loop.detected')
  const res = await session.run('点不开的按钮')
  assert.equal(res.loopStopped, true)
  assert.equal(res.steps.length, 3)
  await looped
})

test('injectText and control-channel commands drive mode, mute and barge-in', async () => {
  const { session, calls } = setup(() => ({ say: '收到', done: true }))
  await session.setMicMuted(true)
  assert.equal(session.micMuted, true)
  assert.deepEqual(calls.at(-1), ['set_mic_muted', { muted: true }])
  session.setMode('show')
  assert.equal(session.defaultMode, 'show')
  const res = await session.injectText('指一下搜索框')
  assert.equal(res.text, '收到')
})

test('CLI up --headless --control --mock handles stdin NDJSON commands cleanly', () => {
  const input = [
    JSON.stringify({ cmd: 'set_mic_muted', muted: true }),
    JSON.stringify({ cmd: 'set_mode', mode: 'show' }),
    JSON.stringify({ cmd: 'status' })
  ].join('\n') + '\n'
  const result = spawnSync(process.execPath, [
    fileURLToPath(new URL('../bin/freeskydive.js', import.meta.url)),
    'up', '--headless', '--control', '--mock'
  ], { input, encoding: 'utf8', timeout: 5000 })
  assert.equal(result.status, 0, result.stderr)
  const events = result.stdout.trim().split('\n').map(l => JSON.parse(l))
  assert.ok(events.some(e => e.event === 'session.state' && e.micMuted === true && e.mode === 'show'))
})
