// An MCP server in Claude Desktop's JSON config (claude_desktop_config.json), for dsh-romeo
// --claude-desktop --web on: the "romeo-web" server, RustXNG on ROMEO over SSH.
//   node share/claude-mcp.mjs check CONFIG NAME COMMAND [ARGS...]   prints same, missing or different
//   node share/claude-mcp.mjs write CONFIG NAME COMMAND [ARGS...]   prints added, updated or same
// Every other key of the file is kept as it was; before the first change, the file is copied once to
// CONFIG.before-dsh-romeo. A file that is not a JSON object is left alone (exit 1).
// Only Node built-ins, so it resolves from any directory.

import { copyFileSync, existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { dirname } from 'node:path'

const [mode, config, name, command, ...args] = process.argv.slice(2)
if (!['check', 'write'].includes(mode) || !config || !name || !command) {
  console.error('usage: node claude-mcp.mjs check|write CONFIG NAME COMMAND [ARGS...]')
  process.exit(2)
}

let data = {}
if (existsSync(config)) {
  try {
    data = JSON.parse(readFileSync(config, 'utf8'))
  } catch (error) {
    console.error(`${config} is not valid JSON (${error.message}): left as it is`)
    process.exit(1)
  }
  if (data === null || typeof data !== 'object' || Array.isArray(data)) {
    console.error(`${config} is not a JSON object: left as it is`)
    process.exit(1)
  }
}

const wanted = { command, args }
const current = data.mcpServers?.[name]
const state = current === undefined ? 'missing' : JSON.stringify(current) === JSON.stringify(wanted) ? 'same' : 'different'
if (mode === 'check' || state === 'same') {
  console.log(state)
  process.exit(0)
}

if (existsSync(config) && !existsSync(`${config}.before-dsh-romeo`)) copyFileSync(config, `${config}.before-dsh-romeo`)
data.mcpServers = { ...(data.mcpServers ?? {}), [name]: wanted }
mkdirSync(dirname(config), { recursive: true })
writeFileSync(`${config}.tmp-dsh-romeo`, `${JSON.stringify(data, null, 2)}\n`)
renameSync(`${config}.tmp-dsh-romeo`, config)
console.log(state === 'missing' ? 'added' : 'updated')
