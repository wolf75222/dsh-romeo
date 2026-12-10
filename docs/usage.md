# Usage

[README](../README.md) · **Usage** · [Other clients](clients.md) · [Tuning](tuning.md) · [How it works](how-it-works.md) · [Troubleshooting](troubleshooting.md) · [Changes](changes.md) · [Development](development.md)

## Install

On your computer (macOS or Linux), once `ssh romeo` logs you into ROMEO without a password:

```bash
git clone https://github.com/wolf75222/dsh-romeo.git ~/dsh-romeo && ~/dsh-romeo/install.sh
```

`install.sh` installs dsh if it is missing (`npm install -g @deepseek-ai/dsh@next`, 0.2.2, with Node.js 24.9 or later; `@latest`, 0.2.1, with Node.js 20 to 24.8), asks which ROMEO project pays for the model jobs, links `dsh-romeo` in `~/.local/bin` and copies the models' fiches to `~/.romeollmtool/configs` on ROMEO. Run it again after `git pull`: it keeps your settings.

| Option | |
|---|---|
| `--project r123456` | the Slurm project code charged for the model jobs (asked otherwise) |
| `--host romeo` | the ssh alias of ROMEO |
| `--bin-dir DIR` | where to link `dsh-romeo` (default `~/.local/bin`) |
| `--search` | also runs SearXNG in Docker for web search (`127.0.0.1:8888`) |
| `--search-engine rustxng` | RustXNG instead of SearXNG, same address (see below) |
| `--no-plugins` | skips the optional dsh plugins below |
| `--yes` | no questions |

`install.sh` also installs a few third-party dsh plugins, **turned off**, in the dsh profiles dsh-romeo opens (`web`, and the macOS desktop app's; dsh-desktop on Linux uses `web`): turn them on or off in dsh's **Plugins** page, under *Installed plugins*. A plugin you already have is left as you set it, unless its installed version no longer fits your dsh (its declared dsh range, as dsh-sidenote's `<0.2.3`): then it moves to the plugin's latest version, on or off as it was. A pinned version that your dsh refuses also falls back to the latest one. Run `./install.sh` again after updating dsh. The list, with pinned versions read and checked on dsh 0.2.2-rc.1, is [share/plugins.txt](../share/plugins.txt):

| Plugin | |
|---|---|
| dsh-prompt-predict ([dsh-romeo's build](../share/plugins/dsh-prompt-predict) of [ferrisching's plugin](https://github.com/ferrisching/dsh-prompt-predict)) | completes your prompt as you type (grey text at the cursor after 700 ms: Tab inserts it, Esc hides it; with the session's last messages as context, or the prompt alone on a session not started yet), corrects it on right-click ("Correct the prompt": spelling, grammar, spacing; paths, code and commands kept), and suggests your next prompt after each answer; with `kimi+deepseek`, dsh-romeo points it to DeepSeek without reasoning (about 0.3 s per completion); otherwise it follows the session's model |
| [dsh-sidenote](https://github.com/g-yixuan/dsh-sidenote) | side chat: a temporary conversation seeded from the session, whose answer comes back to the main thread |
| [dsh-context](https://github.com/bowenliang123/dsh-context) | context dashboard (`/context`, right sidebar): what fills the context, how it grows over the session, cache hits and an estimated cost; in dsh's language (French, English and others). It sends none of your sessions out: it only reads its latest version on npm and a list of suggested plugins from its GitHub repository (or the gh-proxy.org mirror) |

dsh already has plan mode (`/plan`) and a background jobs panel in the session header.

No `romeo` alias yet? Add it to `~/.ssh/config`:

```
Host romeo
    HostName romeo1.univ-reims.fr
    User <your ROMEO login>
    IdentityFile ~/.ssh/<your key registered on ROMEO>
```

## Commands

| Command | |
|---|---|
| `dsh-romeo --launch` | starts the model (one job, 2 nodes, 8 GH200), waits until it answers (8 to 13 min in our tests), opens the dsh Web UI |
| `dsh-romeo` | opens the Web UI while the job runs |
| `dsh-romeo --desktop` | opens a desktop app on the ROMEO model instead of the Web UI. **macOS**: the DeepSeek Harness app; dsh-romeo writes the provider into the app's `~/.dsh/profiles/desktop/cordis.patch.yml`, keeping the settings the app saves there (theme, permissions, account...; a copy of the file before dsh-romeo's first run is in `cordis.patch.yml.before-dsh-romeo`) and restarts the app if it runs, since it reads the key at start only. **Linux**: [dsh-desktop](https://github.com/gnoooo/dsh-linux-app), a native window around dsh's Web UI, a separate install (`install.sh` does not install it): dsh-romeo writes the Web UI's overlay, clears a `ROMEO_LLM_KEY` saved in dsh's credentials, then opens `dsh-desktop --dsh <dsh> --patch <overlay> --workspace <the directory dsh-romeo was started in>` with the key in its environment and returns. `dsh-desktop` is looked up on `PATH`, then in `~/.local/bin` (`DSH_ROMEO_DESKTOP_CMD` overrides). The app is detached from the terminal: its output is in `~/.config/dsh-romeo/dsh-desktop.log`, its backend log in `~/.local/state/dsh-desktop/dsh-web.log`; if no window appears, run `dsh-desktop --check`. A missing app or graphical display is said before any job starts; the tunnel stays until `--stop`. Combines with `--launch` |
| `dsh-romeo --codex-profile` | Codex profiles on the ROMEO models beside your own Codex settings: `codex -p romeo-ergo` (see [Other clients](clients.md#codex-profiles-the-cli-and-the-codex-app)). Combines with `--launch` and `--models` |
| `dsh-romeo --codex-app on\|off` | the Codex app (in ChatGPT) on the ROMEO model (`on`: config.toml's provider and model, your earlier ones kept), or back on your own (`off`, no ROMEO needed); restart the app after each. See [Other clients](clients.md#codex-profiles-the-cli-and-the-codex-app) |
| `dsh-romeo --claude-desktop` | the model and the tunnel, then the settings to paste in Claude Desktop (Developer > Configure Third-Party Inference): its chats and Code tab on the ROMEO model; see [Other clients](clients.md#claude-desktop). Combines with `--launch` and `--models` |
| `dsh-romeo headless "run the tests and fix them"` | one task, the answer printed on stdout: for scripts |
| `dsh-romeo web --port 3000` | any dsh profile and argument pass through |
| `dsh-romeo --launch 3` | three jobs: the gateway spreads the agents over them |
| `dsh-romeo --launch --at 8:30` | the models ready at 8:30 (today, else tomorrow; also `8h30`), without staying connected: a small script on the ROMEO login node ([share/at.sh](../share/at.sh)) submits the jobs your usual loading time earlier (from `--history`, plus 2 min), so this computer may sleep meanwhile. At 8:30, `dsh-romeo` (or `--desktop`, `--run ...`) opens them as on any running job; before then it says when they will be ready. The idle stop counts from the jobs' start: planned jobs nobody uses still stop. ROMEO's queue can add a wait when it is busy (`--estimate` says how long now). `--status` shows the plan, `--stop` cancels it, a new `--at` replaces it; a fiche that already has a job by then gets none. A time less than the loading time away launches now |
| `dsh-romeo --run CMD [ARGS]` | another client instead of dsh: see [Other clients](clients.md) |
| `dsh-romeo --serve` | only the model and the tunnel, then it prints the endpoint and returns |
| `eval "$(dsh-romeo --env)"` | the endpoint and the key as variables of this shell |
| `dsh-romeo --status` | the gateway, the tunnel, and a table of the model jobs: state, nodes, time left, or Slurm's estimated start while queued |
| `dsh-romeo --estimate [--watch]` | before `--launch`: when all your models would be running if launched now (now, or tomorrow ~00:34 · in 1 h 19 min), the time that counts since dsh needs every one of them, then when dsh can use them (your own loading times, from `--history`). From Slurm itself (`sbatch --test-only` on the scripts romeollmtool would submit, with your `--models`, `--voice` and `DSH_ROMEO_TIME`; [share/estimate.sh](../share/estimate.sh)), nothing submitted. The jobs that take whole nodes are estimated together, as one job with all their nodes. When it waits, **why**: not enough free GPU nodes (and how many are down), the project's 60 GPUs shared by its members (who holds how many, and when enough comes back), other projects' jobs that go first (your fair-share), your own GPU limit. Then what starts sooner: the longest job that starts now (`DSH_ROMEO_TIME=04:30:00`), or the agent's model alone. A coming ROMEO stop (Slurm reservations of ROMEO's admins) and what fits before it; `--launch` warns of it too, and asks in a terminal. `--watch` checks every minute (`DSH_ROMEO_ESTIMATE_SECONDS`) and notifies you when everything can start now |
| `dsh-romeo --top` | live, every 2 s (`DSH_ROMEO_TOP_SECONDS`): per job, the requests being generated (one per agent at work), those waiting, output tokens/s, KV cache use, time left; the last request and the idle stop. From each job's vLLM counters ([share/top.sh](../share/top.sh)). Not in a terminal: one snapshot |
| `dsh-romeo --history [DAYS]` | the model jobs of the last 14 days (or DAYS): waited, loaded, ran, GPU hours, how each ended (stopped, idle, relayed, time limit, failed while loading...), then each model's typical wait and loading time. From Slurm's accounting and the jobs' logs ([share/history.sh](../share/history.sh)) |
| `dsh-romeo --usage` | GPU hours this month: yours, the project's (Slurm's accounting, about an hour late), a cap if Slurm has one, what the running jobs cost so far and to their end, dsh-romeo's jobs over 30 days by model; the tokens your dsh sessions used this month, priced at the providers' listed API rates: what they would have cost outside ROMEO (subagents included) |
| `dsh-romeo --clean [--yes]` | romeollmtool's job logs older than 30 days on ROMEO (`DSH_ROMEO_CLEAN_DAYS`), never a queued job's, and your ROMEO home's use; asks before deleting (`--yes`: does not ask). It keeps 30 days since `--history` and `--estimate` read the loading times in them |
| `dsh-romeo --models X --switch` | other models while the desktop app runs: the jobs (add `--launch` to start them), then the app's patch rewritten; on macOS the app reloads it by itself, new sessions use the new models, no restart (unless the key or its plugins changed). On Linux, `dsh-desktop`'s backend reads the overlay at start: press `Ctrl+Shift+R` in its window (or close it and run `dsh-romeo --desktop` again). The Web UI reads its settings at start only: restart it |
| `dsh-romeo --stop` | cancels every dsh-romeo model job (also of an earlier `--models`) and closes the tunnel |
| `dsh-romeo --doctor [--fix]` | checks this computer (Node.js, dsh, the tunnel's port), SSH, romeollmtool, the project, the fiches on ROMEO, the key and the gateway; exits 1 if a check fails; changes nothing, unless `--fix`: it repairs what it can (copies the fiches again, starts the gateway, removes a dead connection's socket or a ROMEO key saved in dsh, installs RustXNG or dsh) |
| `dsh-romeo --completion bash\|zsh` | shell completion of the options, models and dsh profiles: `eval "$(dsh-romeo --completion zsh)"` in `~/.zshrc` (`bash`: `~/.bashrc`) |
| `dsh-romeo --logs [-f]` | the last 40 lines of the agent's model job log (`-f` follows it) |
| `dsh-romeo --version`, `--help` | `-V`, `-h`: the versions of dsh-romeo, dsh, the macOS app's dsh and Node.js |
| `dsh-romeo --setup` | copies the models' fiches and the job clean-up to ROMEO again; `--launch` also does it, for the fiches it launches, when this version's differ |
| `dsh-romeo --update` | fetches dsh-romeo's repository, lists the new changes and, once you say yes, fast-forwards your clone and runs `install.sh` again (it keeps your settings); `--update --yes` does not ask. Each time dsh-romeo starts (`--launch`, `--desktop`, the Web UI...; in a terminal, 4 s of check at most, nothing when offline) it offers the update itself, no by default; `DSH_ROMEO_UPDATE_CHECK=off` turns that off |
| `dsh-romeo --models kimi ...` | the models, kept for the next runs (see below); options go in any order |
| `dsh-romeo --voice on --launch` | voice input: dsh's microphone button, transcribed by Whisper on ROMEO (see below); kept for the next runs |
| `dsh-romeo --web on` | web search through RustXNG on the ROMEO login node (see below); kept for the next runs |
| `dsh-romeo --no-open` | dsh's Web UI without opening a browser: the URL is still printed, and any browser can open it; `--open` opens it again. Kept for the next runs, `--launch` included |

`--launch [N]` (1 to 8 jobs; Kimi: 1, Ergo: 3) combines with the others, in any order with `--models`, `--voice`, `--no-open`, `--serve`, `--env` and `--desktop`: `dsh-romeo --desktop --launch`, `dsh-romeo --launch --run opencode` (before `--run`, whose arguments are the client's). While the model loads, Ctrl-C stops waiting, not the job: run `dsh-romeo` again later.

## Models

| `--models` / `DSH_ROMEO_MODELS` | Agent | Subagents | Jobs |
|---|---|---|---|
| `deepseek` (default) | DeepSeek-V4.1-Flash-1017 | the same | 2 nodes, 8 GH200 |
| `kimi` | Kimi-K3.1-Pro | the same | 8 nodes, 32 GH200: one job at most within ROMEO's 60-GPU account limit |
| `kimi+deepseek` | Kimi-K3.1-Pro | DeepSeek-V4.1-Flash-1017 | one Kimi job and one DeepSeek job (40 GPUs) |
| `ergo` | Amazon Ergo | the same | 4 nodes, 16 GH200: three jobs at most within the 60-GPU limit |
| `ergo+deepseek` | Amazon Ergo | DeepSeek-V4.1-Flash-1017 | one Ergo job and one DeepSeek job (24 GPUs) |

`--models` is remembered (in `~/.config/dsh-romeo/models`): after `dsh-romeo --models kimi+deepseek --launch`, a plain `dsh-romeo --desktop` or `dsh-romeo --status` uses the same models, until the next `--models`. `DSH_ROMEO_MODELS` set in the environment wins over it for one command.

`dsh-romeo --models kimi+deepseek --launch` submits both jobs (the DeepSeek one only if none runs) and waits until both models answer. dsh then starts on Kimi, with both models in its model list, and its `subagent` tool sends subagents to DeepSeek: the faster, cheaper model for delegated work, Kimi for the main thread. In the Web UI and the desktop app the agent may also pick Kimi for a subagent (dsh's model selection, with both models allowed: ask it, for example "start a Kimi subagent that..."); each keeps its full 1M context. A subagent can start its own subagents up to dsh's subagent depth (2 in the Web and desktop profiles), so a Kimi agent can run Kimi subagents that each hand work to DeepSeek. The agent is told all this in its system prompt (dsh's `personaSuffix`), so it knows it can pick Kimi or DeepSeek; in `headless`, where dsh offers no choice, it is told its subagents run on DeepSeek. The choice is recorded when a session starts: open a new session after changing `--models`. The subagent list shows each subagent's model after its name ("Fix the parser · DeepSeek", "Review the design · Kimi"), nested ones included. Kimi serves 6 to 8 agents at once well, subagents included. `subagent_fork` children keep Kimi, since they continue the agent's own conversation. DeepSeek also writes the session titles and, when you turn it on, dsh-prompt-predict's suggestions (without reasoning), so this side work never waits for Kimi. With `deepseek` or `kimi` alone, all of it follows the session's model; a model you pick yourself in dsh-prompt-predict's settings wins.

dsh's MCP client has no server by default: add one in your own dsh patch, as its README shows. `--status` and `--stop` cover the jobs of both models. With `--run`, Claude Code's small model (`ANTHROPIC_DEFAULT_HAIKU_MODEL`) and opencode's `small_model` go to DeepSeek; `--env` adds `DSH_ROMEO_SUB_MODEL`.

The Kimi weights and its vLLM engine live on project `r260105`'s storage (see [Tuning](tuning.md#kimi-k31-pro)): its fiche works for that project's members. So do Amazon Ergo's (see [Tuning](tuning.md#amazon-ergo)). `ergo+deepseek` works as `kimi+deepseek` above, with Ergo in Kimi's place.

Amazon Ergo (Amazon-FMR, 1 December 2026) is a 1.1T-parameter MoE model built for coding agents, with a 1M context and 128K tokens of output. It always reasons (dsh's effort setting changes nothing) and reads no images. So, by default (`--vision auto`), dsh-romeo launches beside it a small vision model, Qwen3-VL-32B (FP8, 1 GPU, a 4th job), and a bridge on the ROMEO login node, in front of the gateway: each image of a request for Ergo is described by Qwen3-VL (every text verbatim, code and errors included, then the layout and states), and Ergo receives the description in its place. It works for every client: a screenshot pasted in dsh, an image the agent opens with its file tools, Claude Code, Claude Desktop, opencode. Each image is described once (7 s typically, 15 s for a screen of dense code), then reused in the following turns. dsh does not wait for the vision model: until it answers, an image reaches Ergo as a short note saying it is loading. `--vision off` (remembered) launches none of it, and Ergo is then declared text only, so dsh offers no attachment on it. The vision job and the bridge are stopped by `--stop`, and by the idle stop with the other jobs.

## Images

DeepSeek and Kimi read images (their vision encoder is served); Ergo has its images described by Qwen3-VL (see [Models](#models)): paste a screenshot or attach a picture in dsh, or send `image_url` parts to the endpoint from another client. dsh-romeo declares `input: [text, image]` for each model in dsh's provider, so dsh offers the attachment. Tested on ROMEO on each production fiche: the number in a test image read correctly, at the same speed and with about the same KV cache as text only.

## Voice input

`dsh-romeo --voice on --launch` adds a third job, Whisper large-v3-turbo on 1 GPU (fiche `dsh-whisper-large-v3-turbo`, French and 98 other languages), and turns on the microphone button of dsh's input box: record, release, and the transcript lands in the box (nothing is sent by itself). dsh's own voice plugin recognizes speech on your computer with SenseVoice, which does not know French; dsh-romeo keeps its button and replaces the recognizer by Whisper on ROMEO ([share/speech-whisper-romeo.mjs](../share/speech-whisper-romeo.mjs)). Recordings go straight to the Whisper job through a second forward of the same SSH connection (`127.0.0.1:11319`, `DSH_ROMEO_VOICE_PORT`), with the job's own key: romeollmtool's gateway cannot relay audio uploads (its `python-multipart` is missing). Measured: 8 s of French speech transcribed in 0.2 s, the language given or detected. dsh does not wait for Whisper: the button works once its job is up (under 4 minutes; the first start downloads 1.6 GB into the Hugging Face cache of your ROMEO home). If the job only starts after dsh, a watcher left in the background opens the tunnel and writes the job's key (`~/.config/dsh-romeo/whisper.key`, read at each recording) once it runs: no need to restart dsh. `--voice off` removes it; `--status` and `--stop` cover its job.

## Where the agents work

On your computer: only the model runs on ROMEO. In the Web UI, a session works in the workspace chosen above the message box: on first use dsh creates `~/Documents/deepseek-harness/default-workspace`; add your project folder with the button next to *Workspaces*. `dsh-romeo headless` and the other clients work in the current folder.

## Jobs on ROMEO

`install.sh` links the `romeo` skill ([share/skills/romeo](../share/skills/romeo/SKILL.md)) into `~/.agents/skills`, where dsh finds it, as do the other clients that read that folder. With it the agent submits and follows Slurm jobs on `x64cpu` or `armgpu`, loads Spack software (compilers, CUDA, MPI, Python, PyTorch), checks quotas and copies files to and from ROMEO, over the same SSH connection as the tunnel, charged to `ROMEO_PROJECT`. It asks before jobs larger than one node, 4 GPUs or 4 hours, and never cancels a job it did not submit, such as the model's own. Load it with `/romeo`, or let the agent pick it when a task mentions ROMEO, Slurm or GPUs.

The skill holds what ROMEO's documentation says (each page is linked from it), checked against the cluster on 2026-10-29: hardware, partitions and limits, job templates, installed software, storage, ROMEO's own tools in `/apps/romeotools`, and a troubleshooting table.

It also works for an agent running on ROMEO itself (on a login node, the commands run locally instead of over SSH). There, link it by hand:

```bash
git clone https://github.com/wolf75222/dsh-romeo.git ~/dsh-romeo
mkdir -p ~/.agents/skills && ln -s ~/dsh-romeo/share/skills/romeo ~/.agents/skills/romeo
```

For Claude Code, link the same folder into `~/.claude/skills/romeo`.

## Web search

`dsh-romeo --web on` (remembered, like `--voice`): dsh's `web_search` tool searches through [RustXNG](https://github.com/sahenjp/RustXNG) on the ROMEO login node, nothing to install on your computer. The first start downloads RustXNG's static binary (0.28.0, 32 MB, its SHA-256 pinned in dsh-romeo and checked) into `~/.dsh-romeo/rustxng` on ROMEO. Each search runs it over dsh-romeo's SSH connection (`rustxng mcp`, on stdin and stdout): no port is opened on the login node, which other ROMEO users share, and the queries leave from ROMEO with RustXNG's `standard` profile (engines that allow automated use). About 1 s per search, 10 results. Pages are read from your computer, as before. `--web off` turns it off; `--status` and `--doctor` show it. Searches from ROMEO share the university's address with every ROMEO user: an engine may answer with fewer results some days.

On your computer instead, with Docker:

`install.sh --search` runs [SearXNG](https://docs.searxng.org/) in Docker on `127.0.0.1:8888` (container `dsh-romeo-searxng`, settings in `~/.config/dsh-romeo/searxng`) and sets `DSH_ROMEO_SEARXNG_URL`: dsh's `web_search` tool then searches through it. Any SearXNG with the JSON format enabled works.

`install.sh --search-engine rustxng` runs [RustXNG](https://github.com/sahenjp/RustXNG) instead (container `dsh-romeo-rustxng`, image pinned to 0.28.0 by its digest), a rewrite of SearXNG in Rust with the same JSON API: no change on dsh's side. Measured on ROMEO (2026-11-06, 20 coding queries): about as relevant as SearXNG (better on library docs, worse on GitHub issues), a fifth of its memory (68 MB at peak), instant repeated queries from its cache. It is three weeks old and AGPL-3.0; never switch it to its `full` profile, which queries engines whose terms forbid automated access. `--search-engine searxng` (or `--search`) goes back to SearXNG.

## Settings

`install.sh` writes most of them to `~/.config/dsh-romeo/config`; a variable set in the environment wins. `--models`, `--voice`, `--vision`, `--web` and `--no-open` are remembered in `~/.config/dsh-romeo/models`, `voice`, `vision`, `web` and `no-open`. Rarely needed: `DSH_ROMEO_POLL` (seconds between checks while a model loads, or while the voice watcher waits for the Whisper job), `DSH_ROMEO_NOTIFY=off` (no bell or desktop notification when a model is ready after a wait of `DSH_ROMEO_NOTIFY_AFTER`, 60 s), `NO_COLOR` (no colors), `DSH_ROMEO_SOCKET` (the SSH control socket), `DSH_ROMEO_DSH`, `DSH_ROMEO_DESKTOP_APP`, `DSH_ROMEO_DESKTOP_DSH` (which dsh and app to use), `DSH_ROMEO_DESKTOP_CMD` (Linux: which `dsh-desktop`), `DSH_ROMEO_CONFIG_DIR`, `ROMEOLLMTOOL`.

| Variable | Default | |
|---|---|---|
| `ROMEO_PROJECT` | asked | Slurm project code charged for the model jobs |
| `ROMEO_SSH_HOST` | `romeo` | ssh alias of a ROMEO login node |
| `DSH_ROMEO_MODELS` | `deepseek` | `deepseek`, `kimi`, `ergo`, `kimi+deepseek` or `ergo+deepseek` (see [Models](#models)); the last `--models` wins over the config file |
| `DSH_ROMEO_VOICE` | `off` | `on`: voice input with Whisper on ROMEO (see [Voice input](#voice-input)); the last `--voice` wins over the config file |
| `DSH_ROMEO_NO_OPEN` | `off` | `on`: dsh's Web UI opens no browser (see [Commands](#commands)); the last `--no-open` or `--open` wins over the config file |
| `DSH_ROMEO_VOICE_PORT` | `11319` | local port of the tunnel to the Whisper job |
| `DSH_ROMEO_VISION` | `auto` | `auto`: a model that reads no images (Ergo) gets them described by Qwen3-VL-32B on ROMEO; `off`. The last `--vision` wins over the config file |
| `DSH_ROMEO_VISION_PORT` | `11321` | port of the vision bridge on the login node |
| `DSH_ROMEO_CLAUDE_MCP` | `no` | `--claude-desktop --web on`: add the `romeo-web` MCP server (web search) to Claude Desktop's and Claude Code's configs: `ask` (in a terminal), `yes`, `no` |
| `DSH_ROMEO_FICHE` | empty | a `romeollmtool` fiche of your own for the agent's model, e.g. `deepseek-v4.1-flash-vllm`, ROMEO's validated one (1 node, 262K context, longer to load) |
| `DSH_ROMEO_TIME` | `08:00:00` | duration of a model job (24 h at most) |
| `DSH_ROMEO_EFFORT` | `max` | default reasoning effort: `off`, `low`, `high`, `max` |
| `DSH_ROMEO_PORT` | `11318` | local port of the tunnel |
| `DSH_ROMEO_SEARXNG_URL` | empty | SearXNG for web search, e.g. `http://127.0.0.1:8888` |
| `DSH_ROMEO_GATEWAY` | `fast` | `fast`: dsh-romeo's patched gateway, romeollmtool's own when it cannot start (see [Tuning](tuning.md#the-fast-gateway)); `standard`: romeollmtool's own only |
| `DSH_ROMEO_DESKTOP_CMD` | empty | Linux: the `dsh-desktop` command `--desktop` opens (default: `dsh-desktop` on `PATH`, then `~/.local/bin/dsh-desktop`); one path or name, no arguments |
| `DSH_ROMEO_FAST_PORT`, `DSH_ROMEO_FAST_PROCS` | `11320`, `4` | its port on the login node and its processes |
| `DSH_ROMEO_PRICE_DEEPSEEK` | `0.30/1.20/0.006/0` | `--usage`: DeepSeek-V4.1-Flash-1017's API price, USD per million tokens: input/output/cache read/cache write |
| `DSH_ROMEO_PRICE_KIMI` | `2/10/0.2/0` | the same for Kimi-K3.1-Pro |
| `DSH_ROMEO_PRICE_ERGO` | `1/3/0.03/0` | the same for Amazon Ergo (Amazon Bedrock's price) |

## Cost

A model job uses the GPU hours of your project for as long as it runs, even when no agent works: `dsh-romeo --stop` when you are done. A watcher on the ROMEO login node, started with the jobs ([share/watch.sh](../share/watch.sh)), stops them after 60 minutes without a request through the gateway (`DSH_ROMEO_IDLE_STOP`, `off`), and `--status` and `--history` say so. While you use them, it also starts the next job of a model 40 minutes before one ends (`DSH_ROMEO_RELAY=off`, `DSH_ROMEO_RELAY_BEFORE`): the gateway sends requests to it once it answers, and a long session is not cut. Not when your GPU limit would be passed (a Kimi job is 32 of 60 GPUs: no relay for Kimi; dsh's badge says so).

`--usage` also prices the tokens your dsh sessions used this month at the providers' listed API rates (dsh's model catalog, checked 2026-11-15): DeepSeek-V4.1-Flash-1017 at $0.30 per million input tokens and $1.20 per million output tokens, Kimi-K3.1-Pro at $2 and $10. It is a reminder of what the same work would have cost with a paid API subscription instead of ROMEO's GPUs, not a bill. The counts come from dsh's own session records (`~/.dsh/storages/session_projcache`, or `$DSH_HOME` when set), subagents included, so sessions from other clients (`--run opencode`, `--serve`, your editor) or on another provider are not counted; a session that spans two months counts whole in the month of its last prompt, and a session that switched models is priced at its last one. DeepSeek's listed rate is its off-peak one (its peak hours bill twice that), and the cache buckets are priced at their own rates when a gateway reports them. `DSH_ROMEO_PRICE_DEEPSEEK` and `DSH_ROMEO_PRICE_KIMI` change the rates (`input/output/cacheRead/cacheWrite`, USD per million tokens).

In dsh, a badge beside the input box (the dsh-romeo-status plugin, installed on) says what needs you: a model loading or waiting for GPUs, a job ending in under 30 minutes and whether the next one is coming, a job gone, the idle stop within 10 minutes. It asks ROMEO at most every 20 s, over dsh-romeo's own SSH connection. It ends anyway after `DSH_ROMEO_TIME`. `romeollmtool`'s gateway stops by itself 24 hours after the last `dsh-romeo`, and cancels your model jobs then.
