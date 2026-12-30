#!/usr/bin/env node
import { spawnSync } from 'node:child_process'
import { accessSync, constants, existsSync } from 'node:fs'
import { homedir } from 'node:os'
import { once } from 'node:events'
import { setTimeout as delay } from 'node:timers/promises'
import { FreeSkydiveOrchestrator, nativePath } from '../src/orchestrator.js'
import { BarehandsBridge } from '../src/barehands-bridge.js'
import { serveMcp } from '../src/mcp-server.js'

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
        session.on('event', args.includes('--headless') ? print : msg => console.error(msg))
        await session.start()
        const keepAlive = setInterval(() => {}, 60000)
        await Promise.race([once(process, 'SIGINT'), once(process, 'SIGTERM')])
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
      default: throw new Error('Usage: freeskydive doctor|up|point|box|clear|do|mcp|benchmark')
    }
  } finally {
    session.close()
  }
}

main().catch(error => { console.error(error.message); process.exitCode = 1 })
