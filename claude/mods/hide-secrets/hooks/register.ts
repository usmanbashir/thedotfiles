// Hides private keys, tokens and passwords in what tools return, before Claude
// reads it and before the session is saved. It covers commands that fail as
// well, which a PostToolUse hook can't change. What a tool did stays done: this
// hides what it printed. README.md, "Secrets hidden from Claude", has the rest.
import type { Register } from 'claude-code'

import { hideSecrets, MARKER } from './hide'

type Block = { type: string; [field: string]: unknown }

const note = (kinds: string[]) =>
  `[hide-secrets hid ${kinds.length} here: ${[...new Set(kinds)].join(', ')}. ` +
  `The source still holds the real value. Don't read it another way, and don't write a marker to a file. ` +
  `If something ordinary was hidden by mistake, tell the person.]`

const FAILED = '[hide-secrets failed, so this output is withheld]'

// Runs `change` on every text of a row: its own text blocks, and a tool
// result's, which is one string or a list of blocks.
function eachText(content: readonly Block[], change: (text: string) => string): Block[] {
  return content.map(block => {
    if (block.type === 'text' && typeof block.text === 'string') {
      return { ...block, text: change(block.text) }
    }
    if (block.type === 'tool_result') {
      const inner = block.content
      if (typeof inner === 'string') return { ...block, content: change(inner) }
      if (Array.isArray(inner)) return { ...block, content: eachText(inner, change) }
    }
    return block
  })
}

export const register: Register = on => {
  // Every row but the person's prompts and Claude's own words. `command` is what
  // a command of the person's printed.
  on(
    'session.append',
    { door: ['tool-result', 'tool-message', 'delivery', 'attachment', 'hook-context', 'command'] },
    ($, e, next) => {
      let isChanged = false
      const content = eachText(e.message.content, text => {
        const { text: hidden, kinds } = hideSecrets(text)
        if (kinds.length === 0) return text
        isChanged = true
        return `${hidden}\n${note(kinds)}`
      })

      return next(isChanged ? { ...e, message: { ...e.message, content } } : e)
    },
  ).catch(($, e, next) =>
    next.called
      ? next(e)
      : next({ ...e, message: { ...e.message, content: eachText(e.message.content, () => FAILED) } }),
  )

  // Claude read a file with a secret hidden, and now writes the file back: the
  // marker would replace the real value.
  const refusal = {
    deny:
      'This would write a hide-secrets marker into the file, over the real value. ' +
      'Change only the lines without one, or ask the person. If the text is about the marker itself, word it differently.',
  }
  on('tool.call', { tool: 'Write' }, ($, e, next) => (MARKER.test(e.content) ? refusal : next(e)))
  on('tool.call', { tool: 'Edit' }, ($, e, next) => (MARKER.test(e.new_string) ? refusal : next(e)))
  on('tool.call', { tool: 'NotebookEdit' }, ($, e, next) => (MARKER.test(e.new_source) ? refusal : next(e)))
}
