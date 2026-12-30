const PIXEL_MODELS = /(deepseek|glm|ollama|llama|qwen2\.5vl|llava|minicpm)/i
const NORM_MODELS = /(gpt|o1|o3|o4|gemini|qwen3|qwen-vl|doubao|claude|seed)/i

export function resolveCoordMode(model = '', override = process.env.FREESKYDIVE_COORD_MODE || 'auto') {
  const mode = String(override || 'auto').trim().toLowerCase()
  if (mode === 'pixel' || mode === 'norm1000') return mode
  if (PIXEL_MODELS.test(model)) return 'pixel'
  if (NORM_MODELS.test(model)) return 'norm1000'
  return 'pixel'
}

export function mainMonitor(monitors = []) {
  return monitors.find(m => m?.isMain) || monitors[0] || null
}

export function toScreenPoint(x, y, { mode = 'pixel', frame } = {}) {
  if (!Number.isFinite(x) || !Number.isFinite(y)) return { x, y }
  const display = mainMonitor(frame?.monitors)
  const displayW = display?.width || frame?.width || 1280
  const displayH = display?.height || frame?.height || 832
  const originX = display?.x || 0
  const originY = display?.y || 0

  if (mode === 'norm1000') {
    const nx = Math.max(0, Math.min(1000, x))
    const ny = Math.max(0, Math.min(1000, y))
    return {
      x: Math.round(originX + (nx / 1000) * displayW),
      y: Math.round(originY + (ny / 1000) * displayH)
    }
  }

  const fw = frame?.width || displayW
  const fh = frame?.height || displayH
  if (fw > 0 && fh > 0 && (fw !== displayW || fh !== displayH)) {
    return {
      x: Math.round(originX + (x / fw) * displayW),
      y: Math.round(originY + (y / fh) * displayH)
    }
  }
  return { x: Math.round(x), y: Math.round(y) }
}
