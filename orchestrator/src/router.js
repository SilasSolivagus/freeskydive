const meaningful = /[\p{L}\p{N}]/u
const normalize = text => text.normalize('NFKC').toLowerCase()

export function stripEchoPrefix(transcript, activeSpokenText = '') {
  const spoken = [...normalize(activeSpokenText || '')].filter(c => meaningful.test(c))
  if (!spoken.length) return transcript.trim()
  let index = 0, offset = 0
  for (const char of transcript) {
    offset += char.length
    if (!meaningful.test(char)) continue
    if (normalize(char) !== spoken[index++]) break
    if (index === spoken.length) {
      const rest = transcript.slice(offset)
      if (/[a-z0-9]/.test(spoken.at(-1)) && /^[a-z0-9]/i.test(rest)) break
      return rest.replace(/^[\s\p{P}]+/u, '').trim()
    }
  }
  return transcript.trim()
}

export function classifyBargeIn(text, activeTask, llmClassifier) {
  const cleanedText = text.trim()
  const result = route => ({ route, cleanedText })
  const words = normalize(cleanedText).replace(/[\p{P}\s]+/gu, ' ').trim()
  const compact = words.replaceAll(' ', '')
  if (/^(停|停下|先停一下|停一下|别动|取消)$/.test(compact) ||
      /^(stop|cancel|wait|halt)\b/.test(words)) return result('stop')
  const length = compact.match(/[\p{L}\p{N}]/gu)?.length ?? 0
  if (!length) return result('ignore')
  if (!activeTask) return result('new')
  if (/^(不是|换成|改为|顺便|先|等等)/.test(compact) ||
      /^(instead|actually)\b/.test(words)) return result('steer')
  if (length < 2 || /^([嗯呃啊哦]+|uh+|um+|erm+)+$/.test(compact)) return result('ignore')

  const goal = /^(打开|关闭|启动|搜索|查找|帮我|播放|新建|发送|写一|切换到)/.test(compact) ||
    /^(open|launch|close|search|find|play|create|send|write|switch)\b/.test(words)
  const fallback = !goal && (length <= 8 || (/^[a-z ]+$/.test(words) &&
    words.split(' ').length <= 4)) ? 'steer' : 'retarget'
  if (!llmClassifier) return result(fallback)
  return Promise.resolve().then(() => llmClassifier(cleanedText, activeTask)).then(answer => {
    const route = answer?.route ?? answer
    return result(['ignore', 'stop', 'steer', 'retarget'].includes(route) ? route : fallback)
  }, () => result(fallback))
}
