// A model catalog in Codex's own format ({"models": [ModelInfo...]}, openai/codex
// codex-rs/protocol/src/openai_models.rs) for the ROMEO models, served by dsh-romeo's bridge to
// Codex's GET <base_url>/models?client_version=... (vLLM's own /v1/models is OpenAI's format, which
// Codex cannot decode). Each entry is Codex's fallback metadata for an unknown model
// (codex-rs/models-manager/src/model_info.rs, model_info_from_slug), with the model's real context
// window, its inputs, a name, and visibility "list" so that Codex's model picker shows it.
//   node share/codex-catalog.mjs PROMPT_FILE SLUG|NAME|CONTEXT|INPUTS [...]   -> JSON on stdout
// INPUTS: text or text,image. Only Node built-ins.

import { readFileSync } from 'node:fs'

const [promptFile, ...entries] = process.argv.slice(2)
if (!promptFile || entries.length === 0) {
  console.error('usage: node codex-catalog.mjs PROMPT_FILE SLUG|NAME|CONTEXT|INPUTS [...]')
  process.exit(2)
}
const instructions = readFileSync(promptFile, 'utf8')
const efforts = [
  { effort: 'low', description: 'Fast responses with lighter reasoning' },
  { effort: 'medium', description: 'Balances speed and reasoning depth for everyday tasks' },
  { effort: 'high', description: 'Greater reasoning depth for complex problems' },
  { effort: 'xhigh', description: 'Extra high reasoning depth for complex problems' },
  { effort: 'max', description: 'Maximum reasoning depth for the hardest problems' },
]

const models = entries.map((entry, i) => {
  const [slug, name, context, inputs] = entry.split('|')
  const window = Number(context)
  if (!slug || !Number.isInteger(window) || window <= 0) {
    console.error(`bad entry: ${entry}`)
    process.exit(2)
  }
  return {
    slug,
    display_name: name || slug,
    description: `${name || slug} on ROMEO (dsh-romeo)`,
    default_reasoning_level: 'max',
    supported_reasoning_levels: efforts,
    shell_type: 'unified_exec',
    visibility: 'list',
    supported_in_api: true,
    priority: i + 1,
    availability_nux: null,
    upgrade: null,
    model_messages: { instructions_template: instructions },
    include_skills_usage_instructions: false,
    include_plugin_usage_instructions: false,
    include_apps_usage_instructions: false,
    supports_reasoning_summary_parameter: true,
    default_reasoning_summary: 'auto',
    support_verbosity: false,
    default_verbosity: null,
    apply_patch_tool_type: null,
    web_search_tool_type: 'text',
    truncation_policy: { mode: 'bytes', limit: 10000 },
    supports_image_detail_original: false,
    context_window: window,
    max_context_window: window,
    effective_context_window_percent: 95,
    experimental_supported_tools: [],
    input_modalities: (inputs || 'text').split(',').filter((x) => x === 'text' || x === 'image'),
    supports_search_tool: false,
    supports_experimental_context: false,
    use_responses_lite: false,
    supports_reasoning_effort_updates: false,
  }
})
process.stdout.write(`${JSON.stringify({ models })}\n`)
