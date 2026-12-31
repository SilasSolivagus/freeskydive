#!/usr/bin/env node
import { spawnSync } from 'node:child_process'
import { accessSync, constants, existsSync, readFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { setTimeout as delay } from 'node:timers/promises'
import { fileURLToPath } from 'node:url'
import { FreeSkydiveOrchestrator, nativePath } from '../src/orchestrator.js'
import { BarehandsBridge } from '../src/barehands-bridge.js'
import { serveMcp } from '../src/mcp-server.js'

function loadLocalConfig() {
  const path = join(homedir(), '.config', 'freeskydive', 'config.json')
  if (!existsSync(path)) return
  try {
    const cfg = JSON.parse(readFileSync(path, 'utf8'))
    const map = {
      apiBase: 'FREESKYDIVE_API_BASE',
      apiKey: 'FREESKYDIVE_API_KEY',
      model: 'FREESKYDIVE_MODEL',
      coordMode: 'FREESKYDIVE_COORD_MODE',
      privacyApps: 'FREESKYDIVE_PRIVACY_APPS'
    }
    for (const [k, envKey] of Object.entries(map)) {
      if (!process.env[envKey] && cfg[k]) {
        process.env[envKey] = Array.isArray(cfg[k]) ? cfg[k].join(',') : String(cfg[k])
      }
    }
  } catch {}
}

loadLocalConfig()
const [command, ...args] = process.argv.slice(2)
const print = data => console.log(JSON.stringify(data))

async function doctor() {
  const check = (name, ok) => console.log(ok ? 'OK' : 'MISSING', name)
  check('Node ' + process.version, parseInt(process.versions.node) >= 22)
  for (const bin of ['uv','swiftc']) check(bin, spawnSync(bin, ['--version'], { timeout: 8000 }).status === 0)
  let executable = false
  try { accessSync(nativePath, constants.X_OK); executable = true } catch {}
  check(nativePath, executable)
  const cache = process.env.MODELSCOPE_CACHE || homedir() + '/.cache/modelscope/hub'
  const sttDir = process.env.FREESKYDIVE_STT_DIR || homedir() + '/.dsh/speech-to-text/sensevoice/models'
  check('SenseVoiceSmall', [
    sttDir + '/sensevoice-onnx/model.int8.onnx',
    sttDir + '/model.int8.onnx',
    cache + '/models/iic/SenseVoiceSmall',
    cache + '/iic/SenseVoiceSmall',
    (process.env.HF_HOME || homedir() + '/.cache/huggingface') + '/hub/models--FunAudioLLM--SenseVoiceSmall'
  ].some(existsSync))
  check('Ollama', await fetch('http://localhost:11434/api/tags', { signal: AbortSignal.timeout(2000) })
    .then(res => res.ok, () => false))
}

async function benchmark(session) {
  const samples = []
  await session.start()
  for (let itemId = 0; itemId < 100; itemId++) {
    const start = performance.now()
    const done = once(session, 'speech.end')
    await session.handleEvent({ event: 'vad.warmup_140ms', itemId })
    await session.handleEvent({ event: 'transcript.final', text: '打开浏览器', itemId })
    await done
    samples.push(performance.now() - start)
  }
  samples.sort((a,b) => a-b)
  print({ mock: true, rounds: samples.length, p50Ms: samples[49], p95Ms: samples[94] })
}

async function main() {
  if (command === 'doctor') return doctor()
  if (command === 'app') {
    const appPath = fileURLToPath(new URL('../../dist/FreeSkydive.app', import.meta.url))
    if (!existsSync(appPath)) throw new Error('FreeSkydive.app not built yet. Run ./scripts/package-app.sh first.')
    const res = spawnSync('open', [appPath], { stdio: 'inherit' })
    if (res.status !== 0) process.exitCode = res.status ?? 1
    return
  }
  const session = new FreeSkydiveOrchestrator({ mock: command === 'benchmark' || args.includes('--mock') })
  session.on('fault', err => console.error(err.message))
  try {
    switch (command) {
      case 'benchmark': return await benchmark(session)
      case 'mcp': return await serveMcp(session)
      case 'up': {
        const index = args.indexOf('--barehands-dir')
        if (index >= 0) {
          if (!args[index + 1]) throw new Error('Missing --barehands-dir path')
          new BarehandsBridge(args[index + 1]).attach(session)
        }
        const emitLine = args.includes('--headless') ? print : msg => console.error(msg)
        session.on('event', emitLine)
        await session.start()
        const done = Promise.withResolvers()
        if (args.includes('--control')) {
          const rl = createInterface({ input: process.stdin })
          rl.on('line', async line => {
            const trimmed = line.trim()
            if (!trimmed) return
            let msg
            try { msg = JSON.parse(trimmed) } catch { return }
            try {
              switch (msg.cmd) {
                case 'set_mic_muted': await session.setMicMuted(msg.muted); break
                case 'set_mode': session.setMode(msg.mode); break
                case 'inject_text': session.injectText(msg.text).catch(err => session.emit('fault', err)); break
                case 'confirm_action': session.resolveConfirmation(msg.approved, 'ui'); break
                case 'stop': await session.stop(); break
                case 'clear_annotations': await session.overlay('clear', msg.annotationId ? { annotationId: msg.annotationId } : {}); break
                case 'status': emitLine({ event: 'session.state', ...session.status(), ts: Date.now() / 1000 }); break
              }
            } catch (err) {
              emitLine({ event: 'control.error', error: err.message, ts: Date.now() / 1000 })
            }
          })
          rl.on('close', () => done.resolve())
        }
        const keepAlive = setInterval(() => {}, 60000)
        await Promise.race([once(process, 'SIGINT'), once(process, 'SIGTERM'), done.promise])
        clearInterval(keepAlive)
        await session.stop()
        return
      }
      case 'point':
      case 'box': {
        const keys = command === 'box' ? ['x','y','width','height'] : ['x','y']
        const coords = Object.fromEntries(keys.map((key,i) => [key, Number(args[i])]))
        if (!Object.values(coords).every(Number.isFinite)) throw new Error('Invalid coordinates')
        print(await session.overlay(command, { ...coords, label: args.slice(keys.length).join(' '), durationMs: 4000 }))
        await delay(4000)
        return
      }
      case 'clear': return print(await session.overlay('clear'))
      case 'do': {
        const goal = args.filter(arg => !['--show','--mock'].includes(arg)).join(' ').trim()
        if (!goal) throw new Error('Missing prompt')
        const show = args.includes('--show')
        print(await session.run(goal, { mode: show ? 'show' : 'do' }))
        const waits = []
        if (show) waits.push(delay(4000))
        if (session.responseId) waits.push(once(session, 'speech.end', { signal: AbortSignal.timeout(60000) }))
        await Promise.all(waits)
        return
      }
      default: throw new Error('Usage: freeskydive doctor|up|app|point|box|clear|do|mcp|benchmark')
    }
  } finally {
    session.close()
  }
}

main().catch(error => { console.error(error.message); process.exitCode = 1 })
