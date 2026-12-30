// Finds secrets in text and puts a marker in their place. No Claude Code in
// here, only text in and text out. It runs on everything a tool prints, so no
// pattern may take longer than the text is long: hide.test.ts times the shapes
// that did.

export type Hidden = { text: string; kinds: string[] }

const mark = (kind: string) => `[hidden: ${kind}]`

// A whole marker, as Claude would copy it into a file.
export const MARKER = /\[hidden: (?:private key|password|secret|ping address|[A-Za-z ]{0,12}(?:token|key))\]/

// --- Private keys ---------------------------------------------------------

const BEGIN = /-----BEGIN [A-Z0-9 ]{0,40}PRIVATE KEY(?: BLOCK)?-----/
const END = /-----END [A-Z0-9 ]{0,40}PRIVATE KEY(?: BLOCK)?-----/

// A line of key material ends in a run of base64, after nothing or after what
// a tool put in front: an indent, a line number, a file name, a diff's sign.
const BODY = /(?:^|[\s:>|"'→-])([A-Za-z0-9+/]{16,}={0,2})["'\\,;\s]*$/
const SHORT_BODY = /(?:^|[\s:>|"'→-])[A-Za-z0-9+/]{1,}={0,2}["'\\,;\s]*$/
// What can stand between the first line and the material.
const KEY_HEADER = /(?:^|[\s:>|"'→\d-])(?:Proc-Type|DEK-Info|Version|Comment|Hash):|^(?:\S{0,200}[:-])?\s{0,20}\d*[\s:>|"'→+-]*$/

const isHex = (run: string) => /^[0-9a-f]+$/i.test(run)

function isBody(line: string): boolean {
  if (line.length > 1000) return false
  const run = BODY.exec(line)?.[1]
  return run !== undefined && !isHex(run)
}

// Sure to be key material, as against a long word in a sentence.
function isStrong(text: string): boolean {
  for (const [run] of text.matchAll(/[A-Za-z0-9+/]{24,}/g)) {
    if (/[a-z]/.test(run) && /[A-Z]/.test(run) && /\d/.test(run)) return true
  }
  return false
}

// Line by line, and the number of lines stays the same, so a file's line
// numbers stay right. A key cut short is hidden as far as it goes, if its first
// or its last line is there to tell that it is one.
function hideKeys(text: string): Hidden {
  if (!text.includes('PRIVATE KEY')) return { text, kinds: [] }
  const lines = text.split('\n')
  const line = (i: number) => lines[i] ?? ''
  const isEnd = (i: number) => END.test(line(i))
  const kinds: string[] = []

  // Hides from column `start` of line `from` to column `end` of line `to`.
  const hide = (from: number, to: number, start: number, end: number) => {
    const before = line(from).slice(0, start)
    const after = line(to).slice(end)
    for (let i = from; i <= to; i++) lines[i] = ''
    lines[to] = after
    lines[from] = before + mark('private key') + line(from)
    kinds.push('private key')
  }

  let i = 0
  let column = 0 // how much of line i is done
  const nextLine = (to = i + 1) => {
    i = to
    column = 0
  }

  while (i < lines.length) {
    const begin = BEGIN.exec(line(i).slice(column))

    if (begin) {
      const start = column + begin.index
      const bodyAt = start + begin[0].length
      const rest = line(i).slice(bodyAt)

      // All on one line, its line breaks written as \n or lost, and maybe cut
      // short.
      const close = END.exec(rest)
      const oneLine = close
        ? rest.slice(0, close.index + close[0].length)
        : (/^(?:\\+[nr]|\s){1,4}[A-Za-z0-9+/=\\\s"':,-]+/.exec(rest)?.[0] ?? '')
      if (isStrong(oneLine)) hide(i, i, start, bodyAt + oneLine.length)
      if (isStrong(oneLine) || close) {
        // The line may hold another.
        column = isStrong(oneLine) ? start : bodyAt + oneLine.length
        continue
      }

      let last = i
      while (last + 1 < lines.length) {
        let next = last + 1
        while (next < last + 10 && !isBody(line(next)) && !isEnd(next) && KEY_HEADER.test(line(next))) next++
        if (!isBody(line(next)) || BEGIN.test(line(next))) break
        last = next
      }
      if (last === i || !isStrong(lines.slice(i + 1, last + 1).join('\n'))) {
        nextLine()
        continue
      }
      if (isEnd(last + 1)) last += 1
      else if (isEnd(last + 2)) last += 2 // over the short last line
      else if (SHORT_BODY.test(line(last + 1))) last += 1

      const end = END.exec(line(last))
      hide(i, last, start, end ? end.index + end[0].length : line(last).length)
      nextLine(last) // two files printed together can share a line
      continue
    }

    const end = END.exec(line(i).slice(column))
    if (end && column === 0) {
      let first = i
      if (!isBody(line(i - 1)) && isBody(line(i - 2))) first-- // the short last line
      while (isBody(line(first - 1)) && !isEnd(first - 1)) first--
      if (isStrong(lines.slice(first, i).join('\n'))) hide(first, i, 0, end.index + end[0].length)
    }
    nextLine()
  }

  return { text: lines.join('\n'), kinds }
}

// --- Secrets with a shape of their own ------------------------------------

const RULES: { kind: string; pattern: RegExp }[] = [
  { kind: 'private key', pattern: /AGE-SECRET-KEY-[0-9A-Z-]{20,}/g },
  // A private key in base64, as Kubernetes and some .env files hold it.
  {
    kind: 'private key',
    pattern:
      /LS0tLS1CRUdJTiB(?:[PSFE]|QUklW|QR1AgUFJJ)[A-Za-z0-9+/=]{40,}(?:\r?\n[ \t]{0,40}[A-Za-z0-9+/=]{20,}(?=[ \t]{0,40}(?:\r?\n|$)))*/g,
  },
  { kind: 'GitHub token', pattern: /(?<!\w)(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_\w{60,})/g },
  { kind: 'GitLab token', pattern: /(?<![\w-])glpat-[\w-]{20,}/g },
  { kind: 'API key', pattern: /(?<![\w-])sk-(?=[\w-]{0,200}\d)(?=[\w-]{0,200}[A-Z])[\w-]{32,}/g },
  { kind: 'Tailscale key', pattern: /(?<![\w-])tskey-[a-z]{1,20}-[A-Za-z0-9-]{16,}/g },
  { kind: 'Resend key', pattern: /(?<!\w)re_[A-Za-z0-9]{8,}_[A-Za-z0-9]{20,}/g },
  { kind: 'Backblaze key', pattern: /(?<![\w+/])K00\d[A-Za-z0-9+/]{27}(?![\w+/])/g },
  { kind: 'Stripe key', pattern: /(?<!\w)[sr]k_(?:live|test)_[A-Za-z0-9]{20,}/g },
  { kind: 'Slack token', pattern: /(?<![\w-])xox[abeoprs]-[A-Za-z0-9-]{20,}/g },
  { kind: 'Google key', pattern: /(?<![\w-])AIza[\w-]{35}/g },
  { kind: 'npm token', pattern: /(?<!\w)npm_[A-Za-z0-9]{36}/g },
  // A JSON web token
  { kind: 'token', pattern: /(?<![\w-])eyJ[\w-]{10,}\.eyJ[\w-]{10,}\.[\w-]{16,}/g },
  { kind: 'ping address', pattern: /(?<=hc-ping\.com\/)[0-9a-f]{8}-[0-9a-f-]{27}/g },
  // user:password@host
  { kind: 'password', pattern: /(?<=:\/\/[^\s/:@"'`]{0,100}:)(?![$<{%*[])[^\s/@"'`]{3,200}(?=@)/g },
  {
    kind: 'token',
    pattern: /(?<=authorization\\?["']?\s{0,5}[:=]\s{0,5}\\?["']?(?:bearer|basic|token)\s{1,5})[\w.~+/=-]{12,}/gi,
  },
]

// --- Values that only their name gives away -------------------------------

const NAME =
  /password|passwd|passphrase|secret[_-]?access[_-]?key|(?:api|secret|access|private|encryption|signing|preshared|master|auth)[_-]?key|secret|token/gi
const SEPARATOR = /\\?["']?\s{0,20}(?:=>|:=|[:=])\s{0,20}/y
const FLAG_SEPARATOR = /[= ]\s{0,3}/y
const BARE = /[^\s"'`,;(){}<>[\]\\]*/y
const LONGEST = 5000 // of a value in quotes
// Names that end in "token" and hold none.
const NO_SECRET = /(?:page|next|prev|previous|continuation|cursor|sync|csrf|xsrf|max|design|colou?r)[_.-]?$/i

// What documents write where a password goes.
const PLACEHOLDER = /^(?:your[_-]?)?(?:pass|password|passwd|pwd|secret|token|redacted|changeme|example|x+|\.+)\d{0,3}$/i

// Paths, file names, host names, checksums and code: a value, but no secret.
const NOT_A_VALUE = [
  /^[$<{%*(&!=[]/,
  /^ENC\[/, // encrypted by SOPS
  /^(?:~|\.{0,2})\/[\w.@-]+\//,
  /\.(?:pem|key|crt|cer|pub|age|json|ya?ml|toml|txt|env|conf|ts|js|py)$/i,
  /^[\w-]+(?:\.[\w-]+)*\.[a-z]{2,}\/[\w./-]+$/i,
  /^sha\d+[:-]/i,
  /^id_(?:rsa|ed25519|ecdsa)/,
  /^@?[\w./-]+@\d+\.\d/, // a package and its version
  PLACEHOLDER,
]
const DOTTED = /^[A-Za-z_$][\w$]*(?:\??\.[A-Za-z_$][\w$]*)+$/
const KEBAB = /^[a-z]+(?:-[a-z0-9]+)+$/

function isSecret(value: string, name: string, isEnv: boolean, isQuoted: boolean): boolean {
  if (value.length < 8) return false
  const head = value.slice(0, 1000)
  if (NOT_A_VALUE.some(shape => shape.test(head))) return false
  if (!isQuoted && DOTTED.test(head)) return false
  // NAME=value, as `env` or an environment file has it.
  if (isEnv) return true
  // A digit keeps out code such as `password: string`.
  if (!/\d/.test(head)) return false
  if (/^pass/i.test(name)) return true
  return /[A-Za-z]/.test(head) && !/\s/.test(head) && !KEBAB.test(head)
}

function hideNamed(text: string): Hidden {
  const kinds: string[] = []
  let out = ''
  let done = 0
  // Where the last bare value and the last line ended: kept, so that many
  // names in one long line don't each search it to its end.
  let bareEnd = 0
  let lineEnd = -1

  NAME.lastIndex = 0
  for (let found = NAME.exec(text); found; found = NAME.exec(text)) {
    const name = found[0]
    const nameEnd = found.index + name.length
    const prefix = /[\w.-]*$/.exec(text.slice(Math.max(0, found.index - 64), found.index))?.[0] ?? ''
    if (/^token$/i.test(name) && NO_SECRET.test(prefix)) continue

    SEPARATOR.lastIndex = nameEnd
    FLAG_SEPARATOR.lastIndex = nameEnd
    const separator = SEPARATOR.exec(text) ?? (prefix.startsWith('--') ? FLAG_SEPARATOR.exec(text) : null)
    if (!separator) continue

    let start = nameEnd + separator[0].length
    let end: number
    const quote = /^\\?["']/.exec(text.slice(start, start + 2))?.[0]
    if (quote) {
      start += quote.length
      const close = text.slice(start, start + LONGEST).indexOf(quote)
      if (start > lineEnd) {
        const newline = text.indexOf('\n', start)
        lineEnd = newline < 0 ? text.length : newline
      }
      end = Math.min(close < 0 ? start + LONGEST : start + close, lineEnd)
    } else if (/[?&]$/.test(text.slice(Math.max(0, found.index - prefix.length - 1), found.index - prefix.length))) {
      end = start // an address's ?token=value&next=...
      while (end < text.length && /[\w.~%+/=-]/.test(text.charAt(end))) end++
    } else {
      if (start >= bareEnd) {
        BARE.lastIndex = start
        bareEnd = start + (BARE.exec(text)?.[0].length ?? 0)
      }
      end = bareEnd
      if (/[([]/.test(text.charAt(end))) continue // code: a call or an index
    }

    const isEnv = separator[0] === '=' && name === name.toUpperCase() && !/\b(?:const|let|var)\s+[\w.-]*$/.test(
      text.slice(Math.max(0, found.index - 80), found.index),
    )
    if (start < done || !isSecret(text.slice(start, end), name, isEnv, quote !== undefined)) continue
    out += text.slice(done, start) + mark(/^pass/i.test(name) ? 'password' : 'secret')
    done = end
    NAME.lastIndex = end
    kinds.push(/^pass/i.test(name) ? 'password' : 'secret')
  }

  return { text: out + text.slice(done), kinds }
}

export function hideSecrets(input: string): Hidden {
  const keys = hideKeys(input)
  const kinds = keys.kinds
  let text = keys.text

  for (const { kind, pattern } of RULES) {
    text = text.replace(pattern, found => {
      if (PLACEHOLDER.test(found)) return found
      kinds.push(kind)
      return mark(kind) + '\n'.repeat(found.split('\n').length - 1)
    })
  }

  const named = hideNamed(text)
  return { text: named.text, kinds: [...kinds, ...named.kinds] }
}
