export const DEFAULT_PRIVACY_APPS = [
  'com.1password', 'com.agilebits', 'com.apple.keychainaccess',
  'com.bitwarden', 'org.keepassxc', 'com.dashlane', 'com.lastpass',
  '1password', 'keychain', 'bitwarden', 'keepass', 'dashlane', 'lastpass'
]

const OPAQUE_APPS = /(wechat|xinwechat|lark|feishu|qq|dingtalk|telegram|discord)/i
const EDITABLE_ROLES = new Set(['AXTextField', 'AXTextArea', 'AXComboBox', 'AXSearchField', 'AXWebArea'])

const DANGEROUS_SHELL = /\b(rm\s+-[a-z]*r[a-z]*f|rm\s+-rf|sudo\s+|mkfs|dd\s+if=|chmod\s+-R\s+777|shutdown\b|reboot\b|diskutil\s+erase|killall\s+-9)\b/i
const DESTRUCTIVE_INTENT = /(付款|立即支付|确认支付|转账|确认删除|永久删除|彻底删除|清空废纸篓|清空回收站|注销账号|删除仓库|delete\s+permanently|empty\s+trash|confirm\s+payment|pay\s+now|wire\s+transfer)/i
const SECRET_LEAK = /(sk-[a-zA-Z0-9_-]{20,}|ghp_[a-zA-Z0-9]{20,}|eyJ[a-zA-Z0-9_-]{10,}\.[a-zA-Z0-9_-]{10,}\.[a-zA-Z0-9_-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY-----)/

export function getPrivacyApps(extra = []) {
  const fromEnv = String(process.env.FREESKYDIVE_PRIVACY_APPS || '')
    .split(',')
    .map(s => s.trim())
    .filter(Boolean)
  return [...new Set([...DEFAULT_PRIVACY_APPS, ...fromEnv, ...extra])]
}

export function isPrivacyApp(frontApp, extra = []) {
  if (!frontApp) return false
  const bundle = String(frontApp.bundleId || '').toLowerCase()
  const name = String(frontApp.name || '').toLowerCase()
  return getPrivacyApps(extra).some(token => {
    const needle = token.toLowerCase()
    return needle && (bundle.includes(needle) || name.includes(needle))
  })
}

export function isOpaqueZeroAxApp(frontApp, elements = []) {
  const bundle = String(frontApp?.bundleId || '')
  const name = String(frontApp?.name || '')
  const hasEditableAx = Array.isArray(elements) && elements.some(el => EDITABLE_ROLES.has(el?.role))
  if (hasEditableAx) return false
  return OPAQUE_APPS.test(bundle) || OPAQUE_APPS.test(name)
}

export function evaluateActionRisk(action = {}, context = {}) {
  if (!action || typeof action !== 'object') return { risk: 'safe' }
  const text = String(action.text || '')
  const targetLabel = String(action.label || context.targetLabel || '')
  const goal = String(context.goal || '')

  if (action.action === 'type' && SECRET_LEAK.test(text)) {
    return { risk: 'block', reason: '敏感凭据/私钥防泄漏拦截' }
  }
  if (action.action === 'type' && DANGEROUS_SHELL.test(text)) {
    return { risk: 'confirm', reason: `高危终端命令: ${text.slice(0, 60)}` }
  }
  if (['click', 'double_click', 'key'].includes(action.action)) {
    const combined = `${targetLabel} ${action.reason || ''} ${action.key || ''}`
    if (DESTRUCTIVE_INTENT.test(combined)) {
      return { risk: 'confirm', reason: `高危不可逆操作: ${targetLabel || goal.slice(0, 40)}` }
    }
    if (action.action === 'key' && action.key === 'backspace' && (action.modifiers || []).includes('cmd')) {
      return { risk: 'confirm', reason: '高危删除快捷键 (Cmd+Delete)' }
    }
  }
  if (action.highRisk === true) {
    return { risk: 'confirm', reason: action.reason || '模型标记为高危操作' }
  }
  return { risk: 'safe' }
}

export function classifyConfirmation(text = '') {
  const compact = text.normalize('NFKC').toLowerCase().replace(/[\p{P}\s]+/gu, '')
  if (/^(确认|确定|继续|好的|好|执行|同意|是的|可以|行|yes|ok|confirm|proceed|goahead)$/.test(compact)) {
    return 'confirm'
  }
  if (/^(取消|算了|不要|别|停|停下|拒绝|放弃|不行|no|cancel|abort|stop|deny)$/.test(compact)) {
    return 'cancel'
  }
  return null
}

export function hasTemporalReference(text = '') {
  return /(刚才|刚刚|上一个|上一页|前面那个|刚弹出来|刚才那个|previous|just now|earlier|last one|that popup)/i.test(String(text || ''))
}
