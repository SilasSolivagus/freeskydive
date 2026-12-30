import { createInterface } from 'node:readline'
import { FreeSkydiveOrchestrator } from './orchestrator.js'

const number = { type: 'number' }, string = { type: 'string' }, boolean = { type: 'boolean' }
const position = { x: number, y: number }
const overlay = { ...position, label: string, durationMs: number, replace: boolean }
const definitions = [
  ['screen_capture', 'Capture the desktop and accessibility elements', {
    maxWidth: number, quality: number, includeElements: boolean, align14: boolean
  }],
  ['show_me_point', 'Highlight a point without clicking (returns annotationId)', { ...overlay, radius: number }, ['x','y']],
  ['show_me_box', 'Outline a rectangle without clicking (returns annotationId)', { ...overlay, width: number, height: number },
    ['x','y','width','height']],
  ['show_me_clear', 'Clear one annotation by annotationId or all highlights', { annotationId: string }],
  ['desktop_act', 'Perform one guarded desktop action', {
    action: { type: 'string', enum: ['click','double_click','right_click','move','type','key','scroll','wait'] },
    ...position, text: string, key: string, modifiers: { type: 'array', items: string },
    deltaX: number, deltaY: number, durationMs: number, label: string, highRisk: boolean
  }, ['action']],
  ['voice_speak', 'Speak a sentence', { sentence: string }, ['sentence']],
  ['session_status', 'Read the current voice and desktop session state'],
  ['confirm_action', 'Approve or reject a pending high-risk desktop action', { approved: boolean }, ['approved']],
  ['verify_caret', 'Verify blinking visual text caret at screen coordinates for zero-AX apps', { ...position, sampleDelayMs: number }, ['x','y']]
]
const tools = definitions.map(([name, description, properties = {}, required = []]) =>
  ({ name, description, inputSchema: { type: 'object', properties, required, additionalProperties: false } }))

function valid({ properties, required }, args) {
  if (!args || typeof args !== 'object' || Array.isArray(args)) return false
  return required.every(key => Object.hasOwn(args, key)) && Object.entries(args).every(([key, value]) => {
    if (!Object.hasOwn(properties, key)) return false
    const spec = properties[key]
    if (spec.type === 'array') return Array.isArray(value) && value.every(v => typeof v === 'string')
    return typeof value === spec.type && (!spec.enum || spec.enum.includes(value))
  })
}

export function createMcpServer(session = new FreeSkydiveOrchestrator()) {
  return async message => {
    const { id, method, params = {} } = message ?? {}
    const error = (code, message) => ({ jsonrpc: '2.0', id: id ?? null, error: { code, message } })
    const reply = result => ({ jsonrpc: '2.0', id, result })
    if (message?.jsonrpc !== '2.0' || typeof method !== 'string') return error(-32600, 'Invalid Request')
    if (id === undefined) return
    switch (method) {
      case 'initialize':
        return reply({
          protocolVersion: ['2024-11-05','2025-03-26','2025-06-18','2025-11-25'].includes(params?.protocolVersion)
            ? params.protocolVersion : '2025-06-18',
          capabilities: { tools: {} }, serverInfo: { name: 'freeskydive-orchestrator', version: '0.1.0' }
        })
      case 'tools/list': return reply({ tools })
      case 'tools/call': {
        const tool = tools.find(t => t.name === params?.name)
        const args = params?.arguments ?? {}
        if (!tool || !valid(tool.inputSchema, args)) return error(-32602, 'Invalid tool or arguments')
        try {
          let result
          switch (tool.name) {
            case 'screen_capture': result = await session.capture(args); break
            case 'desktop_act': result = await session.act(args); break
            case 'voice_speak': result = await session.speak(args.sentence); break
            case 'session_status': result = session.status(); break
            case 'confirm_action': result = { resolved: session.resolveConfirmation(args.approved, 'mcp') }; break
            case 'verify_caret': result = await session.verifyCaret(args); break
            default: result = await session.overlay(tool.name.slice(8), args)
          }
          const { jpegBase64, ...data } = result ?? {}
          const content = [{ type: 'text', text: JSON.stringify(data) }]
          if (jpegBase64) content.push({ type: 'image', mimeType: 'image/jpeg', data: jpegBase64 })
          return reply({ content })
        } catch (err) {
          return reply({ isError: true, content: [{ type: 'text', text: err.message }] })
        }
      }
      default: return error(-32601, 'Method not found')
    }
  }
}

export async function serveMcp(session, input = process.stdin, output = process.stdout) {
  const dispatch = createMcpServer(session)
  for await (const line of createInterface({ input })) {
    let reply
    try { reply = await dispatch(JSON.parse(line)) }
    catch { reply = { jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Parse error' } } }
    if (reply) output.write(JSON.stringify(reply) + '\n')
  }
}
