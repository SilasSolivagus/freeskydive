import { mkdirSync, renameSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { randomUUID } from 'node:crypto'

export class BarehandsBridge {
  constructor(targetDir) {
    this.dir = join(targetDir, 'state')
    mkdirSync(this.dir, { recursive: true })
    this.wave = Array(64).fill(0)
    this.state = ({ state }) => this.write('state',
      ({ acting: 'thinking', stopping: 'idle' })[state] ?? state)
    this.level = ({ rms }) => {
      this.wave.shift()
      this.wave.push(Math.max(0, Math.min(1, Number(rms) || 0)))
      this.write('wave.json', JSON.stringify(this.wave))
    }
    this.state({ state: 'idle' })
    this.level({ rms: 0 })
  }

  write(name, value) {
    const path = join(this.dir, name)
    const tmp = path + '.' + randomUUID()
    writeFileSync(tmp, value)
    renameSync(tmp, path)
  }

  attach(session) {
    session.on('session.state', this.state)
    session.on('input.audio.level', this.level)
    return () => {
      session.off('session.state', this.state)
      session.off('input.audio.level', this.level)
    }
  }
}
