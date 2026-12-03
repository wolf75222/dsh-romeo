# Other clients

[README](../README.md) · [Usage](usage.md) · **Other clients** · [Tuning](tuning.md) · [How it works](how-it-works.md) · [Troubleshooting](troubleshooting.md) · [Changes](changes.md) · [Development](development.md)

The gateway forwards every `/v1/...` request to vLLM, which speaks three APIs: OpenAI Chat Completions, OpenAI Responses and Anthropic Messages. So dsh is only one possible client. `dsh-romeo --run CMD` prepares the model and the tunnel like for dsh, then runs `CMD` with the endpoint in its environment:

| Client | Command | Through |
|---|---|---|
| [opencode](https://opencode.ai) | `dsh-romeo --run opencode` | a `romeo` provider in `~/.config/dsh-romeo/opencode.json`, given by `OPENCODE_CONFIG` and made the default model; opencode 2 gets `--standalone` (its background service, started without that config, would not show `romeo`) |
| [Codex CLI](https://github.com/openai/codex) | `dsh-romeo --run codex` | a `romeo` provider passed as `-c` options, on the Responses API |
| [Claude Code](https://code.claude.com) | `dsh-romeo --run claude` | `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, the model for every alias, and its real window (`CLAUDE_CODE_MAX_CONTEXT_TOKENS`: Claude Code takes an unknown model for a 200K one) |
| [Aider](https://aider.chat) | `dsh-romeo --run aider` | `OPENAI_API_BASE`, `OPENAI_API_KEY` and `AIDER_MODEL=openai/<model>` |
| OpenAI and Anthropic SDKs, curl, scripts | `dsh-romeo --run python3 my_agent.py` | `OPENAI_BASE_URL`, `OPENAI_API_KEY`, `ANTHROPIC_BASE_URL`, `DSH_ROMEO_MODEL` |

Arguments after the command are the client's own: `dsh-romeo --run codex exec "fix the tests"`, `dsh-romeo --run claude -p "..."`. None of these clients' own settings are modified, and the gateway's key is never written to disk (with voice on, only the Whisper job's own key is, in `~/.config/dsh-romeo/whisper.key`, readable by you only).

## Codex profiles (the CLI and the Codex app)

`dsh-romeo --codex-profile` (with `--launch` if no job runs) writes one Codex profile per model: `~/.codex/romeo-ergo.config.toml` (and `romeo-deepseek`, `romeo-kimi` for the others), Codex's own profile files. Your `config.toml` and default model are not touched: `codex` stays on your model, `codex -p romeo-ergo` runs on Ergo (1M window), and the Codex app can use the profile where it offers profiles. The profile's provider asks ROMEO for the gateway's key itself when Codex starts (its `auth` command, over SSH), so no key is written and a new key is picked up by itself. It needs dsh-romeo's tunnel: run `dsh-romeo --serve` first (after a sleep too). A profile file that dsh-romeo did not write is left alone. Codex wants a model catalog in its own format at `<base_url>/models?client_version=...`, not vLLM's OpenAI-style list: `--codex-profile` and `--codex-app` start dsh-romeo's bridge, which serves one for the ROMEO models ([share/codex-catalog.mjs](../share/codex-catalog.mjs): Codex's own metadata for an unknown model, with the real window, the inputs and a name, and Codex's default instructions, [share/codex/prompt.md](../share/codex/prompt.md), Apache-2.0), and the provider points `model_catalog_url` at it. So Codex knows the model (no "fallback metadata" warning) and its model picker shows it, as Amazon-Ergo.

The Codex app (in ChatGPT) reads no profile file: it takes the providers of `config.toml`. So `--codex-profile` also offers (asks first, in a terminal; `DSH_ROMEO_CODEX_CONFIG=yes` or `no`) to add the `romeo` provider to `~/.codex/config.toml`, between `# >>> dsh-romeo` markers, rewritten each time; the current provider and model stay, and the file is copied once to `config.toml.before-dsh-romeo`. The app's code has a Settings > Provider & Gateway screen that lists those providers and sets one as current; not every account shows it yet (a Free ChatGPT account on 2026-12-02 did not).

With `--web on`, Codex also gets web search: the profiles and the `config.toml` block hold an MCP server `romeo-web`, RustXNG on ROMEO over SSH (its `search` and `read_page` tools, queries from ROMEO), given 60 s to start. Checked with Codex on Ergo: it searched, read a page and answered with its source. In the model catalog, Ergo's efforts go up to `max`, the default (Ergo accepts low to max; Amazon describes its reasoning as fixed).

Checked on 2026-12-03 in the Codex app (ChatGPT for macOS): after `--codex-app on` and a restart, its model picker shows Amazon-Ergo, and a chat runs on `dsh-ergo-1m`.

Without that screen, `dsh-romeo --models ergo --codex-app on` switches the app itself: config.toml's current `model_provider` and `model` become `romeo` and `dsh-ergo-1m` (the provider is added first; the earlier values are kept in `~/.config/dsh-romeo/codex-app.previous`), then restart the app. The whole app follows, as with Claude Desktop, and the Codex CLI too when it has no `-p`. `dsh-romeo --codex-app off` puts your own provider and model back (it needs no ROMEO, no job); restart the app again. Like any client, it needs the tunnel and a running model job.

## Claude Desktop

Claude Desktop's third-party inference is app-wide: once it is on, the app's chats and its Code tab all run on the ROMEO model, and Anthropic's models (Opus...) are gone from the app until you switch back (the app keeps each mode in its own data folder, `Claude` and `Claude-3p`). To keep Anthropic's models in the app and work with a ROMEO model beside them, use `dsh-romeo --run claude`: Claude Code in a terminal, on the full 1M context, with web search (`romeo-web`) and the app untouched.

`dsh-romeo --claude-desktop` (with `--launch` if no job runs) prepares the model and the tunnel, then prints what to set in Claude Desktop's third-party inference: the app's chats and its Code tab then run on the ROMEO model. vLLM speaks Anthropic's Messages API itself, so no proxy (LiteLLM...) is needed. In the app: **Help > Troubleshooting > Enable Developer Mode**, then **Developer > Configure Third-Party Inference**:

| | |
|---|---|
| Inference provider | Gateway |
| Gateway base URL | `http://127.0.0.1:11318` (no `/v1`) |
| Credential kind | Static API key |
| API key | the gateway's key: in a terminal on macOS, `--claude-desktop` copies it to the clipboard instead of printing it |
| Model | the agent's model under its `claude-` name, e.g. `claude-dsh-ergo-1m` (the small/fast one: DeepSeek with `ergo+deepseek` or `kimi+deepseek`) |

Apply and restart the app. dsh-romeo writes none of the app's settings. The app only offers models whose name looks like Claude's, so `--claude-desktop` starts dsh-romeo's bridge on the login node (the one that describes Ergo's images, [How it works](how-it-works.md)): it lists each model a second time as `claude-` + its name and passes those requests to the model itself. A later dsh-romeo run (the Web UI, say) keeps the bridge as the tunnel's target while it runs, so the app keeps its names. With Ergo, images pasted in the app are described by Qwen3-VL as in dsh. Web search: off by default for Claude (a slow SSH login made Claude give up on the server at its start). With `--web on` and `DSH_ROMEO_CLAUDE_MCP=ask` (or `yes`), `--claude-desktop` offers to add an MCP server `romeo-web` to Claude Desktop's config (`claude_desktop_config.json`, copied once to `.before-dsh-romeo`) and to Claude Code's (user scope, so the app's Code tab too). It runs `rustxng mcp` on ROMEO over SSH, through dsh-romeo's connection when it is open, else a new batch login: the model gets RustXNG's `search` and `read_page` tools (a page that a search returned), and the queries leave from ROMEO. It needs no model job. Restart the app to load it. `DSH_ROMEO_CLAUDE_MCP=yes` adds it without asking, `no` never; `DSH_ROMEO_CLAUDE_DESKTOP_CONFIG` names another config file. dsh's Whisper voice input is dsh's own: in the app, macOS dictation (Fn twice) types into any field. The tunnel must stay open (until `dsh-romeo --stop`): after your computer slept, run `dsh-romeo --claude-desktop` again; when ROMEO's gateway restarted, its key changed: paste the new one. Features that need Anthropic's own servers (cloud sessions, for example) are not available in third-party mode. In a terminal, `dsh-romeo --run claude` needs no setting at all.

## Editors and other tools

```bash
dsh-romeo --serve            # the model and the tunnel, then it prints the endpoint and returns
eval "$(dsh-romeo --env)"    # the endpoint and the key in this shell
```

Then declare an OpenAI-compatible provider (Continue, Cline, Zed, Cursor, ...) with:

| | |
|---|---|
| base URL | `http://127.0.0.1:11318/v1` (Anthropic-compatible tools: `http://127.0.0.1:11318`) |
| model | `dsh-deepseek-v4.1-flash-1017-1m` |
| key | the value of `$OPENAI_API_KEY` after `eval "$(dsh-romeo --env)"` |

The tunnel stays open until `dsh-romeo --stop`. After your computer slept, run `dsh-romeo --serve` again.

## Variables

| Variable | Value |
|---|---|
| `OPENAI_BASE_URL`, `OPENAI_API_BASE`, `DSH_ROMEO_BASE_URL` | `http://127.0.0.1:11318/v1` |
| `OPENAI_API_KEY`, `ROMEO_LLM_KEY`, `ANTHROPIC_AUTH_TOKEN` | the gateway's key |
| `DSH_ROMEO_MODEL`, `ANTHROPIC_MODEL`, `ANTHROPIC_DEFAULT_{OPUS,SONNET}_MODEL` | the agent's served model, e.g. `dsh-deepseek-v4.1-flash-1017-1m` or `dsh-kimi-k3.1-pro-1m` |
| `DSH_ROMEO_SUB_MODEL`, `ANTHROPIC_DEFAULT_HAIKU_MODEL`, `ANTHROPIC_SMALL_FAST_MODEL` | the subagents' model (DeepSeek with `kimi+deepseek`, else the agent's) |
| `ANTHROPIC_BASE_URL` | `http://127.0.0.1:11318` |
| `AIDER_MODEL` | `openai/dsh-deepseek-v4.1-flash-1017-1m` |
| `OPENCODE_CONFIG` | `~/.config/dsh-romeo/opencode.json` |
| `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` | `1` |
| `CLAUDE_CODE_MAX_CONTEXT_TOKENS`, `CLAUDE_CODE_MAX_OUTPUT_TOKENS` | the model's context (1048576) and output limit, from its fiche |

## Tested

On 2026-10-25, against one model job, each client was asked to run the tests of a small project, fix its bug and run them again:

| Client | Version | Result |
|---|---|---|
| dsh | 0.2.1-rc.2 | fixed, tests pass (Web UI and headless) |
| opencode | 1.19.4 | fixed, tests pass |
| Codex CLI | 0.143.0 | fixed, tests pass (provider `romeo`, Responses API) |
| Claude Code | 2.1.197 | fixed, tests pass (10 turns, only `dsh-deepseek-v4.1-flash-1017-1m` used) |
| Aider | 0.86.2 | fixed, tests pass |
| OpenAI Python SDK | 3.37.0 | a tool call, then a streamed answer ([tests/clients/openai_sdk.py](../tests/clients/openai_sdk.py)) |

Aider on macOS 27: the scipy 1.13 it pins does not load (`__thread_bss` section). Run it with a newer one: `printf 'scipy>=1.15\n' > o.txt; dsh-romeo --run uvx --overrides o.txt --from aider-chat aider`.
