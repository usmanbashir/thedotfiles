// claude plugin test claude/mods/hide-secrets
//
// Every secret here is made up, and put together as the test runs, so this
// public file holds nothing with a secret's shape.
import { describe, expect, mock, test } from 'claude-code/testing'

const LINE = 'MADEUPmadeup0123'.repeat(4)
const HEAD = (kind = '') => `-----BEGIN ${kind}PRIVATE` + ' KEY-----'
const FOOT = (kind = '') => `-----END ${kind}PRIVATE` + ' KEY-----'
const pem = (kind = '') => [HEAD(kind), LINE, LINE, 'MADEup0=', FOOT(kind)].join('\n')
const SUM = '421ffd11'.repeat(8)
const made = (prefix: string, length: number) => prefix + 'Ab1'.repeat(length).slice(0, length)

// row TEXT: a Bash result with that text, sent through the mod. What the
// session kept of it comes back as text.
async function row(
  $: any,
  text: unknown,
  { door = 'tool-result', isError = false }: { door?: string; isError?: boolean } = {},
): Promise<string> {
  const isResult = door === 'tool-result'
  const kept = await $.session.append({
    door,
    origin: isResult ? { kind: 'tool', tool: 'Bash' } : { kind: 'engine' },
    uuid: '00000000-0000-4000-8000-000000000000',
    message: {
      type: 'user',
      role: 'user',
      content: isResult
        ? [{ type: 'tool_result', tool_use_id: 'toolu_1', content: text, is_error: isError }]
        : [{ type: 'text', text }],
    },
  })
  return JSON.stringify(kept.message.content)
}

const hides = (name: string, text: string, secret: string, keeps: string[] = []) =>
  test(name, async ($, on) => {
    mock.session(on)
    const kept = await row($, text)
    expect(kept.includes(secret)).toBe(false)
    expect(kept.includes('[hidden: ')).toBe(true)
    expect(kept.includes('[hide-secrets hid ')).toBe(true)
    for (const word of keeps) expect(kept.includes(word)).toBe(true)
  })

const leaves = (name: string, text: string) =>
  test(name, async ($, on) => {
    mock.session(on)
    const kept = await row($, text)
    expect(kept.includes('hidden: ')).toBe(false)
    expect(kept.includes(JSON.stringify(text).slice(1, -1))).toBe(true)
  })

describe('private keys', () => {
  hides('a key on its own', pem(), LINE)
  hides('an RSA key', pem('RSA '), LINE)
  hides('an OpenSSH key', pem('OPENSSH '), LINE)
  hides(
    'a key inside a YAML file, after a certificate',
    `tls:\n  certificates:\n    - certFile: |\n        -----BEGIN CERTIFICATE-----\n        CERT${LINE}\n        -----END CERTIFICATE-----\n      keyFile: |\n${pem().replace(/^/gm, '        ')}\n      stores: [default]`,
    `        ${LINE}`,
    ['certFile', `CERT${LINE}`, 'keyFile', 'stores: [default]'],
  )
  hides('a key that grep printed', pem().replace(/^/gm, '/etc/tls.yml-12-'), LINE)
  hides('a key on one line, with \\n in it', `{"key": "${pem().replaceAll('\n', '\\n')}", "id": 7}`, LINE, ['id'])
  hides('the first lines of a key', [HEAD(), LINE, LINE].join('\n'), LINE)
  hides('the last lines of a key', [LINE, LINE, 'MADEup0=', FOOT(), 'after'].join('\n'), LINE, ['after'])
  hides('the last lines of a key that grep printed', [LINE, LINE, 'MADEup0=', FOOT()].join('\n').replace(/^/gm, 'tls.yml-12-'), LINE)
  hides('the short last line of a key', `${pem()}\nafter`, 'MADEup0=', ['after'])
  hides('a key in base64', `tls.key: LS0tLS1CRUdJTiBQUklWQVRF${LINE}`, LINE, ['tls.key'])
  hides('an age key', `# public key: age1x\nAGE-SECRET-KEY-1${'QZ'.repeat(29)}`, 'QZQZ', ['age1x'])

  hides('Windows line endings', pem().replaceAll('\n', '\r\n'), LINE)
  hides('a cut key with a passphrase, as Read numbers it', [HEAD('RSA '), 'Proc-Type: 4,ENCRYPTED', 'DEK-Info: AES-128-CBC,0A1B', '', LINE, LINE].map((l, i) => `${i + 1}\t${l}`).join('\n'), LINE)
  hides('a cut PGP key', [HEAD('PGP ').replace('KEY-', 'KEY BLOCK-'), '', LINE, LINE].join('\n'), LINE)
  hides('a cut key on one line', `"key": "${pem().replaceAll('\n', '\\n').slice(0, 120)}`, LINE.slice(0, 40), ['key'])
  hides('a key in short lines', [HEAD(), ...(LINE + LINE).match(/.{32}/g)!, FOOT()].join('\n'), LINE.slice(0, 32))
  hides('a key in a diff', pem().replace(/^/gm, '+'), LINE)
  hides('two keys', `${pem()}\nbetween\n${pem('EC ')}`, LINE, ['between'])

  hides('a cut key with a passphrase, as cat -n numbers it', [HEAD('RSA '), 'Proc-Type: 4,ENCRYPTED', 'DEK-Info: AES-128-CBC,0A1B', '', LINE, LINE].map((l, i) => `     ${i + 1}\t${l}`).join('\n'), LINE)
  hides('two key files printed together', `${pem()}${pem().replaceAll('MADEUP', 'SECOND')}\nafter`, 'SECONDmadeup', ['after'])
  hides('a key after a mention, on one line', `x="${HEAD()} ${FOOT()}"; y="${pem().replaceAll('\n', '\\n')}"`, LINE, ['x='])
  hides('a PGP key in base64', `key: LS0tLS1CRUdJTiBQR1AgUFJJ${LINE}`, LINE, ['key: '])
  hides('a wrapped base64 key, and not what follows', `LS0tLS1CRUdJTiBQUklWQVRF${LINE}\n${LINE}\n  someVeryLongConfigurationName: 1\n${SUM}  a.pem`, LINE, ['\\n\\n  someVeryLongConfigurationName: 1', `${SUM}  a.pem`])

  test('line numbers stay right', async ($, on) => {
    mock.session(on)
    const kept = JSON.parse(await row($, `one\n${pem()}\nseven`))
    expect(kept[0].content.split('\n')[6]).toBe('seven')
  })

  leaves('a certificate', `-----BEGIN CERTIFICATE-----\n${LINE}\n-----END CERTIFICATE-----`)
  leaves('a public key', `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAA${LINE.slice(0, 40)} me@host`)
  leaves('checksums under a header', `grep found ${HEAD()} in:\n\n${SUM}  a.pem\n${SUM}  b.pem`)
  leaves('checksums over a footer', `${SUM}\n${SUM}\n${FOOT()} is the footer`)
  leaves('a comment under a header', `const HDR = "${HEAD()}"\n\n// ${SUM}`)
  leaves('code that names the header', `if text.startswith("${HEAD()}"):\n    return True`)
})

describe('tokens', () => {
  for (const [name, token] of [
    ['GitHub', made('gh' + 'p_', 36)],
    ['GitHub, fine-grained', made('github' + '_pat_', 82)],
    ['Anthropic', made('sk-' + 'ant-api03-', 90)],
    ['Tailscale', made('ts' + 'key-auth-k', 16) + '-' + made('', 32)],
    ['Resend', made('re' + '_', 9) + '_' + made('', 24)],
    ['Backblaze', made('K0' + '05', 27)],
    ['Slack', made('xo' + 'xb-', 40)],
    ['a JWT', `${made('ey' + 'J', 20)}.${made('ey' + 'J', 40)}.${made('', 43)}`],
  ] as const) {
    hides(name, `the token is ${token} here`, token, ['the token is', 'here'])
  }
  hides('a healthchecks.io address', 'curl https://hc-ping.com/' + '0a1b2c3d-'.repeat(2) + '0a1b-0a1b-0a1b2c3d4e5f', '0a1b2c3d')
  hides('an Authorization header', `> Authorization: Bearer ${made('', 40)}`, made('', 40))
})

describe('named values', () => {
  hides('an environment file', 'DB_USER=immich\nDB_PASSWORD=correcthorse\nPORT=5432', 'correcthorse', ['DB_USER=immich', 'PORT=5432'])
  hides('a quoted value with spaces', 'export APP_SECRET="correct horse battery"', 'horse', ['APP_SECRET='])
  hides('YAML', 'user: me\npassword: hunter2hunter2\nport: 1', 'hunter2hunter2', ['user: me', 'port: 1'])
  hides('JSON', '{"api_key": "hunter2hunter2", "id": 7}', 'hunter2hunter2', ['id'])
  hides('JSON inside a string', '{\\"client_secret\\":\\"hunter2hunter2\\",\\"id\\":7}', 'hunter2hunter2', ['id'])
  hides('WireGuard', `PrivateKey = ${'aB3'.repeat(14)}a=`, 'aB3aB3', ['PrivateKey = '])
  hides('a database address', 'postgres://app:hunter2@db:5432/app', 'hunter2', ['postgres://app:', '@db:5432/app'])

  hides('a token under a long name', 'GH_TOKEN: hunter2hunter2\napiToken: x', 'hunter2hunter2', ['apiToken: x'])
  hides('a secret in YAML', 'secret: hunter2hunter2', 'hunter2hunter2')
  hides('a flag', 'restic --password hunter2hunter2 --repo /srv', 'hunter2hunter2', ['--repo /srv'])
  hides("an address's token", 'GET /api?token=hunter2hunter2&page=3 200', 'hunter2hunter2', ['&page=3 200'])

  leaves('dotted code', 'const token = req.headers.authorization2\npassword: formData.password2,\nsecretKey: values.s3SecretKey,')
  leaves('file names', 'private_key: id_ed25519\nssl_private_key: certs/key1.pem\nsecret_key: kubernetes.io/tls-v1')
  leaves('a digest', `token: sha256:${SUM}`)
  leaves('page tokens in capitals', 'PAGE_TOKEN=0857374918273645\nCONTINUATION_TOKEN=0857374918273645')
  leaves('a design token', '- token: css-color-primary-500')
  leaves('a CSS class', 'task-sk-loading-spinner-container-with-a-long-name-here sk-estimator-container-0123456789-abcdef-0123')
  leaves('a name in Markdown', 'set `FORGEJO_SECRET_KEY=` in 12 places, and `api_token = ` once, `sudo x`')
  leaves('a message', '{UnexpectedToken:"Unexpected token %0",id:1}')
  leaves('placeholders', 'redis://user:pass@localhost:6379 https://username:password@example.com {password: "secret123"}')
  leaves('a constant in code', 'const TOKEN=getAccessTokenFromStore')
  leaves('a package', '"token": "eslint-visitor-keys@3.4.3"')
  leaves('two strings in code', `const re = "${HEAD()}", id = "${LINE.slice(0, 32)}"`)
  leaves('a comparison', 'if (password == previous123) return')
  leaves('a variable', 'DB_PASSWORD=${DB_PASSWORD}\nexport GH_TOKEN=$(gh auth token)')
  leaves('code', 'function login(password: string, token: string) { return check(password) }')
  leaves('a function call', 'const password = hashPassword2(user)')
  leaves('a path', 'DB_PASSWORD_FILE=/run/secrets/db1\nssl_private_key: /etc/ssl/private/x1.pem')
  leaves('a value SOPS encrypted', 'resend_api_key: ENC[AES256_GCM,data:abc123,iv:def456,tag:ghi789,type:str]')
  leaves('a page token', '{"nextPageToken": "08573749182736450192abcd", "max_tokens": 128000}')
  leaves('a commit and a checksum', `${'c935e62a'.repeat(5)}  file\n${'421ffd11'.repeat(8)}  notes.txt`)
  leaves('an address with a port', 'http://198.51.100.7:8384/ and git@github.com:me/repo.git')
})

describe('rows', () => {
  test('a command that failed', async ($, on) => {
    mock.session(on)
    const kept = await row($, `Exit code 1\n${pem()}`, { isError: true })
    expect(kept.includes(LINE)).toBe(false)
    expect(kept.includes('Exit code 1')).toBe(true)
    expect(kept.includes('"is_error":true')).toBe(true)
  })

  test('a result made of blocks', async ($, on) => {
    mock.session(on)
    const kept = await row($, [{ type: 'text', text: 'first' }, { type: 'text', text: pem() }])
    expect(kept.includes(LINE)).toBe(false)
    expect(kept.includes('first')).toBe(true)
  })

  for (const door of ['delivery', 'attachment', 'hook-context', 'tool-message', 'command']) {
    test(`the door ${door}`, async ($, on) => {
      mock.session(on)
      expect((await row($, pem(), { door })).includes(LINE)).toBe(false)
    })
  }

  test("the person's own prompt is left alone", async ($, on) => {
    mock.session(on)
    expect((await row($, pem(), { door: 'prompt' })).includes(LINE)).toBe(true)
  })

  test('hiding twice changes nothing more', async ($, on) => {
    mock.session(on)
    const once = JSON.parse(await row($, `DB_PASSWORD=correcthorse\n${pem()}`))[0].content
    const twice = JSON.parse(await row($, once))[0].content
    expect(twice).toBe(once)
  })

})

// Each of these once took from seconds to minutes: a search from every name to
// the end of one long line.
describe('speed', () => {
  for (const [name, unit] of [
    ['web tokens', '-eyJ'],
    ['names', 'password='],
    ['values', 'token=abc&'],
    ['open quotes', 'password="'],
    ['open single quotes', "password='"],
    ['quotes in a string', 'password\\":\\"'],
    ['headers', `${HEAD()}\n\n\n`],
    ['headers with a word', `${HEAD()} abcdefghijklmnopqrst\n`],
    ['footers with a word', `${FOOT()} abcdefghijklmnopqrst\n`],
    ['base64', 'aB3+/xyz'],
  ] as const) {
    test(`half a megabyte of ${name}`, async ($, on) => {
      mock.session(on)
      const start = Date.now()
      const kept = await row($, unit.repeat(500_000 / unit.length) + '\n' + pem())
      expect(kept.includes(LINE)).toBe(false)
      expect(Date.now() - start < 3000).toBe(true)
    })
  }
})

describe('writing a marker back', () => {
  const marker = '[hidden: ' + 'password]'
  test('is refused', async ($, on) => {
    on('tool.call', () => ({ result: {} }) as any)
    const write = await $.tool.call({ tool: 'Write', file_path: '/x/.env', content: `DB_PASSWORD=${marker}\n` })
    const edit = await $.tool.call({ tool: 'Edit', file_path: '/x/.env', old_string: 'a', new_string: marker })
    expect(JSON.stringify(write).includes('hide-secrets marker')).toBe(true)
    expect(JSON.stringify(edit).includes('hide-secrets marker')).toBe(true)
  })
  test('other writes go on', async ($, on) => {
    let ran = 0
    on('tool.call', () => { ran++; return { result: {} } as any })
    await $.tool.call({ tool: 'Write', file_path: '/x/a', content: 'visible or [hidden]' })
    await $.tool.call({ tool: 'Edit', file_path: '/x/a', old_string: 'a', new_string: 'b' })
    expect(ran).toBe(2)
  })
})
