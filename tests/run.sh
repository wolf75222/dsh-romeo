#!/usr/bin/env bash
# Offline tests of bin/dsh-romeo against a fake ROMEO (tests/fake-romeo): fake ssh, romeollmtool,
# squeue and gateway, and a fake dsh that records how it was started. No network, no GPU.
#
#   tests/run.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(dirname "$HERE")
FAKE=$HERE/fake-romeo/bin
T=$(mktemp -d "${TMPDIR:-/tmp}/dsh-romeo-test.XXXXXX")
REAL_DSH=$(command -v dsh || true)   # before the fake dsh comes first in PATH
PORT=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')

export FAKE_ROMEO_STATE=$T/state FAKE_ROMEO_HOME=$T/romeo-home FAKE_GATEWAY_PORT=$PORT FAKE_LOAD_SECONDS=2
export PATH=$FAKE:$PATH ROMEOLLMTOOL=$FAKE/romeollmtool DSH_ROMEO_DSH=$FAKE/dsh DSH_ROMEO_POLL=1
export DSH_ROMEO_CONFIG_DIR=$T/config DSH_ROMEO_SOCKET=$T/ctl DSH_ROMEO_PORT=$PORT
export ROMEO_SSH_HOST=romeo ROMEO_PROJECT=r000000
# The fast gateway's start.sh must not find romeollmtool's real Python, even on a ROMEO login node.
export ROMEOLLMTOOL_PYTHON=$T/no-such-python
unset DSH_ROMEO_FICHE DSH_ROMEO_SEARXNG_URL DSH_ROMEO_EFFORT DSH_ROMEO_TIME
# The watcher (share/watch.sh) is tested on its own below: the starts of the other tests run none.
export DSH_ROMEO_IDLE_STOP=off DSH_ROMEO_RELAY=off DSH_ROMEO_WATCH_SECONDS=1 DSH_ROMEO_TOP_SECONDS=1
export DSH_ROMEO_AT_SECONDS=1   # a planned launch (share/at.sh) checks every second for --stop
# Never the real Claude Desktop or Claude Code configs.
export DSH_ROMEO_CLAUDE_DESKTOP_CONFIG=$T/claude-desktop-unused.json DSH_ROMEO_CLAUDE_BIN='' DSH_ROMEO_CLAUDE_MCP=no
export DSH_ROMEO_CODEX_HOME=$T/codex-home   # never the real ~/.codex
mkdir -p "$FAKE_ROMEO_STATE" "$FAKE_ROMEO_HOME"

python3 "$FAKE/gateway.py" "$PORT" &
gateway=$!
trap 'kill $gateway 2>/dev/null; rm -rf "$T"' EXIT
for _ in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$PORT/" && break; sleep 0.1; done

pass=0 fail=0
check() {  # check "name" condition...
  local name=$1; shift
  if "$@"; then pass=$((pass + 1)); printf '  ok    %s\n' "$name"
  else fail=$((fail + 1)); printf '  FAIL  %s\n' "$name"; printf '%s\n' "$out" | sed 's/^/        | /'; fi
}
has() { grep -q -- "$1" <<<"$out"; }
lacks() { ! grep -q -- "$1" <<<"$out"; }
run() { out=$("$ROOT/bin/dsh-romeo" "$@" 2>&1); code=$?; }
# answer TEXT CMD...: CMD in a pseudo-terminal; TEXT is typed once it asks "Install it now?" (not
# after a fixed delay: a slow machine asks later). Prints what CMD wrote; gives up after 120 s.
answer() {
  python3 - "$@" <<'EOF'
import os, pty, select, sys, time
text, cmd = sys.argv[1].encode() + b"\n", sys.argv[2:]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(cmd[0], cmd)
out, sent, end = b"", False, time.time() + 120
while time.time() < end:
    if not select.select([fd], [], [], 1)[0]:
        continue
    try:
        data = os.read(fd, 4096)
    except OSError:
        break
    if not data:
        break
    out += data
    if not sent and b"Install it now?" in out:
        os.write(fd, text)
        sent = True
else:
    os.kill(pid, 9)
os.waitpid(pid, 0)
sys.stdout.write(out.decode(errors="replace"))
EOF
}

echo "dsh-romeo offline tests"

run --completion bash
check "--completion bash: completes the models" bash -c "eval \"\$1\"; COMP_WORDS=(dsh-romeo --models k); COMP_CWORD=2; _dsh_romeo; [ \"\${COMPREPLY[*]}\" = 'kimi kimi+deepseek' ]" _ "$out"
run --completion fish
check "--completion fish: refused" has "takes bash or zsh"
run --version
check "--version" has "dsh-romeo 0."

run --status
check "status: gateway stopped, no job, tunnel closed" has "gateway  *stopped"
check "status: no model job" has "DeepSeek-V4.1-Flash-1017  *-  *no job"

# --estimate: when everything would run if launched now (sbatch --test-only on romeollmtool's dry run).
run --estimate
check "--estimate: one model, its start" has "model running  *now"
check "--estimate: then it loads" has "ready in dsh  *~[0-9:]* · in [89] min (DeepSeek-V4.1-Flash-1017 loads in ~8 min, measured on ROMEO)"
check "--estimate: the model's row" has "DeepSeek-V4.1-Flash-1017  *now  *8 GPUs on 2 nodes"
check "--estimate: free GPU nodes" has "ROMEO  *9 of 15 GPU nodes free  *4 busy, 2 down or drained"
check "--estimate: your GPUs" has "your GPUs  *0 of 60 in use"
check "--estimate: nothing submitted" bash -c "! grep -q . '$FAKE_ROMEO_STATE/jobs' 2>/dev/null"
FAKE_ETA=4000 run --estimate
check "--estimate: a later start, with the wait" has "model running  .*~[0-9:]* · in 1 h 6 min"
DSH_ROMEO_MODELS=kimi+deepseek DSH_ROMEO_VOICE=on run --estimate
check "--estimate: all together, the latest start" has "all 3 models running  .*~[0-9:]* · in 2 h 0 min"
check "--estimate: why, in words" has "why it waits  *· not enough free GPU nodes: these models need 10 together, 9 are free"
check "--estimate: Kimi's loading" has "(Kimi-K3.1-Pro loads in ~14 min, measured on ROMEO)"
check "--estimate: each alone" has "Kimi-K3.1-Pro  *now  *32 GPUs on 8 nodes"
check "--estimate: Whisper, 1 GPU" has "Whisper-large-v3-turbo  *now  *1 GPU$"
DSH_ROMEO_MODELS=kimi+deepseek FAKE_IDLE=12 run --estimate
check "--estimate: together within the free nodes, now" has "all 2 models running  *now"
check "--estimate: no why when they fit" lacks "together they need"
DSH_ROMEO_MODELS=kimi+deepseek FAKE_GPU_LIMIT=36 run --estimate
check "--estimate: over the GPU limit" has "DeepSeek-V4.1-Flash-1017  *over your GPU limit  *8 GPUs on 2 nodes: your jobs already hold 32 of 36"
check "--estimate: over the limit, no time given" has "all 2 models running  *unknown: over your limit of 36 GPUs"
FAKE_SBATCH_ERROR="Invalid account or account/partition combination specified" run --estimate
check "--estimate: Slurm's refusal shown" has "DeepSeek-V4.1-Flash-1017  *unknown  *sbatch: error: Invalid account"
echo "900500 dsh-deepseek-v4.1-flash-1017-1m 0" >"$FAKE_ROMEO_STATE/jobs"; echo dsh-deepseek-v4.1-flash-1017-1m >"$FAKE_ROMEO_STATE/pending"
FAKE_START=2099-01-02T03:04:05 run --estimate
check "--estimate: a queued job, its own estimate" has "DeepSeek-V4.1-Flash-1017  *queued  *job 900500 pending, starts ~01-02 03:04 (no free GPU nodes yet)"
check "--estimate: a queued job, the headline" has "model running  *01-02 ~03:04 · in [0-9]* days"
check "--estimate: your GPUs counted" has "your GPUs  *8 of 60 in use"
check "--estimate: nothing to launch" lacks "dsh-romeo --launch   start them"
rm -f "$FAKE_ROMEO_STATE/jobs" "$FAKE_ROMEO_STATE/pending"
run --eta
check "--eta: the same as --estimate" has "model running  *now"
run --launch --estimate
check "--launch --estimate: refused" has "--launch and --estimate do not combine"

run
check "start before --setup: fiche missing" has "next: dsh-romeo --setup"
check "start before --setup: exit 1" test "$code" = 1
check "start starts the gateway" test -e "$FAKE_ROMEO_STATE/gateway"

run --setup
check "--setup copies the fiche" test -f "$FAKE_ROMEO_HOME/.romeollmtool/configs/dsh-deepseek-v4.1-flash-1017-1m.yaml"
check "--setup installs the job clean-up" test -f "$FAKE_ROMEO_HOME/.dsh-romeo/prestart/sitecustomize.py"
check "job clean-up: imports cleanly, once per job" bash -c "d=\$(mktemp -d); touch \$d/w; SLURM_JOB_ID=t\$\$ DSH_ROMEO_EVICT=\$d:/nonexistent PYTHONPATH='$ROOT/share/prestart' python3 -c 'import sitecustomize' && ls /tmp/dsh-romeo-prestart-\$(id -u)-t\$\$ >/dev/null && rm -rf \$d /tmp/dsh-romeo-prestart-\$(id -u)-t\$\$"
check "--setup: the login in the Humming cache path" grep -q "HUMMING_CACHE_DIR: \"/tmp/humming-demo/cache\"" "$FAKE_ROMEO_HOME/.romeollmtool/configs/dsh-deepseek-v4.1-flash-1017-1m.yaml"
check "--setup: no placeholder left" bash -c "! grep -rq __USER__ '$FAKE_ROMEO_HOME/.romeollmtool/configs'"
# A last job that failed: --status and a start say why, from sacct and the end of its log.
mkdir -p "$FAKE_ROMEO_HOME/.romeollmtool/logs"
echo "romeollmtool-dsh-deepseek-v4.1-flash-1017-1m 900099|FAILED|2026-11-06T14:26:49|romeo-a[031-032]|1:0" >"$FAKE_ROMEO_STATE/sacct"
printf '%s\n' "ValueError: Free memory on device cuda:0 (73.82/95.0 GiB) on startup is less than desired" >"$FAKE_ROMEO_HOME/.romeollmtool/logs/slurm-900099.err"
run --status
check "status: a failed last job and why" has "failed .*14:26: a GPU had only 73.82/95.0 GiB free at start"
run headless x
check "start after a failed job: says why" has "no model job on ROMEO (dsh-deepseek-v4.1-flash-1017-1m): a GPU had only 73.82/95.0 GiB free"
check "start after a failed job: what to type" has "next: dsh-romeo --launch   (another node"
echo "romeollmtool-dsh-deepseek-v4.1-flash-1017-1m 900099|TIMEOUT|2026-11-06T14:26:49|romeo-a031|0:0" >"$FAKE_ROMEO_STATE/sacct"
: >"$FAKE_ROMEO_HOME/.romeollmtool/logs/slurm-900099.err"
run headless x
check "start after a timed-out job: says so" has "it reached its time limit"
echo "romeollmtool-dsh-deepseek-v4.1-flash-1017-1m 900099|CANCELLED by 0|2026-11-06T12:48:01|romeo-a031|0:0" >"$FAKE_ROMEO_STATE/sacct"
printf '%s\n' "INFO Free memory on device cuda:0 (91.3/95.0 GiB) on startup. Desired GPU memory utilization is (0.88, 83.6 GiB)" >"$FAKE_ROMEO_HOME/.romeollmtool/logs/slurm-900099.err"
run --status
check "status: a stopped job with vLLM's memory info line is not a failure" lacks "failed"
rm -f "$FAKE_ROMEO_STATE/gateway"   # the gateway stopped at the end of its lifetime
run --status
check "status: a cancelled last job, the gateway stopped" has "last one: it was cancelled at 12:48: romeollmtool's gateway stopped"
rm -f "$FAKE_ROMEO_STATE/sacct"

run
check "start without a job: says --launch" has "next: dsh-romeo --launch"
check "start without a job: exit 1" test "$code" = 1

ROMEO_PROJECT='' run --launch
check "--launch without a project: says so" has "no project code"

run --launch 9
check "--launch 9: refused" has "--launch takes 1 to 8 jobs"

DSH_ROMEO_TIME=8h run --launch
check "--launch: DSH_ROMEO_TIME not HH:MM:SS, refused" has "DSH_ROMEO_TIME: HH:MM:SS up to 24:00:00, not '8h'"
DSH_ROMEO_TIME=25:00:00 run --launch
check "--launch: DSH_ROMEO_TIME over 24 h, refused" has "not '25:00:00'"
check "--launch: refused time submits nothing" bash -c "! grep -q . '$FAKE_ROMEO_STATE/jobs' 2>/dev/null"
fiche=$FAKE_ROMEO_HOME/.romeollmtool/configs/dsh-deepseek-v4.1-flash-1017-1m.yaml
echo "# an older version" >>"$fiche"
DSH_ROMEO_TIME=bad run --launch
check "--launch: an outdated fiche on ROMEO is updated" has "updated on ROMEO .*dsh-deepseek-v4.1-flash-1017-1m"
check "--launch: the fiche is this version's again" bash -c "! grep -q 'an older version' '$fiche'"
DSH_ROMEO_TIME=bad run --launch
check "--launch: an up-to-date fiche is left alone" lacks "updated on ROMEO"
# A fiche whose weights this login cannot read (Kimi's, for a login outside project r260105).
mkdir -p "$T/proj/r9/w" "$T/missing"
sed "s|^  model: .*|  model: \"$T/proj/r9/w\"|" "$fiche" >"$FAKE_ROMEO_HOME/.romeollmtool/configs/my-locked.yaml"
sed "s|^  model: .*|  model: \"$T/missing/w\"|" "$fiche" >"$FAKE_ROMEO_HOME/.romeollmtool/configs/my-gone.yaml"
chmod 000 "$T/proj/r9"
DSH_ROMEO_FICHE=my-locked run --launch
chmod 755 "$T/proj/r9"
check "--launch: unreadable weights, said before any job" has "cannot read the weights of DeepSeek-V4.1-Flash-1017 ($T/proj/r9/w)"
check "--launch: unreadable weights, what to type" has "next: dsh-romeo --models deepseek --launch"
check "--launch: unreadable weights, no job" bash -c "! grep -q . '$FAKE_ROMEO_STATE/jobs' 2>/dev/null"
chmod 000 "$T/proj/r9"
DSH_ROMEO_FICHE=my-locked run --doctor
chmod 755 "$T/proj/r9"
check "--doctor: unreadable weights, a failed row" has "weights .*failed .*your login cannot read $T/proj/r9/w"
DSH_ROMEO_FICHE=my-gone run --launch
check "--launch: missing weights, said" has "weights are not on ROMEO at $T/missing/w"
rm -f "$FAKE_ROMEO_HOME/.romeollmtool/configs/my-locked.yaml" "$FAKE_ROMEO_HOME/.romeollmtool/configs/my-gone.yaml"

run --launch
check "--launch: job submitted" has "model job 900001 submitted"
check "--launch: waits, then ready" has "ready"
check "ready: the gateway's URL" has "gateway  http://romeo1.example:$FAKE_GATEWAY_PORT/v1"
check "ready: the local URL" has "local    http://127.0.0.1:$PORT/v1"
check "--launch: dsh web with the overlay" grep -q "args: web --patch $DSH_ROMEO_CONFIG_DIR/dsh.patch.yml" "$FAKE_ROMEO_STATE/dsh-call"
check "--launch: dsh gets the gateway key" grep -q "key: test-key" "$FAKE_ROMEO_STATE/dsh-call"
overlay=$DSH_ROMEO_CONFIG_DIR/dsh.patch.yml
check "overlay: served model of the fiche" grep -q "model: dsh-deepseek-v4.1-flash-1017-1m" "$overlay"
check "overlay: 1M context from the fiche" grep -q "contextWindow: 1048576" "$overlay"
check "overlay: output limit from the fiche" grep -q "maxTokens: 262144" "$overlay"
check "overlay: tunnel port" grep -q "baseURL: http://127.0.0.1:$PORT/v1" "$overlay"
check "overlay: no key written" bash -c "! grep -q test-key '$overlay'"
check "overlay: no web search by default" bash -c "! grep -q searxng '$overlay'"

run headless "fix the tests"
check "job running: straight to dsh" lacks submitted
check "headless and its task pass through" grep -q "args: headless --patch .* fix the tests" "$FAKE_ROMEO_STATE/dsh-call"

# --no-open: dsh's Web UI without a browser, remembered (--open: with it again).
run --no-open web
check "--no-open: dsh web gets it" grep -q "args: web --patch .* --no-open" "$FAKE_ROMEO_STATE/dsh-call"
check "--no-open: remembered" grep -qx on "$DSH_ROMEO_CONFIG_DIR/no-open"
run --no-open --status
check "--status: says the remembered --no-open" has "--no-open on"
run headless x
check "--no-open: another profile gets none" bash -c "! grep -q -- '--no-open' '$FAKE_ROMEO_STATE/dsh-call'"
run --open web
check "--open: dsh web without the flag" bash -c "! grep -q -- '--no-open' '$FAKE_ROMEO_STATE/dsh-call'"
check "--open: remembered" grep -qx off "$DSH_ROMEO_CONFIG_DIR/no-open"
out=$(DSH_ROMEO_NO_OPEN=on "$ROOT/bin/dsh-romeo" web 2>&1)
check "--no-open: the environment wins for one run" grep -q "args: web --patch .* --no-open" "$FAKE_ROMEO_STATE/dsh-call"
check "--no-open: the environment writes nothing" grep -qx off "$DSH_ROMEO_CONFIG_DIR/no-open"

DSH_ROMEO_SEARXNG_URL=http://127.0.0.1:8888 run
check "overlay: SearXNG when configured" grep -q "baseURL: 'http://127.0.0.1:8888'" "$overlay"
check "overlay: SearXNG plugin path" grep -q "name: $ROOT/share/web-search-searxng.mjs" "$overlay"

# Other clients: the endpoint as variables, a summary, any program, codex's flags.
env_out=$("$ROOT/bin/dsh-romeo" --env 2>/dev/null)
out=$env_out
check "--env: base URL" has "export OPENAI_BASE_URL=http://127.0.0.1:$PORT/v1"
check "--env: key" has "export OPENAI_API_KEY=test-key"
check "--env: Anthropic endpoint" has "export ANTHROPIC_BASE_URL=http://127.0.0.1:$PORT"
check "--env: model" has "export DSH_ROMEO_MODEL=dsh-deepseek-v4.1-flash-1017-1m"
only_exports() { ! grep -v '^export ' <<<"$env_out" | grep -q .; }
check "--env: stdout holds only exports" only_exports
evals() { (eval "$env_out" && [ "$OPENAI_API_KEY" = test-key ]); }
check "--env: eval works" evals

out=$("$ROOT/bin/dsh-romeo" --serve 2>/dev/null)
check "--serve: base URL" has "base URL   http://127.0.0.1:$PORT/v1"
check "--serve: model" has "model      dsh-deepseek-v4.1-flash-1017-1m"
check "--serve: no key printed" lacks test-key

run --run env
check "--run: OpenAI variables" has "OPENAI_API_BASE=http://127.0.0.1:$PORT/v1"
check "--run: aider model" has "AIDER_MODEL=openai/dsh-deepseek-v4.1-flash-1017-1m"
check "--run: opencode config" has "OPENCODE_CONFIG=$DSH_ROMEO_CONFIG_DIR/opencode.json"
oc=$DSH_ROMEO_CONFIG_DIR/opencode.json
check "opencode.json: valid JSON" python3 -c "import json, sys; json.load(open(sys.argv[1]))" "$oc"
check "opencode.json: default model" grep -q '"model": "romeo/dsh-deepseek-v4.1-flash-1017-1m"' "$oc"
check "opencode.json: key from the environment" grep -q '{env:ROMEO_LLM_KEY}' "$oc"
check "opencode.json: DeepSeek takes images" python3 -c "import json, sys; m = json.load(open(sys.argv[1]))['provider']['romeo']['models']['dsh-deepseek-v4.1-flash-1017-1m']; sys.exit(0 if m['attachment'] and 'image' in m['modalities']['input'] else 1)" "$oc"
check "opencode.json: no key written" bash -c "! grep -q test-key '$oc'"
# opencode 2 uses its background service, started without OPENCODE_CONFIG: --run adds --standalone.
OCB=$T/oc-bin; mkdir -p "$OCB"
cat >"$OCB/opencode" <<'SH'
#!/bin/bash
[ "${1:-}" = --version ] && { echo "opencode v${FAKE_OC_VERSION:-2.2.7}"; exit 0; }
echo "oc-args:[$*]"
SH
chmod +x "$OCB/opencode"
oc_run() { out=$(PATH="$OCB:$PATH" FAKE_OC_VERSION=$1 "$ROOT/bin/dsh-romeo" --run "$OCB/opencode" "${@:2}" 2>&1); }
oc_run 2.2.7; check "--run opencode 2: the TUI on a private server" has "oc-args:\[--standalone\]"
oc_run 2.2.7 run hi; check "--run opencode 2 run: --standalone after the subcommand" has "oc-args:\[run --standalone hi\]"
oc_run 2.2.7 models; check "--run opencode 2 models: --standalone" has "oc-args:\[models --standalone\]"
oc_run 2.2.7 upgrade; check "--run opencode 2 upgrade: left as is" has "oc-args:\[upgrade\]"
oc_run 2.2.7 --server http://x; check "--run opencode 2 --server: left as is" has "oc-args:\[--server http://x\]"
oc_run 1.19.5; check "--run opencode 1: no --standalone" has "oc-args:\[\]"

run --run codex exec "hello"
check "--run codex: provider" grep -q "arg: model_provider=romeo" "$FAKE_ROMEO_STATE/codex-call"
check "--run codex: Responses API" grep -q 'wire_api = "responses"' "$FAKE_ROMEO_STATE/codex-call"
check "--run codex: the model's real window" grep -q "arg: model_context_window=1048576" "$FAKE_ROMEO_STATE/codex-call"
check "--run codex: its own arguments follow" grep -q "arg: hello" "$FAKE_ROMEO_STATE/codex-call"
check "--run codex: key in its environment" grep -q "ROMEO_LLM_KEY=test-key" "$FAKE_ROMEO_STATE/codex-call"

run --run
check "--run without a command: says so" has "--run needs a command"

rm -rf "$FAKE_ROMEO_HOME/.dsh-romeo/gateway"
out=$(env -u DSH_ROMEO_GATEWAY "$ROOT/bin/dsh-romeo" headless "fast" 2>&1)
check "fast gateway: the default" test -x "$FAKE_ROMEO_HOME/.dsh-romeo/gateway/start.sh"
DSH_ROMEO_GATEWAY=standard run headless "standard"
check "DSH_ROMEO_GATEWAY=standard: no fast gateway tried" lacks "fast gateway"
DSH_ROMEO_GATEWAY=fast run headless "fast"
check "fast gateway: files copied to ROMEO" test -x "$FAKE_ROMEO_HOME/.dsh-romeo/gateway/start.sh"
check "fast gateway: falls back when it cannot start" has "fast gateway unavailable"
check "fast gateway: dsh still starts" grep -q "args: headless --patch .* fast" "$FAKE_ROMEO_STATE/dsh-call"

if [ "$(uname)" = Darwin ]; then
  mkdir -p "$T/home/.dsh/profiles/desktop"
  printf '%s\n' '- id: my-own' '  config: {}' >"$T/home/.dsh/profiles/desktop/cordis.patch.yml"
  touch "$FAKE_ROMEO_STATE/app-running"
  HOME=$T/home run --desktop
  check "--desktop: opens the app with the key" grep -q "args: -a DeepSeek Harness --env ROMEO_LLM_KEY=test-key" "$FAKE_ROMEO_STATE/open-call"
  check "--desktop: quits the running app first" grep -q "quit app" "$FAKE_ROMEO_STATE/osascript-call"
  check "--desktop: overlay in the desktop profile" grep -q "provider: romeo" "$T/home/.dsh/profiles/desktop/cordis.patch.yml"
  check "--desktop: your own patch kept" grep -q "my-own" "$T/home/.dsh/profiles/desktop/cordis.patch.yml.before-dsh-romeo"
  check "--desktop: the app's own rows kept in the patch" grep -q "^- id: my-own" "$T/home/.dsh/profiles/desktop/cordis.patch.yml"
  printf '%s\n' '- id: ui-theme' '  config: { theme: dark }' >>"$T/home/.dsh/profiles/desktop/cordis.patch.yml"
  touch "$FAKE_ROMEO_STATE/app-running"
  HOME=$T/home run --desktop
  check "--desktop again: a setting the app saved is kept" grep -q "^- id: ui-theme" "$T/home/.dsh/profiles/desktop/cordis.patch.yml"
  check "--desktop again: dsh-romeo's rows once" test "$(grep -c '^- id: llm-pi-ai' "$T/home/.dsh/profiles/desktop/cordis.patch.yml")" = 1
  # A patch the app left empty ("[]") still gives valid YAML.
  echo '[]' >"$T/home/.dsh/profiles/desktop/cordis.patch.yml"
  touch "$FAKE_ROMEO_STATE/app-running"
  HOME=$T/home run --desktop
  check "--desktop from an empty [] patch: no [] left" bash -c "! grep -q '^\[\]' '$T/home/.dsh/profiles/desktop/cordis.patch.yml'"
  printf '%s\n' '- id: ui-theme' '  config: { theme: dark }' >>"$T/home/.dsh/profiles/desktop/cordis.patch.yml"
  # The app's own row under an id dsh-romeo also uses stays; voice reads the desktop profile's bundles.
  DP=$T/home/.dsh/profiles/desktop
  printf '%s\n' '- id: tool-subagent' '  disabled: false' >>"$DP/cordis.patch.yml"
  echo '{"dsh":{"profile":{"bundles":["@deepseek-ai/dsh-experimental-voice-input-bundle"]}}}' >"$DP/package.json"
  touch "$FAKE_ROMEO_STATE/app-running"
  DSH_ROMEO_VOICE_PORT=$PORT HOME=$T/home run --voice on --launch --desktop
  check "--desktop: the app's own tool-subagent row kept" bash -c "grep -A1 '^- id: tool-subagent\$' '$DP/cordis.patch.yml' | grep -q 'disabled: false'"
  check "--desktop voice: the app's voice bundle configured, not inserted again" bash -c "grep -q '^- id: speech-to-text' '$DP/cordis.patch.yml' && ! grep -q 'dsh-experimental-client-ui-voice-input' '$DP/cordis.patch.yml'"
  rm -f "$DP/package.json"
  run --voice off --status
  # Kimi with DeepSeek subagents in the app: the presets come from the app's own dsh.
  printf '%s\n' '#!/usr/bin/env bash' 'sed s/preset-standard/preset-of-the-app/ "$(dirname "$0")/dump-web.yml"' >"$T/app-dsh"
  cp "$HERE/fake-romeo/dump-web.yml" "$T/dump-web.yml"
  chmod +x "$T/app-dsh"
  touch "$FAKE_ROMEO_STATE/app-running"
  DSH_ROMEO_DESKTOP_DSH=$T/app-dsh HOME=$T/home run --models kimi+deepseek --launch --desktop
  check "--desktop kimi+deepseek: presets of the app's dsh" grep -q "^- id: preset-of-the-app" "$T/home/.dsh/profiles/desktop/cordis.patch.yml"
  check "--desktop kimi+deepseek: the app's settings still kept" grep -q "^- id: ui-theme" "$T/home/.dsh/profiles/desktop/cordis.patch.yml"
  touch "$FAKE_ROMEO_STATE/app-running"
  DSH_ROMEO_DESKTOP_DSH=$T/app-dsh HOME=$T/home run --models deepseek --desktop
  check "--desktop back to deepseek: no subagent preset left" bash -c "! grep -q 'preset-of-the-app' '$T/home/.dsh/profiles/desktop/cordis.patch.yml'"
  check "--desktop back to deepseek: no model choice left" bash -c "! grep -q 'subagent-model-selection-settings' '$T/home/.dsh/profiles/desktop/cordis.patch.yml'"
  check "--desktop back to deepseek: no subagent model label left" bash -c "! grep -q 'subagent-model-label' '$T/home/.dsh/profiles/desktop/cordis.patch.yml'"
  # The Kimi job ends (scancel), the DeepSeek job stays for the tests below.
  grep -v kimi "$FAKE_ROMEO_STATE/jobs" >"$FAKE_ROMEO_STATE/jobs.new"; mv "$FAKE_ROMEO_STATE/jobs.new" "$FAKE_ROMEO_STATE/jobs"
  run --models deepseek --status
  FAKE_NO_APP=1 HOME=$T/home run --desktop
  check "--desktop without the app: says so" has "app is not installed"
  touch "$FAKE_ROMEO_STATE/app-running"
  HOME=$T/home run --desktop
  check "--desktop: the key for apps opened later" grep -q "setenv ROMEO_LLM_KEY test-key" "$FAKE_ROMEO_STATE/launchctl"
  rm -f "$FAKE_ROMEO_STATE/osascript-call"
  HOME=$T/home run --desktop
  check "--desktop again, nothing changed: the app is not restarted" has "already runs on ROMEO"
  check "--desktop again, nothing changed: no quit" test ! -e "$FAKE_ROMEO_STATE/osascript-call"
  echo "# edited" >>"$T/home/.dsh/cordis.patch.yml"
  HOME=$T/home run --desktop
  check "--desktop after an edit of ~/.dsh/cordis.patch.yml: the app is restarted" grep -q "quit app" "$FAKE_ROMEO_STATE/osascript-call"
  rm -f "$FAKE_ROMEO_STATE/osascript-call"
  HOME=$T/home run --desktop
  echo '{"dsh":{"profile":{"bundles":["a-new-plugin"]}}}' >"$T/home/.dsh/profiles/desktop/package.json"
  HOME=$T/home run --desktop
  check "--desktop after a plugin was added: the app is restarted" grep -q "quit app" "$FAKE_ROMEO_STATE/osascript-call"
  rm -f "$T/home/.dsh/profiles/desktop/package.json"
  rm -f "$FAKE_ROMEO_STATE/app-running"
  FAKE_OPEN_FAIL=1 HOME=$T/home run --desktop
  check "--desktop: open refused, macOS's reason" has "macOS did not open DeepSeek Harness: LSOpenURLsWithRole"
  FAKE_APP_CRASH=1 DSH_ROMEO_APP_WAIT=1 HOME=$T/home run --desktop
  check "--desktop: an app that does not start is said" has "is not running 30 s after opening"
  HOME=$T/home run --stop
  check "--stop: the key unset for later apps" grep -q "unsetenv ROMEO_LLM_KEY" "$FAKE_ROMEO_STATE/launchctl"
  run --launch
fi

# --desktop on Linux: dsh-desktop, the native app, instead of the macOS DeepSeek Harness app.
# --desktop opens it and returns; the fake records one argument per line, so a path with spaces is
# still one argument.
if [ "$(uname)" = Linux ]; then
  LH=$T/home-linux
  mkdir -p "$LH"
  export DISPLAY=${DISPLAY:-:0}   # the preflight needs a graphical session; no window is opened here
  desktop_arg() {  # the argument after $1 in the fake dsh-desktop's call
    awk -v flag="$1" 'found { sub(/^arg: /, ""); print; exit } $0 == "arg: " flag { found = 1 }' \
      "$FAKE_ROMEO_STATE/dsh-desktop-call"
  }
  wait_desktop() {  # --desktop returns before the app writes its call file
    local _
    for _ in $(seq 1 50); do [ -f "$FAKE_ROMEO_STATE/dsh-desktop-call" ] && return 0; sleep 0.1; done
    return 1
  }
  rm -f "$FAKE_ROMEO_STATE/dsh-desktop-call" "$FAKE_ROMEO_STATE/open-call" "$FAKE_ROMEO_STATE/app-running"
  HOME=$LH run --desktop
  check "--desktop (Linux): opens dsh-desktop" wait_desktop
  check "--desktop (Linux): returns at once" test "$code" = 0
  check "--desktop (Linux): the dsh it was told to use" test "$(desktop_arg --dsh)" = "$FAKE/dsh"
  check "--desktop (Linux): the overlay as --patch" test "$(desktop_arg --patch)" = "$DSH_ROMEO_CONFIG_DIR/dsh.patch.yml"
  check "--desktop (Linux): the caller's directory as --workspace" test "$(desktop_arg --workspace)" = "$PWD"
  check "--desktop (Linux): the key in the app's environment" grep -qx "key: test-key" "$FAKE_ROMEO_STATE/dsh-desktop-call"
  check "--desktop (Linux): the overlay written for dsh web" bash -c "grep -q 'provider: romeo' '$DSH_ROMEO_CONFIG_DIR/dsh.patch.yml' && grep -q 'model: dsh-deepseek-v4.1-flash-1017-1m' '$DSH_ROMEO_CONFIG_DIR/dsh.patch.yml'"
  check "--desktop (Linux): no key written in the overlay" bash -c "! grep -q test-key '$DSH_ROMEO_CONFIG_DIR/dsh.patch.yml'"
  check "--desktop (Linux): not the macOS app" test ! -e "$FAKE_ROMEO_STATE/open-call"
  check "--desktop (Linux): its output log" test -f "$DSH_ROMEO_CONFIG_DIR/dsh-desktop.log"
  check "--desktop (Linux): says where its output goes" has "its output:"
  # An app already running keeps its old key and settings: say so, do not start a second backend.
  touch "$FAKE_ROMEO_STATE/app-running"
  rm -f "$FAKE_ROMEO_STATE/dsh-desktop-call"
  HOME=$LH run --desktop
  check "--desktop (Linux): an app already running is said" has "already running"
  check "--desktop (Linux): no second launch" test ! -e "$FAKE_ROMEO_STATE/dsh-desktop-call"
  rm -f "$FAKE_ROMEO_STATE/app-running"
  # DSH_ROMEO_DESKTOP_CMD wins over PATH.
  printf '#!/bin/sh\ntouch "$FAKE_ROMEO_STATE/desktop-override"\nexec "%s" "$@"\n' "$FAKE/dsh-desktop" >"$T/desktop-override"
  chmod +x "$T/desktop-override"
  rm -f "$FAKE_ROMEO_STATE/desktop-override" "$FAKE_ROMEO_STATE/dsh-desktop-call"
  DSH_ROMEO_DESKTOP_CMD=$T/desktop-override HOME=$LH run --desktop
  check "--desktop (Linux): DSH_ROMEO_DESKTOP_CMD is used" test -f "$FAKE_ROMEO_STATE/desktop-override"
  check "--desktop (Linux): the override got the arguments" test "$(desktop_arg --workspace)" = "$PWD"
  # ~/.local/bin/dsh-desktop, when dsh-desktop is not on PATH.
  mkdir -p "$T/home-linux-local/.local/bin" "$T/bin-no-desktop"
  cp "$FAKE/dsh-desktop" "$T/home-linux-local/.local/bin/dsh-desktop"
  for f in "$FAKE"/*; do [ "$(basename "$f")" = dsh-desktop ] || ln -sf "$f" "$T/bin-no-desktop/"; done
  rm -f "$FAKE_ROMEO_STATE/dsh-desktop-call"
  PATH=$T/bin-no-desktop:/usr/bin:/bin HOME=$T/home-linux-local run --desktop
  check "--desktop (Linux): ~/.local/bin fallback" wait_desktop
  check "--desktop (Linux): the fallback exits 0" test "$code" = 0
  # A missing app is said before anything starts on ROMEO.
  jobs_before_linux=$(wc -l <"$FAKE_ROMEO_STATE/jobs")
  rm -f "$FAKE_ROMEO_STATE/dsh-desktop-call"
  DSH_ROMEO_DESKTOP_CMD=$T/no-such-dsh-desktop HOME=$LH run --desktop
  check "--desktop (Linux) without the app: says so" has "dsh-desktop is not installed"
  check "--desktop (Linux) without the app: names the override" has "DSH_ROMEO_DESKTOP_CMD=$T/no-such-dsh-desktop"
  check "--desktop (Linux) without the app: what to install" has "https://github.com/gnoooo/dsh-linux-app"
  check "--desktop (Linux) without the app: exit 1" test "$code" = 1
  check "--desktop (Linux) without the app: no app started" test ! -e "$FAKE_ROMEO_STATE/dsh-desktop-call"
  check "--desktop (Linux) without the app: no job submitted" test "$(wc -l <"$FAKE_ROMEO_STATE/jobs")" = "$jobs_before_linux"
  # dsh-desktop shlex-splits --dsh: a path with a space must stay one argument.
  cp "$FAKE/dsh" "$T/dsh with space"
  chmod +x "$T/dsh with space"
  rm -f "$FAKE_ROMEO_STATE/dsh-desktop-call"
  DSH_ROMEO_DSH="$T/dsh with space" HOME=$LH run --desktop
  check "--desktop (Linux): a dsh path with a space" wait_desktop
  check "--desktop (Linux): the space path is one argument" test "$(desktop_arg --dsh)" = "$(printf '%q' "$T/dsh with space")"
  # A workspace with a space is passed whole.
  mkdir -p "$T/work space"
  rm -f "$FAKE_ROMEO_STATE/dsh-desktop-call"
  out=$(cd "$T/work space" && HOME=$LH "$ROOT/bin/dsh-romeo" --desktop 2>&1); code=$?
  check "--desktop (Linux): a workspace with a space" wait_desktop
  check "--desktop (Linux): the space workspace is one argument" test "$(desktop_arg --workspace)" = "$T/work space"
  # A detached app needs a display; say so before any ROMEO work.
  out=$(env -u DISPLAY -u WAYLAND_DISPLAY -u BROADWAY_DISPLAY HOME=$LH "$ROOT/bin/dsh-romeo" --desktop 2>&1); code=$?
  check "--desktop (Linux) without a display: says so" has "graphical session"
  check "--desktop (Linux) without a display: exit 1" test "$code" = 1
  # --launch --desktop: the jobs first, then the app.
  cp "$FAKE_ROMEO_STATE/jobs" "$T/jobs-before-linux"
  rm -f "$FAKE_ROMEO_STATE/dsh-desktop-call"
  HOME=$LH run --launch --desktop
  check "--launch --desktop (Linux): a job is submitted first" has "submitted"
  check "--launch --desktop (Linux): then dsh-desktop runs" wait_desktop
  check "--launch --desktop (Linux): the app still gets the key" grep -qx "key: test-key" "$FAKE_ROMEO_STATE/dsh-desktop-call"
  cp "$T/jobs-before-linux" "$FAKE_ROMEO_STATE/jobs"   # the job this test submitted
  # --switch while the app runs: the overlay is rewritten; dsh-desktop reads it at start.
  echo "900710 dsh-kimi-k3.1-pro-1m 0" >>"$FAKE_ROMEO_STATE/jobs"
  touch "$FAKE_ROMEO_STATE/app-running"
  HOME=$LH DSH_ROMEO_MODELS=kimi+deepseek run --switch
  check "--switch (Linux): dsh-desktop restarted for it" has "dsh-desktop reads its settings at start only"
  check "--switch (Linux): the overlay on Kimi" grep -q "dsh-kimi-k3.1-pro-1m" "$DSH_ROMEO_CONFIG_DIR/dsh.patch.yml"
  rm -f "$FAKE_ROMEO_STATE/app-running"
  grep -v ' dsh-kimi-k3.1-pro-1m ' "$FAKE_ROMEO_STATE/jobs" >"$FAKE_ROMEO_STATE/jobs.new"
  mv "$FAKE_ROMEO_STATE/jobs.new" "$FAKE_ROMEO_STATE/jobs"
fi

# A refused forward with the port free: once more on a new connection, then ssh's reason.
rm -f "$DSH_ROMEO_SOCKET.target"   # no tunnel to reuse: the forward is asked for
# (here the fake gateway itself listens on the port: an lsof that sees nothing, as on a real computer)
mkdir -p "$T/nolsof"; printf '#!/bin/sh\nexit 0\n' >"$T/nolsof/lsof"; chmod +x "$T/nolsof/lsof"
rm -f "$FAKE_ROMEO_STATE/forward-fails"
PATH=$T/nolsof:$PATH FAKE_FORWARD_FAIL=1 run --serve
check "forward refused once: a new connection and it works" has "base URL"
rm -f "$FAKE_ROMEO_STATE/forward-fails" "$DSH_ROMEO_SOCKET.target"
PATH=$T/nolsof:$PATH FAKE_FORWARD_FAIL=2 run --serve
check "forward refused twice: ssh's reason, not a guess" has "ssh refused it: mux_client_forward"
check "forward refused twice: next step keeps the jobs" lacks "next: dsh-romeo --stop"
rm -f "$FAKE_ROMEO_STATE/forward-fails"
# A ROMEO_LLM_KEY saved in dsh's credential store would replace the gateway's key.
mkdir -p "$T/dsh-store"
printf '%s\n' 'version: 1' 'refs:' '  OTHER_KEY: keep-me' '  ROMEO_LLM_KEY: stale-key' 'records: {}' >"$T/dsh-store/.credentials.yaml"
DSH_HOME=$T/dsh-store run --doctor
check "--doctor: a stored ROMEO_LLM_KEY reported" has "dsh key .*warning"
DSH_HOME=$T/dsh-store run headless "x"
check "stored ROMEO_LLM_KEY removed" bash -c "! grep -q ROMEO_LLM_KEY '$T/dsh-store/.credentials.yaml'"
check "other stored keys kept" grep -q "OTHER_KEY: keep-me" "$T/dsh-store/.credentials.yaml"
check "removal said" has "removed a ROMEO_LLM_KEY"

# A dsh before 0.2.2 asks for no newer Node.js: "all good" does not depend on this computer's Node.
FAKE_DSH_VERSION=0.2.1 run --doctor
check "--doctor: all good" has "doctor: all good"
check "--doctor: the fiche checked" has "fiche .*ok .*dsh-deepseek-v4.1-flash-1017-1m"
check "--doctor: exit 0" test "$code" = 0
# dsh 0.2.2 and later need Node.js 24.9: the row follows the Node.js running the tests (CI runs both).
FAKE_DSH_VERSION=0.2.2 run --doctor
if node -e 'const [a, b] = process.versions.node.split(".").map(Number); process.exit(a > 24 || (a == 24 && b >= 9) ? 0 : 1)'; then
  check "--doctor: dsh 0.2.2 on Node.js 24.9+, ok" has "dsh  *ok  *0.2.2"
else
  check "--doctor: dsh 0.2.2 on an older Node.js, failed" has "dsh  *failed  *0.2.2 needs Node.js 24.9 or later"
  check "--doctor: dsh 0.2.2 on an older Node.js, exit 1" test "$code" != 0
fi
ROMEO_PROJECT= run --doctor
check "--doctor without a project: fails and says so" bash -c "[ $code != 0 ] && grep -q 'project .*failed' <<<\"\$1\"" _ "$out"
FAKE_ROMEO_UNREACHABLE=1 DSH_ROMEO_SOCKET=$T/other.sock run --doctor
check "--doctor, ROMEO unreachable: ssh failed" has "ssh .*failed"
run --logs
check "--logs: the agent's job" has "log of model job 900001"
check "--logs: its lines" has "log line of job 900001"
# Failures found before anything starts on ROMEO, or right away: no job submitted for nothing.
jobs_before=$(wc -l <"$FAKE_ROMEO_STATE/jobs")
run --stauts
check "unknown option: refused" has "unknown option --stauts"
run --launch --run no-such-client
check "--run, client missing: said before launching" has "no-such-client: command not found"
DSH_ROMEO_DSH=no-such-dsh run --launch
check "dsh missing: said before launching" has "dsh is not installed"
check "no job submitted by these" test "$(wc -l <"$FAKE_ROMEO_STATE/jobs")" = "$jobs_before"
FAKE_KEY=stale-key run headless "x"
check "a key the gateway refuses: said, no endless wait" has "the gateway refuses the key"
FAKE_KEY=stale-key run --doctor
check "--doctor: a refused key fails" has "key .*failed .*refuses"
touch "$FAKE_ROMEO_STATE/squeue-fail"
run --stop
check "--stop, squeue down: never 'no model job'" lacks "no model job of dsh-romeo"
check "--stop, squeue down: says jobs may still run, exit 1" bash -c "[ $code = 1 ] && grep -q 'may still run' <<<\"\$1\"" _ "$out"
rm -f "$FAKE_ROMEO_STATE/squeue-fail"
run --version
check "--version: dsh-romeo and dsh" bash -c "grep -q '^dsh-romeo ' <<<\"\$1\" && grep -q '^dsh ' <<<\"\$1\"" _ "$out"

run --status
check "status: job listed" has "900001  *running  *2  *0:42 elapsed"

run --stop
check "--stop: job stopped" has "model job 900001 stopped"
check "--stop: no job left" bash -c "! grep -q . '$FAKE_ROMEO_STATE/jobs'"

# --launch after the command: dsh-romeo --serve --launch, as after --desktop.
run --serve --launch
check "--serve --launch: job submitted" has "model job .* submitted (dsh-deepseek-v4.1-flash-1017-1m"
check "--serve --launch: endpoint printed" has "base URL   http://127.0.0.1:$PORT/v1"
run --stop
run --serve --models kimi --launch
check "--serve --models kimi --launch: Kimi job" has "submitted (dsh-kimi-k3.1-pro-1m"
run --models kimi --stop
run --models deepseek --status
run --serve --env
check "--serve --env: refused" has "do not combine"
# --claude-desktop: the settings of Claude Desktop's third-party inference, on stdout.
run --claude-desktop --launch
check "--claude-desktop: a job" has "model job .* submitted (dsh-deepseek-v4.1-flash-1017-1m"
check "--claude-desktop: the gateway URL, without /v1" has "Gateway base URL     http://127.0.0.1:$PORT\$"
check "--claude-desktop: the provider" has "Inference provider   Gateway"
check "--claude-desktop: the key, not in a terminal" has "API key              test-key"
check "--claude-desktop: the bridge tried, for the claude- names" test -x "$FAKE_ROMEO_HOME/.dsh-romeo/vision/start.sh"
check "--claude-desktop: no bridge here, said" has "bridge unavailable, no claude- model names"
check "--claude-desktop: without the bridge, the plain name" has "Model                dsh-deepseek-v4.1-flash-1017-1m"
DSH_ROMEO_MODELS=ergo+deepseek run --claude-desktop --launch
check "--claude-desktop ergo+deepseek: Ergo as the model" has "Model                dsh-ergo-1m"
check "--claude-desktop ergo+deepseek: DeepSeek as the small model" has "Small/fast model     dsh-deepseek-v4.1-flash-1017-1m"
DSH_ROMEO_MODELS=ergo+deepseek run --stop
run --claude-desktop --serve
check "--claude-desktop --serve: refused" has "do not combine"
# --codex-profile: Codex profile files beside Codex's own config, the key fetched by Codex itself.
mkdir -p "$DSH_ROMEO_CODEX_HOME"; echo 'model = "gpt-own"' >"$DSH_ROMEO_CODEX_HOME/config.toml"
DSH_ROMEO_MODELS=ergo+deepseek run --codex-profile --launch
cp_ergo=$DSH_ROMEO_CODEX_HOME/romeo-ergo.config.toml
check "--codex-profile: Ergo's profile written" grep -q '^model = "dsh-ergo-1m"' "$cp_ergo"
check "--codex-profile: DeepSeek's too" grep -q '^model = "dsh-deepseek-v4.1-flash-1017-1m"' "$DSH_ROMEO_CODEX_HOME/romeo-deepseek.config.toml"
check "--codex-profile: the real window" grep -q '^model_context_window = 1048576' "$cp_ergo"
check "--codex-profile: Codex's catalog from the same origin" grep -q "^model_catalog_url = \"http://127.0.0.1:$PORT/v1/models\"" "$cp_ergo"
check "--codex-profile: the bridge tried, for Codex's catalog" has "bridge unavailable"
check "--codex-profile: through the tunnel, Responses API" bash -c "grep -q 'base_url = \"http://127.0.0.1:$PORT/v1\"' '$cp_ergo' && grep -q 'wire_api = \"responses\"' '$cp_ergo'"
check "--codex-profile: the key fetched by Codex, never written" bash -c "grep -q 'gateway show-key' '$cp_ergo' && ! grep -q test-key '$cp_ergo'"
check "--codex-profile: Codex's own config untouched" grep -qx 'model = "gpt-own"' "$DSH_ROMEO_CODEX_HOME/config.toml"
check "--codex-profile: how to use it" has "codex -p romeo-ergo"
check "--codex-profile: no terminal, config.toml not changed" bash -c "! grep -q 'dsh-romeo' '$DSH_ROMEO_CODEX_HOME/config.toml'"
DSH_ROMEO_CODEX_CONFIG=yes DSH_ROMEO_MODELS=ergo run --codex-profile
check "--codex-profile: the romeo provider in config.toml, for the Codex app" grep -q '^\[model_providers.romeo\]$' "$DSH_ROMEO_CODEX_HOME/config.toml"
check "--codex-profile: the current model kept" grep -qx 'model = "gpt-own"' "$DSH_ROMEO_CODEX_HOME/config.toml"
check "--codex-profile: config.toml copied before" test -f "$DSH_ROMEO_CODEX_HOME/config.toml.before-dsh-romeo"
DSH_ROMEO_CODEX_CONFIG=yes DSH_ROMEO_MODELS=ergo run --codex-profile
check "--codex-profile again: one block" test "$(grep -c '^\[model_providers.romeo\]$' "$DSH_ROMEO_CODEX_HOME/config.toml")" = 1
check "--codex-profile: the app's way in, said" has "Provider & Gateway"
# --codex-app on|off: the Codex app's current provider and model, and back.
printf 'model = "gpt-own"\nmodel_reasoning_effort = "xhigh"\n\n[plugins."x@y"]\nenabled = true\n' >"$DSH_ROMEO_CODEX_HOME/config.toml"
cp "$DSH_ROMEO_CODEX_HOME/config.toml" "$T/codex-orig.toml"
DSH_ROMEO_MODELS=ergo run --codex-app on
cfg=$DSH_ROMEO_CODEX_HOME/config.toml
top() { awk '/^\[/ { exit } { print }' "$cfg"; }
check "--codex-app on: provider romeo, top level" bash -c "awk '/^\\[/ { exit } { print }' '$cfg' | grep -qx 'model_provider = \"romeo\"'"
check "--codex-app on: Ergo as the model" bash -c "awk '/^\\[/ { exit } { print }' '$cfg' | grep -qx 'model = \"dsh-ergo-1m\"'"
check "--codex-app on: the other settings kept" bash -c "grep -qx 'model_reasoning_effort = \"xhigh\"' '$cfg' && grep -q '^\\[plugins.\"x@y\"\\]' '$cfg'"
check "--codex-app on: says to restart and how to go back" has "dsh-romeo --codex-app off"
DSH_ROMEO_MODELS=ergo run --codex-app on
check "--codex-app on twice: the first provider still kept" grep -q 'gpt-own' "$DSH_ROMEO_CONFIG_DIR/codex-app.previous"
run --codex-app off
check "--codex-app off: back on the model of before" bash -c "awk '/^\\[/ { exit } { print }' '$cfg' | grep -qx 'model = \"gpt-own\"'"
check "--codex-app off: no romeo provider left current" bash -c "! grep -q '^model_provider' '$cfg'"
check "--codex-app off: the file as before, the provider block aside" bash -c "diff <(grep -v -e '^# ' -e '^\\[model_providers.romeo' -e '^name = ' -e '^base_url' -e '^model_catalog_url' -e '^wire_api' -e '^command' -e '^args' -e '^timeout_ms' -e '^\$' '$cfg') <(grep -v '^\$' '$T/codex-orig.toml')"
run --codex-app off
check "--codex-app off again: nothing to do" has "not on ROMEO"
run --codex-app maybe
check "--codex-app: on or off" has "--codex-app takes on or off"
echo 'model = "someone else"' >"$cp_ergo"
DSH_ROMEO_MODELS=ergo run --codex-profile
check "--codex-profile: a file not written by dsh-romeo is left alone" grep -qx 'model = "someone else"' "$cp_ergo"
DSH_ROMEO_MODELS=ergo+deepseek run --stop

run --models kimi --launch
check "kimi: job of its fiche" grep -q "dsh-kimi-k3.1-pro-1m" "$FAKE_ROMEO_STATE/jobs"
check "kimi: ready" has "Kimi-K3.1-Pro ready"
check "kimi overlay: its served model" grep -q "model: dsh-kimi-k3.1-pro-1m" "$overlay"
check "kimi overlay: its name" grep -q "name: Kimi-K3.1-Pro (ROMEO)" "$overlay"
check "kimi overlay: no subagent model" bash -c "! grep -q agentOptions '$overlay'"
run --models kimi --stop
run --models kimi --launch 2
check "kimi: one job only (32 GPUs)" has "one job fits in ROMEO's 60-GPU limit"
run --models kimi --launch
run --models kimi --launch
check "kimi: a second --launch queues no second job" test "$(grep -c ' dsh-kimi-k3.1-pro-1m ' "$FAKE_ROMEO_STATE/jobs")" = 1
check "kimi: and says one is already there" has "already queued or running"
DSH_ROMEO_MODELS=deepseek run --stop
check "--stop after switching models: the Kimi job too" bash -c "test -f '$FAKE_ROMEO_STATE/jobs' && ! grep -q kimi '$FAKE_ROMEO_STATE/jobs'"
run --models gpt
check "unknown models: clear error" has "models: deepseek, kimi, ergo, kimi+deepseek or ergo+deepseek"
run --status
check "models remembered: kimi again without --models" has "Kimi-K3.1-Pro  *-  *no job"
DSH_ROMEO_MODELS=deepseek run --status
check "models: the environment wins over the remembered choice" has "DeepSeek-V4.1-Flash-1017  *-  *no job"

# Amazon Ergo: 4 nodes (16 GPUs), text only; ergo+deepseek: DeepSeek for its subagents.
run --models ergo --launch
check "ergo: job of its fiche" grep -q " dsh-ergo-1m " "$FAKE_ROMEO_STATE/jobs"
check "ergo: ready" has "Amazon-Ergo ready"
check "ergo overlay: its served model" grep -q "model: dsh-ergo-1m" "$overlay"
check "ergo overlay: its name" grep -q "name: Amazon-Ergo (ROMEO)" "$overlay"
check "ergo overlay: text only (no vision encoder)" bash -c "grep -A5 'id: dsh-ergo-1m' '$overlay' | grep -q 'input: \\[ text \\]'"
check "ergo overlay: its 128K output" bash -c "grep -A5 'id: dsh-ergo-1m' '$overlay' | grep -q 'maxTokens: 131072'"
check "ergo: a vision job beside it (--vision auto)" grep -q " dsh-vision-qwen3-vl-32b " "$FAKE_ROMEO_STATE/jobs"
check "ergo: the vision bridge copied to ROMEO" test -x "$FAKE_ROMEO_HOME/.dsh-romeo/vision/start.sh"
check "ergo: no bridge here, said, Ergo stays text only" has "vision bridge unavailable.*Amazon-Ergo reads no images"
check "ergo: dsh still starts without the bridge" grep -q "args: .*--patch" "$FAKE_ROMEO_STATE/dsh-call"
run --models ergo --status
check "--status: the vision job listed" has "Qwen3-VL-32B"
run --models ergo --stop
check "--stop: the vision job too" bash -c "! grep -q vision '$FAKE_ROMEO_STATE/jobs'"
run --models ergo --vision off --launch
check "--vision off: no vision job" bash -c "! grep -q vision '$FAKE_ROMEO_STATE/jobs'"
check "--vision off: remembered" grep -qx off "$DSH_ROMEO_CONFIG_DIR/vision"
run --models ergo --vision auto --stop
run --models deepseek --launch
check "--vision auto with DeepSeek (reads images): no vision job" bash -c "! grep -q vision '$FAKE_ROMEO_STATE/jobs'"
run --models deepseek --stop
run --vision maybe --status
check "--vision: a bad value refused" has "vision: auto or off, not 'maybe'"
run --vision auto --status
run --models ergo --launch
run --models ergo --stop
run --models ergo --launch 4
check "ergo: at most three jobs (16 GPUs each)" has "three jobs at most fit in ROMEO's 60-GPU limit"
run --models ergo+deepseek --launch headless "both"
check "ergo+deepseek: an Ergo job" grep -q " dsh-ergo-1m " "$FAKE_ROMEO_STATE/jobs"
check "ergo+deepseek: a DeepSeek job" grep -q " dsh-deepseek-v4.1-flash-1017-1m " "$FAKE_ROMEO_STATE/jobs"
check "ergo+deepseek: DeepSeek ready for the subagents" has "DeepSeek-V4.1-Flash-1017 ready for the subagents"
check "ergo+deepseek overlay: subagent names carry their model" bash -c "grep -A6 '    - id: dsh-romeo-subagent-model-label' '$overlay' | grep -q \"'dsh-ergo-1m': Ergo\""
check "ergo+deepseek overlay: DeepSeek still takes images" bash -c "grep -A5 'id: dsh-deepseek-v4.1-flash-1017-1m' '$overlay' | grep -q 'input: \\[ text, image \\]'"
run --models ergo+deepseek --stop
check "ergo+deepseek --stop: both jobs" bash -c "! grep -q -e ergo -e deepseek '$FAKE_ROMEO_STATE/jobs'"
DSH_ROMEO_MODELS=deepseek run --status

# Kimi as the agent, DeepSeek for its subagents: two jobs, both models waited for and listed.
run --models kimi+deepseek --launch headless "both"
check "kimi+deepseek: a Kimi job" grep -q " dsh-kimi-k3.1-pro-1m " "$FAKE_ROMEO_STATE/jobs"
check "kimi+deepseek: a DeepSeek job" grep -q " dsh-deepseek-v4.1-flash-1017-1m " "$FAKE_ROMEO_STATE/jobs"
check "kimi+deepseek: Kimi ready" has "Kimi-K3.1-Pro ready"
check "kimi+deepseek: DeepSeek ready for the subagents" has "DeepSeek-V4.1-Flash-1017 ready for the subagents"
check "kimi+deepseek overlay: both models" bash -c "grep -q 'id: dsh-kimi-k3.1-pro-1m' '$overlay' && grep -q 'id: dsh-deepseek-v4.1-flash-1017-1m' '$overlay'"
check "kimi+deepseek overlay: the agent may choose either model for a subagent" bash -c "grep -A6 '^- id: subagent-model-selection-settings' '$overlay' | grep -q 'enabled: true' && grep -A6 '^- id: subagent-model-selection-settings' '$overlay' | grep -q 'model: dsh-kimi-k3.1-pro-1m' && grep -A6 '^- id: subagent-model-selection-settings' '$overlay' | grep -q 'model: dsh-deepseek-v4.1-flash-1017-1m'"
check "kimi+deepseek overlay: subagent names carry their model" bash -c "grep -A6 '    - id: dsh-romeo-subagent-model-label' '$overlay' | grep -q \"'dsh-kimi-k3.1-pro-1m': Kimi\" && grep -A6 '    - id: dsh-romeo-subagent-model-label' '$overlay' | grep -q \"'dsh-deepseek-v4.1-flash-1017-1m': DeepSeek\""
label_out=$(node --input-type=module -e "
  const m = await import(process.argv[1])
  class S { async startActivation(spec) { return spec.label } }
  const s = new S(); let off
  m.apply({ subagents: s, on: (e, f) => { off = f } }, { labels: { k: 'Kimi', d: 'DeepSeek' } })
  m.apply({ subagents: s, on: () => {} }, { labels: {} })
  const parent = { options: { model: 'k' }, session: { requestHeader: () => undefined } }
  const out = [
    await s.startActivation({ label: 'Fix it', request: { parent, agentOptions: { model: 'd' } } }),
    await s.startActivation({ label: 'Review', request: { parent } }),
    await s.startActivation({ label: 'Again · Kimi', request: { parent } }),
    await s.startActivation({ request: { parent: { session: { requestHeader: () => ({ config: { model: 'd' } }) } } } }),
    await s.startActivation({ label: 'Odd', request: { parent: {}, agentOptions: { model: 'other' } } }),
  ]
  off(); out.push(await s.startActivation({ label: 'After', request: { parent } }))
  console.log(out.join('|'))" "$ROOT/share/subagent-model-label.mjs" 2>&1)
check "subagent label plugin: the chosen model, the parent's, once, unknown ids, removed on dispose" test "$label_out" = "Fix it · DeepSeek|Review · Kimi|Again · Kimi|Subagent · DeepSeek|Odd · other|After"
check "kimi+deepseek overlay: the agent is told it may pick either model" bash -c "grep -A5 '^- id: system-prompt' '$overlay' | grep 'personaSuffix:' | grep -q 'model dsh-kimi-k3.1-pro-1m to run it on Kimi-K3.1-Pro'"
check "kimi+deepseek overlay: the persona prefix kept" bash -c "grep -A5 '^- id: system-prompt' '$overlay' | grep -q 'personaPrefix: You are a coding agent'"
check "kimi+deepseek overlay: one persona suffix" bash -c "[ \$(grep -c 'personaSuffix:' '$overlay') = 1 ] && ! grep -q 'an older suffix' '$overlay'"
check "kimi+deepseek overlay: dsh's own subagent settings untouched" bash -c "! grep -q '^- id: subagent\$' '$overlay'"
check "kimi+deepseek overlay: DeepSeek takes images" bash -c "grep -A5 'id: dsh-deepseek-v4.1-flash-1017-1m' '$overlay' | grep -q 'input: \[ text, image \]'"
check "kimi+deepseek overlay: Kimi takes images" bash -c "grep -A5 'id: dsh-kimi-k3.1-pro-1m' '$overlay' | grep -q 'input: \[ text, image \]'"
check "kimi+deepseek overlay: Kimi by default" bash -c "grep -A3 'id: agent-default-model' '$overlay' | grep -q 'model: dsh-kimi-k3.1-pro-1m'"
sub=$(sed -n '/^# Subagents/,$p' "$overlay")
out=$sub
check "kimi+deepseek overlay: the preset restated" has "^- id: preset-standard$"
check "kimi+deepseek overlay: subagents on DeepSeek" has "^              agentOptions:$"
check "kimi+deepseek overlay: in the subagent tool" bash -c "grep -A6 '^          - id: tool-subagent\$' <<<\"\$1\" | grep -q 'model: dsh-deepseek-v4.1-flash-1017-1m'" _ "$sub"
check "kimi+deepseek overlay: fork keeps the agent's model" bash -c "! grep -A6 'id: tool-subagent-fork' <<<\"\$1\" | grep -q agentOptions" _ "$sub"
check "kimi+deepseek overlay: block scalars kept" has "^            First paragraph.$"
check "kimi+deepseek overlay: their blank lines kept" bash -c "grep -A1 'First paragraph.' <<<\"\$1\" | tail -1 | grep -q '^$'" _ "$sub"
check "kimi+deepseek overlay: rows without the tool left out" lacks "id: tool-todo"
check "kimi+deepseek overlay: no dump comments" lacks "# =="
run --models kimi+deepseek --launch
check "kimi+deepseek: no second DeepSeek job" test "$(grep -c ' dsh-deepseek-v4.1-flash-1017-1m ' "$FAKE_ROMEO_STATE/jobs")" = 1
env_out=$(DSH_ROMEO_MODELS=kimi+deepseek "$ROOT/bin/dsh-romeo" --env 2>/dev/null)
out=$env_out
check "kimi+deepseek --env: Kimi" has "export DSH_ROMEO_MODEL=dsh-kimi-k3.1-pro-1m"
check "kimi+deepseek --env: DeepSeek for subagents" has "export DSH_ROMEO_SUB_MODEL=dsh-deepseek-v4.1-flash-1017-1m"
check "kimi+deepseek --env: Claude Code's Haiku on DeepSeek" has "export ANTHROPIC_DEFAULT_HAIKU_MODEL=dsh-deepseek-v4.1-flash-1017-1m"
check "--env: Claude Code told the real 1M window (not 200K)" has "export CLAUDE_CODE_MAX_CONTEXT_TOKENS=1048576"
check "--env: and the model's output limit" has "export CLAUDE_CODE_MAX_OUTPUT_TOKENS=[0-9]"
check "kimi+deepseek opencode.json: valid, both models" python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); m=c["provider"]["romeo"]["models"]; assert len(m)==2 and c["small_model"]=="romeo/dsh-deepseek-v4.1-flash-1017-1m"' "$DSH_ROMEO_CONFIG_DIR/opencode.json"
DSH_ROMEO_MODELS=kimi+deepseek run --stop
check "kimi+deepseek --stop: both jobs" bash -c "! grep -q . '$FAKE_ROMEO_STATE/jobs'"
run --models deepseek --status
check "models: back to deepseek" has "DeepSeek-V4.1-Flash-1017  *-  *no job"

# Voice input: a Whisper job, dsh's microphone wired to it, remembered like --models.
DSH_ROMEO_VOICE_PORT=$PORT run --voice on --launch headless "voice"
check "voice: a Whisper job" grep -q " dsh-whisper-large-v3-turbo " "$FAKE_ROMEO_STATE/jobs"
check "voice: ready or loading" grep -q -E "voice input (ready|loading)" <<<"$out"
check "voice overlay: the provider plugin" grep -q "name: $ROOT/share/speech-whisper-romeo.mjs" "$overlay"
check "voice overlay: Whisper selected" grep -q "defaultProvider: dsh-romeo-whisper" "$overlay"
check "voice overlay: straight to the job, not the gateway" grep -q "baseURL: http://127.0.0.1:$PORT/v1" "$overlay"
check "voice overlay: the job's key from a file" grep -q "apiKeyFile: $DSH_ROMEO_CONFIG_DIR/whisper.key" "$overlay"
check "voice: the job's key written" grep -qx "test-key-of-the-job-0123456789" "$DSH_ROMEO_CONFIG_DIR/whisper.key"
check "voice overlay: the microphone button" grep -q "dsh-experimental-client-ui-voice-input" "$overlay"
check "voice overlay: no local SenseVoice" bash -c "! grep -q sensevoice '$overlay'"
run --status
check "voice: remembered, its job listed" has "Whisper-large-v3-turbo  *9000"
# A Whisper job that starts after dsh: a watcher opens the tunnel and writes the key by itself.
run --voice on --stop
rm -f "$DSH_ROMEO_CONFIG_DIR/whisper.key"
echo dsh-whisper-large-v3-turbo >"$FAKE_ROMEO_STATE/pending"
DSH_ROMEO_VOICE_PORT=$PORT run --voice on --launch headless "late voice"
check "late voice: waiting for its GPU" has "voice input waiting for its GPU"
check "late voice: no key yet" test ! -e "$DSH_ROMEO_CONFIG_DIR/whisper.key"
rm -f "$FAKE_ROMEO_STATE/pending"
for _ in $(seq 1 20); do [ -s "$DSH_ROMEO_CONFIG_DIR/whisper.key" ] && break; sleep 0.5; done
check "late voice: the watcher wrote the key once the job runs" grep -qx "test-key-of-the-job-0123456789" "$DSH_ROMEO_CONFIG_DIR/whisper.key"
check "late voice: and noted the tunnel" test -s "$DSH_ROMEO_SOCKET.voice"
run --voice off headless "no voice"
check "voice off: overlay without voice" bash -c "! grep -q dsh-romeo-whisper '$overlay'"
run --voice on --stop
check "voice --stop: the Whisper job too" bash -c "! grep -q whisper '$FAKE_ROMEO_STATE/jobs'"
run --voice off --status
if command -v node >/dev/null; then
  out=$(node "$HERE/speech-whisper.mjs" 2>&1); code=$?
  printf '%s\n' "$out"
  check "whisper provider tests" test "$code" = 0
fi

DSH_ROMEO_FICHE=no-such-fiche run
check "unknown fiche: clear error" has "fiche 'no-such-fiche' not found"

FAKE_ROMEO_UNREACHABLE=1 DSH_ROMEO_SOCKET=$T/ctl2 run --status
check "ROMEO unreachable: clear error" has "cannot connect to 'romeo' over SSH"

# State that goes stale: a dead connection, a refused key, a remembered value, voice turned off.
run --launch
FAKE_ROMEO_UNREACHABLE=1 run --stop
check "dead connection: --stop does not claim there is no job" lacks "no model job of dsh-romeo"
check "dead connection: --stop fails" test "$code" != 0
check "dead connection: the job is still there" grep -q dsh-deepseek "$FAKE_ROMEO_STATE/jobs"
run --stop
check "--stop on a new connection: the job stopped" has "model job .* stopped"
run --launch
printf '#!/usr/bin/env bash\n[ "$1 ${2:-}" = "gateway show-key" ] && { echo someone-elses-key; exit; }\nexec "%s" "$@"\n' "$FAKE/romeollmtool" >"$T/rlt-other-key"
chmod +x "$T/rlt-other-key"
out=$(ROMEOLLMTOOL=$T/rlt-other-key perl -e 'alarm 20; exec @ARGV' "$ROOT/bin/dsh-romeo" headless x 2>&1)  # an endless wait is killed
check "refused key: stops at once and says so, no endless wait" has "the gateway refuses the key dsh-romeo read (HTTP 401"
echo gpt >"$DSH_ROMEO_CONFIG_DIR/models"
run --stop
check "invalid remembered --models: --stop still works" has "model job .* stopped"
check "invalid remembered --models: forgotten" test ! -e "$DSH_ROMEO_CONFIG_DIR/models"
DSH_ROMEO_VOICE_PORT=$PORT run --voice on --launch headless "voice"
run --voice off headless "no voice"
check "voice off: no Whisper key left" test ! -e "$DSH_ROMEO_CONFIG_DIR/whisper.key"
check "voice off: no voice forward noted" test ! -e "$DSH_ROMEO_SOCKET.voice"
check "voice off: its running job said" has "Whisper job .* still runs"
run --voice off --stop
# Edited config values: quotes stay valid YAML, spaces and ';' stay one argument on ROMEO.
DSH_ROMEO_TIME="08:00:00; touch $FAKE_ROMEO_HOME/injected" run --launch headless x
check "config with ';': refused, not run on ROMEO" bash -c "[ $code = 1 ] && [ ! -e '$FAKE_ROMEO_HOME/injected' ]"
DSH_ROMEO_SEARXNG_URL='http://127.0.0.1:8888/?q="x"' run --launch headless x
check "config with quotes: SearXNG URL single-quoted" grep -q "baseURL: 'http://127.0.0.1:8888/?q=\"x\"'" "$overlay"
run --stop
# A login script on ROMEO that prints: --env keeps only exports, the job list keeps only jobs.
run --launch
env_out=$(FAKE_REMOTE_NOISE='Loading modules' DSH_ROMEO_GATEWAY=fast "$ROOT/bin/dsh-romeo" --env 2>/dev/null)
check "--env with a chatty ROMEO login: only exports" only_exports
out=$env_out
check "--env with a chatty ROMEO login: the gateway key" has "export OPENAI_API_KEY=test-key"
FAKE_REMOTE_NOISE='Loading modules' run --status
check "status with a chatty ROMEO login: no job named Loading" lacks "Loading"
run --stop
# Another ROMEO_SSH_HOST before: --stop closes that connection too.
H2=$T/home2
env -u DSH_ROMEO_SOCKET HOME=$H2 ROMEO_SSH_HOST=romeo-a "$ROOT/bin/dsh-romeo" --status >/dev/null 2>&1
out=$(env -u DSH_ROMEO_SOCKET HOME=$H2 ROMEO_SSH_HOST=romeo-b "$ROOT/bin/dsh-romeo" --stop 2>&1)
check "host changed: --stop closes the earlier host's connection" test ! -e "$H2/.ssh/dsh-romeo-romeo-a.sock"
check "missing ~/.ssh: created private" test "$(stat -c %a "$H2/.ssh" 2>/dev/null || stat -f %Lp "$H2/.ssh")" = 700
if [ "$(uname)" = Darwin ]; then
  run --launch
  mkdir -p "$T/home3" "$T/dsh-home3"
  HOME=$T/home3 DSH_HOME=$T/dsh-home3 run --desktop
  check "--desktop with DSH_HOME: the app's profile in ~/.dsh" grep -q "provider: romeo" "$T/home3/.dsh/profiles/desktop/cordis.patch.yml"
  DSH_ROMEO_DESKTOP_APP='No Such App' HOME=$T/home3 run --models kimi+deepseek --launch --desktop
  check "--desktop, app's dsh not found: no presets of another dsh" bash -c "! grep -q preset-standard '$T/home3/.dsh/profiles/desktop/cordis.patch.yml'"
  DSH_ROMEO_MODELS=kimi+deepseek run --stop
  run --models deepseek --status
fi

if [ -n "$REAL_DSH" ]; then
  # The overlay must compose with the real dsh (fresh DSH_HOME, no network needed).
  DSH_ROMEO_SEARXNG_URL=http://127.0.0.1:8888 run --launch
  composed=$(cd "$T" && DSH_HOME=$T/dsh-home "$REAL_DSH" --profile headless --patch "$overlay" --dump-config 2>&1)
  out=$composed
  check "real dsh: romeo is the default provider" has "provider: romeo"
  check "real dsh: SearXNG plugin inserted" has "id: dsh-romeo-searxng"
  # Subagents on DeepSeek in every preset of the real Web composition.
  FAKE_DSH_REAL=$REAL_DSH run --models kimi+deepseek --launch
  composed=$(cd "$T" && DSH_HOME=$T/dsh-home "$REAL_DSH" --profile web --patch "$overlay" --dump-config 2>&1); code=$?
  out=$composed
  check "real dsh: the patch applies" test "$code" = 0
  check "real dsh: subagents of the standard preset on DeepSeek" bash -c "grep -A8 '^          - id: tool-subagent\$' <<<\"\$1\" | grep -q 'model: dsh-deepseek-v4.1-flash-1017-1m'" _ "$composed"
  DSH_ROMEO_MODELS=kimi+deepseek run --stop
fi

# Optional plugins (share/plugins.txt): installed in the profile, left out of its selection.
P=$T/plugins-home
out=$(DSH_HOME=$P "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" 2>&1); code=$?
check "plugins: installed, off" has "dsh-sidenote: installed, off"
check "plugins: exit 0" test "$code" = 0
check "plugins: dependencies of the profile" node -e 'const d=require(process.argv[1]); process.exit(d.dependencies["dsh-prompt-predict"] && d.dependencies["dsh-sidenote"] ? 0 : 1)' "$P/profiles/web/package.json"
check "plugins: not in the selection (off)" node -e 'const d=require(process.argv[1]); process.exit(d.dsh.profile.bundles.some((b) => b.startsWith("dsh-") && b !== "dsh-romeo-status") ? 1 : 0)' "$P/profiles/web/package.json"
check "plugins: dsh-romeo-status installed on" has "dsh-romeo-status: installed, on"
node -e 'const fs=require("fs"),f=process.argv[1],d=require(f); d.dsh.profile.bundles.push("dsh-sidenote"); fs.writeFileSync(f, JSON.stringify(d))' "$P/profiles/web/package.json"
out=$(DSH_HOME=$P "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" 2>&1)
check "plugins again: left as they are" has "dsh-sidenote: already in the web profile, left as it is"
check "plugins again: one you turned on stays on" node -e 'process.exit(require(process.argv[1]).dsh.profile.bundles.includes("dsh-sidenote") ? 0 : 1)' "$P/profiles/web/package.json"
out=$(DSH_HOME=$T/plugins-home2 FAKE_DSH_REFUSE=dsh-sidenote "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" 2>&1); code=$?
check "plugins: a refused one is reported" has "dsh-sidenote: not installed (ERR_DSH_INCOMPATIBLE"
check "plugins: the others still installed" has "dsh-prompt-predict: installed, off"
check "plugins: exit 1 when one fails" test "$code" = 1
out=$(DSH_HOME=$T/plugins-home3 FAKE_DSH_REFUSE_PINNED=dsh-sidenote "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" 2>&1)
check "plugins: a refused pinned version falls back to the latest" has "dsh-sidenote: dsh-sidenote@.* refused by dsh 0.2.2-rc.1, installed 9.9.9 instead, off"
# A newer dsh: an installed version whose range excludes it moves to the latest, on or off as it was.
P4=$T/plugins-home4
DSH_HOME=$P4 FAKE_PINNED_RANGE='dsh-sidenote=>=0.2.2-rc.1 <0.2.3-0' "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" >/dev/null 2>&1
node -e 'const fs=require("fs"),f=process.argv[1],d=require(f); d.dsh.profile.bundles.push("dsh-sidenote"); fs.writeFileSync(f, JSON.stringify(d))' "$P4/profiles/web/package.json"
out=$(DSH_HOME=$P4 FAKE_DSH_VERSION=0.2.2-rc.1 "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" 2>&1)
check "plugins: a fitting version is left alone" has "dsh-sidenote: already in the web profile, left as it is"
out=$(DSH_HOME=$P4 FAKE_DSH_VERSION=0.2.3 "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" 2>&1)
check "plugins, dsh 0.2.3: sidenote moved to the latest, still on" has "dsh-sidenote: 0.8.3 does not fit dsh 0.2.3, moved to 9.9.9 (on;"
check "plugins, dsh 0.2.3: prompt-predict (no range) left alone" has "dsh-prompt-predict: already in the web profile"
check "plugins, dsh 0.2.3: sidenote still selected" node -e 'process.exit(require(process.argv[1]).dsh.profile.bundles.includes("dsh-sidenote") ? 0 : 1)' "$P4/profiles/web/package.json"
P5=$T/plugins-home5
DSH_HOME=$P5 FAKE_PINNED_RANGE='dsh-sidenote=>=0.2.2-rc.1 <0.2.3-0' "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" >/dev/null 2>&1
out=$(DSH_HOME=$P5 FAKE_DSH_VERSION=0.2.3 "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" 2>&1)
check "plugins, dsh 0.2.3: an off plugin stays off after the move" has "dsh-sidenote: 0.8.3 does not fit dsh 0.2.3, moved to 9.9.9 (off;"
check "plugins, dsh 0.2.3: and is still out of the selection" node -e 'process.exit(require(process.argv[1]).dsh.profile.bundles.includes("dsh-sidenote") ? 1 : 0)' "$P5/profiles/web/package.json"
P6=$T/plugins-home6
DSH_HOME=$P6 FAKE_PINNED_RANGE='dsh-sidenote=>=0.2.2-rc.1 <0.2.3-0' "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" >/dev/null 2>&1
out=$(DSH_HOME=$P6 FAKE_DSH_VERSION=0.2.3 FAKE_LATEST_RANGE='<0.2.3-0' "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" 2>&1)
check "plugins: no version fits the new dsh, reported" has "dsh-sidenote: 0.8.3 does not fit dsh 0.2.3, nor does its latest version 9.9.9 (installed, off)"
check "plugins: and it stays off" node -e 'process.exit(require(process.argv[1]).dsh.profile.bundles.includes("dsh-sidenote") ? 1 : 0)' "$P6/profiles/web/package.json"

# dsh-romeo's build of dsh-prompt-predict (share/plugins): linked from the repository, and it replaces
# another version of the plugin, on or off as it was.
check "plugins: dsh-romeo-status selected" node -e 'process.exit(require(process.argv[1]).dsh.profile.bundles.includes("dsh-romeo-status") ? 0 : 1)' "$P/profiles/web/package.json"
check "plugins: dsh-prompt-predict linked from share/plugins" node -e 'process.exit(require(process.argv[1]).dependencies["dsh-prompt-predict"] === "link:" + process.argv[2] ? 0 : 1)' "$P/profiles/web/package.json" "$ROOT/share/plugins/dsh-prompt-predict"
P7=$T/plugins-home7; mkdir -p "$P7/profiles/web"
echo '{"dependencies":{"dsh-prompt-predict":"0.2.11"},"dsh":{"profile":{"bundles":["@deepseek-ai/dsh-base","dsh-prompt-predict"]}}}' >"$P7/profiles/web/package.json"
out=$(DSH_HOME=$P7 "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" 2>&1)
check "plugins: an npm dsh-prompt-predict is replaced by dsh-romeo's build" has "dsh-prompt-predict: 0.2.11 replaced by dsh-romeo's build (on)"
check "plugins: and stays on" node -e 'const d=require(process.argv[1]); process.exit(d.dsh.profile.bundles.includes("dsh-prompt-predict") && d.dependencies["dsh-prompt-predict"].startsWith("link:") ? 0 : 1)' "$P7/profiles/web/package.json"
out=$(DSH_HOME=$P7 "$ROOT/share/optional-plugins.sh" web "$FAKE/dsh" 2>&1)
check "plugins: the build already linked is left alone" has "dsh-prompt-predict: already in the web profile, left as it is"
PP=$ROOT/share/plugins/dsh-prompt-predict
check "dsh-prompt-predict: client.js is built from client/src" bash -c "cd '$PP' && cat client/src/0*.js | cmp -s - client/client.js"
for t in predict assist client-render; do
  out=$(cd "$PP" && node "test/$t.mjs" 2>&1)
  check "dsh-prompt-predict: test/$t.mjs" has "^RESULT PASS"
done

# --update: a fast-forward of the clone, then install.sh (replaced here), asked first.
U=$T/update; mkdir -p "$U"
git clone -q --bare "$ROOT" "$U/up.git" 2>/dev/null
git -C "$U/up.git" symbolic-ref HEAD refs/heads/main   # from a branch checkout too: clones get main
rsync -a --exclude node_modules "$ROOT/" "$U/clone/"
G() { git -c user.name=test -c user.email=test@example.invalid "$@"; }
G -C "$U/clone" add -A >/dev/null 2>&1; G -C "$U/clone" commit -qm wip >/dev/null 2>&1
git -C "$U/clone" remote set-url origin "$U/up.git"
git -C "$U/clone" push -qf origin HEAD:main 2>/dev/null; git -C "$U/clone" fetch -q
git -C "$U/clone" branch -q --set-upstream-to=origin/main 2>/dev/null
out=$("$U/clone/bin/dsh-romeo" --update </dev/null 2>&1)
check "--update: up to date" has "ok.*dsh-romeo is up to date"
git clone -q "$U/up.git" "$U/other" 2>/dev/null; echo news >"$U/other/NEWS"
G -C "$U/other" add NEWS; G -C "$U/other" commit -qm "A new feature"; git -C "$U/other" push -q origin HEAD:main 2>/dev/null
out=$("$U/clone/bin/dsh-romeo" --update </dev/null 2>&1)
check "--update: the new change listed" has "1 new change in dsh-romeo"
check "--update: its title shown" has "A new feature"
check "--update: no terminal, nothing installed" has "not installed (no terminal to ask)"
check "--update: still behind" test ! -f "$U/clone/NEWS"
out=$(DSH_ROMEO_INSTALL="echo install-ran" "$U/clone/bin/dsh-romeo" --update --yes </dev/null 2>&1)
check "--update --yes: fast-forwarded" test -f "$U/clone/NEWS"
check "--update --yes: install.sh run" has "install-ran"
check "--update --yes: says it" has "ok.*dsh-romeo updated to"
echo local >>"$U/clone/README.md"; echo more >"$U/other/NEWS"; G -C "$U/other" commit -qam more; git -C "$U/other" push -q origin HEAD:main 2>/dev/null
out=$(DSH_ROMEO_INSTALL=true "$U/clone/bin/dsh-romeo" --update --yes </dev/null 2>&1)
check "--update: local changes stop it" has "has local changes"
# The offer at start, in a terminal (script(1) gives one): no by default, yes updates then runs again.
if [ "$(uname)" = Darwin ]; then
  git -C "$U/clone" checkout -q README.md
  echo again >"$U/other/NEWS"; G -C "$U/other" commit -qam again; git -C "$U/other" push -q origin HEAD:main 2>/dev/null
  out=$(DSH_ROMEO_CONFIG_DIR=$T/upd-conf answer n "$U/clone/bin/dsh-romeo" --status 2>&1 | tr -d '\r')
  check "start: an update is offered" has "an update is available"
  check "start: no by default, nothing installed" has "later: dsh-romeo --update"
  out=$(DSH_ROMEO_INSTALL=true DSH_ROMEO_CONFIG_DIR=$T/upd-conf answer y "$U/clone/bin/dsh-romeo" --status 2>&1 | tr -d '\r')
  check "start: yes updates" has "dsh-romeo updated to"
  check "start: and it is the latest" test "$(git -C "$U/clone" rev-parse HEAD)" = "$(git -C "$U/clone" rev-parse origin/main)"
  out=$(DSH_ROMEO_CONFIG_DIR=$T/upd-conf answer n "$U/clone/bin/dsh-romeo" --status 2>&1 | tr -d '\r')
  check "start: up to date, nothing asked" bash -c "! grep -q 'an update is available' <<<\"\$1\"" _ "$out"
fi
check "--update: --help lists it" bash -c "'$ROOT/bin/dsh-romeo' --help 2>&1 | grep -q -- '--update'"

# The romeo skill: frontmatter dsh accepts, links that resolve, and its env.sh against the fake ROMEO.
SKILL=$ROOT/share/skills/romeo
out=$(sed -n '1,/^---$/{/^---$/d;p;}' "$SKILL/SKILL.md" | sed -n '1,4p')
check "skill: name romeo" has "^name: romeo$"
check "skill: description" has "^description: ."
out=$(cd "$SKILL" && for md in SKILL.md references/*.md; do
  grep -oE '\]\([^)#]+\)' "$md" | sed 's/^](//; s/)$//' | grep -v '^https\?:' | while read -r l; do
    [ -e "$(dirname "$md")/$l" ] || echo "$md: $l"; done; done)
check "skill: relative links resolve" test -z "$out"
out=$(printf 'ROMEO_SSH_HOST=romeo\nROMEO_PROJECT=r000000\n' >"$T/skill-config"; mkdir -p "$T/xdg/dsh-romeo"; cp "$T/skill-config" "$T/xdg/dsh-romeo/config"
  env -u ROMEO_PROJECT ROMEO_WHERE=remote XDG_CONFIG_HOME=$T/xdg bash -c '. "$1"; echo "project=$ROMEO_PROJECT"; R "echo remote-user=\$USER"' _ "$SKILL/scripts/env.sh" 2>&1)
check "skill env.sh: project from dsh-romeo's config" has "project=r000000"
check "skill env.sh: R runs over ssh" has "remote-user=demo"

# Queue reasons in words, and jobs that would never start by waiting.
cp "$FAKE_ROMEO_STATE/jobs" "$T/jobs.saved" 2>/dev/null || : >"$T/jobs.saved"
echo "990001 dsh-deepseek-v4.1-flash-1017-1m 9999999999" >"$FAKE_ROMEO_STATE/jobs"
echo dsh-deepseek-v4.1-flash-1017-1m >"$FAKE_ROMEO_STATE/pending"
DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off FAKE_REASON=AssocGrpGRES run --status
check "status: the project's GPU limit, in words" has "the project's GPU limit is reached"
DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off FAKE_REASON=AssocGrpGRESMinutes run --serve
check "wait: GPU hours used up stops the wait" has "project r000000 has used up its GPU hours"
check "wait: GPU hours used up, exit 1" test "$code" = 1
DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off FAKE_REASON=JobHeldUser run --serve
check "wait: a held job stops the wait" has "next: ssh romeo scontrol release 990001"
rm -f "$FAKE_ROMEO_STATE/pending"
echo "990001 dsh-deepseek-v4.1-flash-1017-1m 1" >"$FAKE_ROMEO_STATE/jobs"
DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off FAKE_LEFT=12:00 run --serve
check "ready: a job that ends soon is said" has "model job ends in 12 min"
DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off run --serve
check "ready: a job with hours left says nothing" lacks "ends in"
cp "$T/jobs.saved" "$FAKE_ROMEO_STATE/jobs"
# Web search on ROMEO (--web on): RustXNG's binary installed once (checksum), run per search over SSH.
cat >"$T/fake-rustxng" <<'RX'
#!/usr/bin/env bash
# Fake RustXNG: "mcp" answers initialize and one search on stdin/stdout.
[ "${1:-}" = mcp ] || exit 2
while read -r line; do
  case $line in
    *'"id":1'*) echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"rustxng","version":"0.28.0"}}}' ;;
    *'"id":2'*) q=$(sed -E 's/.*"query":"([^"]*)".*/\1/' <<<"$line")
                echo '{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"{}"}],"structuredContent":{"query":"'"$q"'","results":[{"url":"https://example.org/a","title":"A for '"$q"'","snippet":"first"},{"url":"https://example.org/a","title":"dup"},{"url":"https://example.org/b","title":"B"}],"truncated":false}}}' ;;
  esac
done
RX
chmod +x "$T/fake-rustxng"
rx_sum=$( { sha256sum "$T/fake-rustxng" 2>/dev/null || shasum -a 256 "$T/fake-rustxng"; } | cut -d' ' -f1)
export DSH_ROMEO_RUSTXNG_URL=file://$T/fake-rustxng DSH_ROMEO_RUSTXNG_SHA256=$rx_sum
cp "$FAKE_ROMEO_STATE/jobs" "$T/jobs.saved2" 2>/dev/null || : >"$T/jobs.saved2"
echo "990002 dsh-deepseek-v4.1-flash-1017-1m 1" >"$FAKE_ROMEO_STATE/jobs"
run --web foo
check "--web foo: refused" has "web: on or off, not 'foo'"
DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off run --web on headless "web"
check "--web on: RustXNG installed on ROMEO, checksum verified" has "web search installed on ROMEO"
check "--web on: the binary is on ROMEO" test -x "$FAKE_ROMEO_HOME/.dsh-romeo/rustxng/rustxng-v0.28.0-x86_64-unknown-linux-musl"
check "--web on: ready" has "web search ready"
check "--web on: the overlay selects it" grep -q "searchProvider: dsh-romeo-rustxng" "$overlay"
check "--web on: over the shared SSH connection" grep -q "socket: '$DSH_ROMEO_SOCKET'" "$overlay"
# Codex with web search: romeo-web as an MCP server in its profile, a longer start than Codex's 10 s.
DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off run --web on --codex-profile
cpd=$DSH_ROMEO_CODEX_HOME/romeo-deepseek.config.toml
check "--codex-profile --web on: romeo-web for Codex" grep -q '^\[mcp_servers.romeo-web\]$' "$cpd"
check "--codex-profile --web on: RustXNG over this SSH connection" bash -c "grep -A3 '^\\[mcp_servers.romeo-web\\]' '$cpd' | grep -q 'rustxng-v0.28.0-x86_64-unknown-linux-musl mcp' && grep -q '$DSH_ROMEO_SOCKET' '$cpd'"
check "--codex-profile --web on: time for a slow login" grep -q '^startup_timeout_sec = 60$' "$cpd"
check "--codex-profile --web on: said" has "Web search: the MCP server romeo-web"
DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off DSH_ROMEO_WEB=off run --codex-profile
check "--codex-profile --web off: no romeo-web" bash -c "! grep -q mcp_servers '$cpd'"
# --claude-desktop with --web on: the romeo-web MCP server in Claude Desktop's config and Claude Code's
# (a fake claude records its call; the real configs are never touched).
cd_conf=$T/claude-desktop/claude_desktop_config.json
mkdir -p "$(dirname "$cd_conf")"; printf '{"preferences": {"keep": true}}\n' >"$cd_conf"
printf '#!/bin/sh\necho "$*" >>"%s"\n[ "$2" = get ] && exit 1\nexit 0\n' "$T/claude-calls" >"$T/fake-claude"; chmod +x "$T/fake-claude"
export DSH_ROMEO_CLAUDE_DESKTOP_CONFIG=$cd_conf DSH_ROMEO_CLAUDE_BIN=$T/fake-claude
DSH_ROMEO_CLAUDE_MCP= DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off run --web on --claude-desktop --launch </dev/null
check "--claude-desktop --web on: Claude's romeo-web off by default" bash -c "! grep -q romeo-web '$cd_conf'"
DSH_ROMEO_CLAUDE_MCP=ask DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off run --web on --claude-desktop --launch </dev/null
check "--claude-desktop --web on: no terminal, nothing written" bash -c "! grep -q romeo-web '$cd_conf'"
check "--claude-desktop --web on: says how to add it" has "run dsh-romeo --claude-desktop in a terminal to add it"
DSH_ROMEO_CLAUDE_MCP=yes DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off run --web on --claude-desktop --launch
check "--claude-desktop --web on: romeo-web in Claude Desktop's config" node -e 'const d=require(process.argv[1]); process.exit(d.mcpServers["romeo-web"].args.at(-1).endsWith("rustxng-v0.28.0-x86_64-unknown-linux-musl mcp") && d.preferences.keep ? 0 : 1)' "$cd_conf"
check "--claude-desktop --web on: the config copied before" test -f "$cd_conf.before-dsh-romeo"
check "--claude-desktop --web on: over this SSH connection's socket" node -e 'const d=require(process.argv[1]); process.exit(d.mcpServers["romeo-web"].args.includes(process.argv[2]) ? 0 : 1)' "$cd_conf" "$DSH_ROMEO_SOCKET"
check "--claude-desktop --web on: added to Claude Code, user scope" grep -q "^mcp add --scope user romeo-web -- .*ssh .* mcp" "$T/claude-calls"
check "--claude-desktop --web on: said in the settings" has "Web search           the MCP server romeo-web"
DSH_ROMEO_CLAUDE_MCP=no DSH_ROMEO_VOICE=off DSH_ROMEO_WEB=off run --claude-desktop --launch
check "--claude-desktop --web off: no web search line" lacks "Web search           the MCP server"
export DSH_ROMEO_CLAUDE_DESKTOP_CONFIG=$T/claude-desktop-unused.json DSH_ROMEO_CLAUDE_BIN=''
check "--web on: dsh still starts" grep -q "args: headless --patch .* web" "$FAKE_ROMEO_STATE/dsh-call"
DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off run headless "web again"
check "--web remembered, not installed twice" bash -c 'grep -q "web search ready" <<<"$1" && ! grep -q "installed on ROMEO" <<<"$1"' _ "$out"
out=$(cd "$T" && node --input-type=module -e "
  const m = await import(process.argv[1])
  let p; m.apply({ web: { registerSearchProvider: (x) => { p = x } } }, { host: 'romeo', socket: process.argv[2], binary: '~/.dsh-romeo/rustxng/rustxng-v0.28.0-x86_64-unknown-linux-musl' })
  const r = await p.search({ query: 'vllm dcp' })
  console.log(JSON.stringify(r))" "$ROOT/share/web-search-romeo.mjs" "$DSH_ROMEO_SOCKET" 2>&1)
check "web plugin: results through ssh + rustxng mcp" has '"url":"https://example.org/a","title":"A for vllm dcp","snippet":"first"'
check "web plugin: duplicates dropped" bash -c '[ "$(grep -o example.org/a <<<"$1" | wc -l | tr -d " ")" = 1 ]' _ "$out"
out=$(cd "$T" && FAKE_ROMEO_UNREACHABLE=1 node --input-type=module -e "
  const m = await import(process.argv[1])
  let p; m.apply({ web: { registerSearchProvider: (x) => { p = x } } }, { binary: 'x' })
  try { await p.search({ query: 'q' }) } catch (e) { console.log(e.message) }" "$ROOT/share/web-search-romeo.mjs" 2>&1)
check "web plugin: a closed SSH connection, said" has "SSH connection to ROMEO is closed"
DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off run --status
check "status: web search row" has "web  *on  *RustXNG on the ROMEO login node"
mkdir -p "$T/dsh-home-web"; printf '%s\n' '- id: web' '  config: { searchProvider: searxng }' >"$T/dsh-home-web/cordis.patch.yml"
DSH_HOME=$T/dsh-home-web DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off run headless "override"
check "--web on: a web row in ~/.dsh/cordis.patch.yml, said" has "cordis.patch.yml sets dsh's web search itself"
DSH_HOME=$T/dsh-home-web DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off run --doctor
check "--doctor: the overriding web row, a warning" has "web row  *warning"
rm -f "$FAKE_ROMEO_HOME/.dsh-romeo/rustxng/rustxng-v0.28.0-x86_64-unknown-linux-musl"
DSH_ROMEO_RUSTXNG_SHA256=0000 DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off run headless "bad sum"
check "--web on, checksum mismatch: not installed, said" has "web search unavailable: RustXNG on ROMEO: checksum mismatch"
check "--web on, checksum mismatch: dsh starts without it" grep -q "args: headless --patch .* bad sum" "$FAKE_ROMEO_STATE/dsh-call"
check "--web on, checksum mismatch: no binary left" test ! -e "$FAKE_ROMEO_HOME/.dsh-romeo/rustxng/rustxng-v0.28.0-x86_64-unknown-linux-musl"
DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off run --web off headless "no web"
check "--web off: not in the overlay" bash -c "! grep -q dsh-romeo-rustxng '$overlay'"
cp "$T/jobs.saved2" "$FAKE_ROMEO_STATE/jobs"
unset DSH_ROMEO_RUSTXNG_URL DSH_ROMEO_RUSTXNG_SHA256
check "minutes of Slurm durations" bash -c 'eval "$(sed -n "/^minutes_of()/,/^}/p" "$1")"; [ "$(minutes_of 1-02:03:04)" = 1563 ] && [ "$(minutes_of 12:00)" = 12 ] && [ "$(minutes_of 2:00:00)" = 120 ] && [ "$(minutes_of N/A)" = 0 ]' _ "$ROOT/bin/dsh-romeo"
run --help
check "--help: the everyday commands first" has "^Every day"
check "--help: what to run when something is wrong" has "dsh-romeo --doctor"
run --doctor
check "--doctor: the weights checked" has "weights .*ok .*DeepSeek-V4.1-Flash-1017"

for f in "$ROOT/bin/dsh-romeo" "$ROOT/install.sh" "$ROOT/share/rustxng-install.sh" "$ROOT"/share/{estimate,maint,history,clean,top,watch,at}.sh "$ROOT/share/optional-plugins.sh" "$ROOT/share/gateway/start.sh" "$HERE/run.sh" "$SKILL/scripts/env.sh"; do
  out=$(bash -n "$f" 2>&1); check "syntax: $(basename "$f")" test -z "$out"
done
out=$(node --check "$ROOT/share/usage-cost.mjs" 2>&1); check "syntax: usage-cost.mjs" test -z "$out"
cat_out=$(node "$ROOT/share/codex-catalog.mjs" "$ROOT/share/codex/prompt.md" 'dsh-ergo-1m|Amazon-Ergo|1048576|text,image' 2>&1)
check "codex catalog: Codex's format, the real window, images, listed, the prompt" python3 -c "import json, sys; m = json.loads(sys.argv[1])['models'][0]; sys.exit(0 if m['slug'] == 'dsh-ergo-1m' and m['context_window'] == 1048576 and m['input_modalities'] == ['text', 'image'] and m['visibility'] == 'list' and m['default_reasoning_level'] == 'max' and m['model_messages']['instructions_template'].startswith('You are a coding agent') else 1)" "$cat_out"
out=$(python3 -c "import ast, sys; ast.parse(open(sys.argv[1]).read())" "$ROOT/share/vision/bridge.py" 2>&1); check "syntax: vision/bridge.py" test -z "$out"
out=$(bash -n "$ROOT/share/vision/start.sh" 2>&1); check "syntax: vision/start.sh" test -z "$out"
# ---------------------------------------------------------------- planning and running the jobs
DS=dsh-deepseek-v4.1-flash-1017-1m
export DSH_ROMEO_MODELS=deepseek DSH_ROMEO_VOICE=off   # whatever earlier tests remembered
rm -f "$FAKE_ROMEO_STATE/jobs" "$FAKE_ROMEO_STATE/pending" "$FAKE_ROMEO_STATE/sacct"
# --estimate: shorter jobs that start sooner, a ROMEO stop in the way.
FAKE_ETA=7200 FAKE_SHORT=1 run --estimate
check "--estimate: the longest job that starts now" has "a shorter job starts now  *up to 4 h 30 min DSH_ROMEO_TIME=04:30:00 dsh-romeo --launch"
check "--estimate: --watch offered while it waits" has "dsh-romeo --estimate --watch"
# Why it waits: free nodes, other projects first, the project's GPUs held by another member.
DSH_ROMEO_MODELS=kimi+deepseek FAKE_ETA_FULL=7200 run --estimate
check "--estimate: why, the free nodes" has "why it waits  *· not enough free GPU nodes: these models need 10 together, 9 are free, the others are busy"
check "--estimate: why, together" has "each model alone would start sooner: they must all run at once for dsh"
check "--estimate: another choice of models" has "other models  *Kimi-K3.1-Pro alone starts now: dsh-romeo --models kimi --launch"
echo "4|gres/gpu:4|90000|r999" >"$FAKE_ROMEO_STATE/queue-ahead"
DSH_ROMEO_MODELS=kimi+deepseek FAKE_FAIRSHARE=0.05 run --estimate
check "--estimate: why, other projects first" has "1 GPU jobs of other projects (16 GPUs) wait with a higher priority: your project used ROMEO a lot lately (fair-share 0.05 of 1)"
rm -f "$FAKE_ROMEO_STATE/queue-ahead"
echo "alice|RUNNING|6|gres/gpu:4|$(date -r $(($(date +%s) + 5400)) +%Y-%m-%dT%H:%M:%S 2>/dev/null || date -d '+90 min' +%Y-%m-%dT%H:%M:%S)" >"$FAKE_ROMEO_STATE/project-jobs"
DSH_ROMEO_MODELS=kimi+deepseek FAKE_IDLE=12 run --estimate
check "--estimate: why, the project's GPUs" has "project r000000 has 60 GPUs for all its members: alice 24 now, 36 left, these models need 40; enough is free when their jobs end"
check "--estimate: the project's limit sets the time" has "all 2 models running  .*~[0-9:]* · in 1 h [23][90] min"
rm -f "$FAKE_ROMEO_STATE/project-jobs"
DSH_ROMEO_MODELS=kimi+deepseek FAKE_IDLE=12 run --estimate
check "--estimate: no why when it starts now" lacks "why it waits"
run --estimate --now
check "--estimate: an unknown argument refused" has "--estimate takes --watch or nothing"
run --estimate
check "--estimate: no shorter line when 8 h starts now" lacks "shorter jobs"
iso() { date -r "$1" +%Y-%m-%dT%H:%M:%S 2>/dev/null || date -d "@$1" +%Y-%m-%dT%H:%M:%S; }
now=$(date +%s)
{ echo "ReservationName=training StartTime=$(iso $((now + 3600))) EndTime=$(iso $((now + 7200))) Duration=01:00:00 Nodes=romeo-a[001-030] NodeCnt=30 Flags=FLEX Groups=r1 State=INACTIVE Comment=r1"
  echo "ReservationName=stop StartTime=$(iso $((now + 3 * 3600))) EndTime=$(iso $((now + 27 * 3600))) Duration=1-00:00:00 Nodes=romeo-a[001-058],romeo-c[001-040] NodeCnt=98 Flags=SPEC_NODES,ALL_NODES Groups=romeoadmin State=INACTIVE Comment=Prevision Arret GPFS"
} >"$FAKE_ROMEO_STATE/reservations"
run --estimate
check "--estimate: the ROMEO stop" has "ROMEO stop  *.* → .* (Prevision Arret GPFS)"
check "--estimate: what fits before it" has "a job of 8 h cannot end before it, so Slurm holds it until after; 2 h 30 min fits: DSH_ROMEO_TIME=02:30:00 dsh-romeo --launch"
check "--estimate: a training is not a stop" lacks "training"
DSH_ROMEO_TIME=02:00:00 run --estimate
check "--estimate: a job ending before the stop" has "a job of 2 h launched now ends before it"
DSH_ROMEO_TIME=02:00:00 run --launch
check "--launch: a job ending before the stop, no warning" lacks "cannot end before it"
run --stop
run --launch </dev/null
check "--launch: warns of the stop" has "ROMEO stops .*: a job of 8 h cannot end before it, so it would wait until"
check "--launch: says what fits" has "DSH_ROMEO_TIME=02:30:00 dsh-romeo --launch   2 h 30 min, ends before it"
check "--launch: not in a terminal, launched anyway" grep -q "$DS" "$FAKE_ROMEO_STATE/jobs"
run --stop
rm -f "$FAKE_ROMEO_STATE/reservations" "$FAKE_ROMEO_STATE/jobs"

# --history: waited, loaded, ran, how each ended; the loading times --estimate then uses.
mkdir -p "$FAKE_ROMEO_HOME/.romeollmtool/logs" "$FAKE_ROMEO_HOME/.dsh-romeo"
{ echo "900100|romeollmtool-$DS|$(iso $((now - 7200)))|$(iso $((now - 7080)))|$(iso $((now - 60)))|CANCELLED by 1|billing=1,gres/gpu=8"
  echo "900101|romeollmtool-$DS|$(iso $((now - 600)))|Unknown|Unknown|PENDING|billing=1,gres/gpu=8"
} >"$FAKE_ROMEO_STATE/history"
printf '%s\n' "$(iso $((now - 6600)) | tr T ' '),123 INFO scripts.py:1 -- Ray runtime started." "INFO:     Application startup complete." >"$FAKE_ROMEO_HOME/.romeollmtool/logs/slurm-900100.err"
echo "$((now - 60)) stopped 900100 idle 60" >"$FAKE_ROMEO_HOME/.dsh-romeo/watch.log"
run --history
check "--history: a job, its wait, loading, run" has "900100  *DeepSeek-V4.1-Flash-1017 .* 2 min  *8 min  *1 h 57 min  *15.6  *stopped after 60 min idle"
check "--history: a queued job" has "900101  *DeepSeek-V4.1-Flash-1017 .* 10 min+ .*queued"
check "--history: typical loading" has "DeepSeek-V4.1-Flash-1017  *waits 2 min  *loads in ~8 min (1 starts), medians"
check "--history: GPU hours" has "GPU hours  *16"
run --history 0
check "--history 0: refused" has "--history takes a number of days"
run --estimate
check "--estimate: loading from your starts" has "ready in dsh  *~[0-9:]* · in [89] min (DeepSeek-V4.1-Flash-1017 loads in ~8 min, your last 1 start)"

# --usage: GPU hours, then the month's dsh tokens at the providers' API prices (from a fixture of
# dsh's session projection cache, so the real ~/.dsh is never read).
usage_home=$T/dsh-usage
usage_proj=$usage_home/storages/session_projcache/sessions
mkdir -p "$usage_proj"
now_ms=$(($(date +%s) * 1000))
old_ms=$((now_ms - 40 * 86400 * 1000))
usage_session() {  # $1 file, $2 provider, $3 model, $4 input, $5 output, $6 epoch ms
  printf '{"version":7,"record":{"identity":{"formatVersion":4,"createdAt":%s},"rows":{"modelSelection":{"ver":3,"val":{"lastUsed":{"provider":"%s","model":"%s"}}},"tokenUsage":{"ver":2,"val":{"totals":{"uncachedInputTokens":%s,"outputTokens":%s,"cacheReadTokens":0,"cacheWriteTokens":0}}},"sessionListMetadata":{"ver":1,"val":{"lastPromptAt":%s}}}}}\n' \
    "$6" "$2" "$3" "$4" "$5" "$6" >"$usage_proj/$1.json"
}
usage_session deepseek romeo dsh-deepseek-v4.1-flash-1017-1m 10000000 1000000 "$now_ms"
usage_session kimi romeo dsh-kimi-k3.1-pro-1m 2000000 100000 "$now_ms"
usage_session old romeo dsh-deepseek-v4.1-flash-1017-1m 100000000 10000000 "$old_ms"
usage_session other deepseek deepseek-flash 50000000 5000000 "$now_ms"
usage_session own romeo my-own-fiche 70000000 7000000 "$now_ms"   # a model with no known price
# No lastPromptAt: its createdAt must date it.
printf '{"version":7,"record":{"identity":{"formatVersion":4,"createdAt":%s},"rows":{"modelSelection":{"ver":3,"val":{"lastUsed":{"provider":"romeo","model":"dsh-deepseek-v4.1-flash-1017-1m"}}},"tokenUsage":{"ver":2,"val":{"totals":{"uncachedInputTokens":1000000,"outputTokens":0,"cacheReadTokens":0,"cacheWriteTokens":0}}}}}}\n' "$now_ms" >"$usage_proj/fallback.json"
echo 'not json' >"$usage_proj/corrupt.json"
DSH_HOME=$usage_home run --usage
check "--usage: yours" has "you  *353 GPU-h  *32 % of the project"
check "--usage: the project" has "project r000000  *1075 GPU-h  *2 members used GPUs this month"
check "--usage: no cap in Slurm" has "limit  *none in Slurm"
check "--usage: dsh-romeo's jobs" has "dsh-romeo, 30 days  *16 GPU-h  *DeepSeek 16"
check "--usage: tokens cost, both models" has 'tokens, this month  *~\$9.50  * 13M in, 1.1M out'
check "--usage: DeepSeek's tokens" has 'DeepSeek-V4.1-Flash-1017  *~\$4.50  *11M in, 1M out at \$0.30/\$1.20 per M'
check "--usage: Kimi's tokens" has 'Kimi-K3.1-Pro  *~\$5.00  *2M in, 100K out at \$2/\$10 per M'
check "--usage: last month's sessions excluded" lacks "111M in"
check "--usage: other providers excluded" lacks "61M in"
check "--usage: a model with no known price excluded" lacks "77M in"
check "--usage: a corrupt cache skipped" has 'tokens, this month  *~\$9.50'
echo "900200 $DS $(date +%s)" >"$FAKE_ROMEO_STATE/jobs"
FAKE_GPU_MINUTES_CAP=120000 FAKE_ELAPSED=1:00:00 FAKE_LEFT=7:00:00 DSH_HOME=$usage_home run --usage
check "--usage: an hours cap" has "limit  *2000 GPU-h  *53 % used"
check "--usage: running now" has "running now  *8 GPUs  *8 GPU-h so far, 64 GPU-h if they run to the end"
check "--usage: tokens with a running job" has 'tokens, this month  *~\$9.50'
# One model: no total row, the model's own price in the note.
one_home=$T/dsh-usage-one
mkdir -p "$one_home/storages/session_projcache/sessions"
cp "$usage_proj/deepseek.json" "$one_home/storages/session_projcache/sessions/"
DSH_HOME=$one_home run --usage
check "--usage: one model, its price" has 'DeepSeek-V4.1-Flash-1017  *~\$4.20  *10M in, 1M out at \$0.30/\$1.20 per M'
check "--usage: one model, no total row" lacks "tokens, this month"
ergo_home=$T/dsh-usage-ergo
mkdir -p "$ergo_home/storages/session_projcache/sessions"
usage_proj=$ergo_home/storages/session_projcache/sessions usage_session ergo romeo dsh-ergo-1m 10000000 1000000 "$now_ms"
DSH_HOME=$ergo_home run --usage
check "--usage: Ergo at Bedrock's price" has 'Amazon-Ergo  *~\$13.00  *10M in, 1M out at \$1/\$3 per M'
DSH_HOME=$one_home DSH_ROMEO_PRICE_DEEPSEEK=1/2/0/0 run --usage
check "--usage: a price override" has 'DeepSeek-V4.1-Flash-1017  *~\$12.00  *10M in, 1M out at \$1/\$2 per M'
DSH_HOME=$one_home DSH_ROMEO_PRICE_DEEPSEEK=1/2/0 run --usage
check "--usage: a bad price refused" has "DSH_ROMEO_PRICE_DEEPSEEK: four numbers"
check "--usage: a bad price exits 1" test "$code" = 1
DSH_HOME=$usage_home DSH_ROMEO_PRICE_KIMI=1/2/0/0 run --usage
check "--usage: a Kimi price override" has 'Kimi-K3.1-Pro  *~\$2.20  *2M in, 100K out at \$1/\$2 per M'
DSH_HOME=$usage_home DSH_ROMEO_PRICE_KIMI=x/2/0/0 run --usage
check "--usage: a bad Kimi price refused" has "DSH_ROMEO_PRICE_KIMI: four numbers"
check "--usage: a bad Kimi price exits 1" test "$code" = 1
check "--usage: the Kimi hint's default" has "DSH_ROMEO_PRICE_KIMI=2/10/0.2/0"
# Cached input is priced at its own rate when a gateway reports it.
cache_home=$T/dsh-usage-cache
mkdir -p "$cache_home/storages/session_projcache/sessions"
printf '{"version":7,"record":{"identity":{"formatVersion":4,"createdAt":%s},"rows":{"modelSelection":{"ver":3,"val":{"lastUsed":{"provider":"romeo","model":"dsh-deepseek-v4.1-flash-1017-1m"}}},"tokenUsage":{"ver":2,"val":{"totals":{"uncachedInputTokens":0,"outputTokens":0,"cacheReadTokens":10000000,"cacheWriteTokens":0}}},"sessionListMetadata":{"ver":1,"val":{"lastPromptAt":%s}}}}}\n' "$now_ms" "$now_ms" >"$cache_home/storages/session_projcache/sessions/cached.json"
DSH_HOME=$cache_home run --usage
check "--usage: cached input at its own rate" has 'DeepSeek-V4.1-Flash-1017  *~\$0.06  *10M in, 0 out at \$0.30 in, \$1.20 out, \$0.006 cache read, \$0 cache write per M'
DSH_HOME=$T/dsh-usage-none run --usage
check "--usage: no dsh sessions, no API price" lacks "per M"
check "--usage: no dsh sessions, GPU hours still" has "you  *353 GPU-h"

# --top: one snapshot when not in a terminal, with tokens/s from two rounds.
mkdir -p "$FAKE_ROMEO_HOME/.romeollmtool/stats"; echo '{"fiche_id": "x"}' >"$FAKE_ROMEO_HOME/.romeollmtool/stats/requests-$(date +%Y-%m-%d).jsonl"
run --top
check "--top: a running job's counters" has "DeepSeek-V4.1-Flash-1017  *900200  *3  *1  *[0-9][0-9]*  *25 %  *7 h 59 min"
check "--top: the last request" has "last request"
rm -f "$FAKE_ROMEO_STATE/jobs"
run --top
check "--top: nothing running" has "no model job running"

# The watcher: idle stop, relay, the GPU limit.
watch() { HOME=$FAKE_ROMEO_HOME USER=demo bash "$ROOT/share/watch.sh" "$FAKE/romeollmtool" r000000 08:00:00 "$@"; }
echo "900300 $DS $(date +%s)" >"$FAKE_ROMEO_STATE/jobs"
: >"$FAKE_ROMEO_HOME/.dsh-romeo/watch.log"
out=$(watch 0 off 40 g1 "$DS" 2>&1)
check "watcher: idle, the jobs stopped" grep -q "stopped 900300 idle 0" "$FAKE_ROMEO_HOME/.dsh-romeo/watch.log"
check "watcher: idle, nothing left" bash -c "! grep -q . '$FAKE_ROMEO_STATE/jobs'"
echo "900301 $DS $(date +%s)" >"$FAKE_ROMEO_STATE/jobs"
( FAKE_LEFT=0:20:00 FAKE_ELAPSED=7:40:00 watch off on 40 g2 "$DS" >/dev/null 2>&1 & )
for _ in $(seq 1 50); do grep -q relay "$FAKE_ROMEO_HOME/.dsh-romeo/watch.log" && break; sleep 0.2; done
echo stopped >"$FAKE_ROMEO_HOME/.dsh-romeo/watch.gen"
check "watcher: relay, the next job launched" grep -q "relay $DS 900301 9" "$FAKE_ROMEO_HOME/.dsh-romeo/watch.log"
check "watcher: relay, two jobs" test "$(grep -c . "$FAKE_ROMEO_STATE/jobs")" -ge 2
sleep 1.5
echo "900302 $DS $(date +%s)" >"$FAKE_ROMEO_STATE/jobs"
( FAKE_LEFT=0:20:00 FAKE_ELAPSED=7:40:00 FAKE_GPU_LIMIT=8 watch off on 40 g3 "$DS" >/dev/null 2>&1 & )
for _ in $(seq 1 50); do grep -q no-relay "$FAKE_ROMEO_HOME/.dsh-romeo/watch.log" && break; sleep 0.2; done
echo stopped >"$FAKE_ROMEO_HOME/.dsh-romeo/watch.gen"
check "watcher: no relay over the GPU limit" grep -q "no-relay $DS 900302 over your limit of 8 GPUs (8 held, 8 more)" "$FAKE_ROMEO_HOME/.dsh-romeo/watch.log"
sleep 1.5
( FAKE_LEFT=0:20:00 FAKE_ELAPSED=0:10:00 watch off on 40 g4 "$DS" >/dev/null 2>&1 & )
sleep 2.5
echo stopped >"$FAKE_ROMEO_HOME/.dsh-romeo/watch.gen"
check "watcher: a young job is not relayed" test "$(grep -c " relay $DS 900302" "$FAKE_ROMEO_HOME/.dsh-romeo/watch.log")" = 0
rm -f "$FAKE_ROMEO_STATE/jobs"
echo "$(date +%s) stopped 900300 idle 60" >"$FAKE_ROMEO_HOME/.dsh-romeo/watch.log"
echo "romeollmtool-$DS 900300|CANCELLED by 1|$(iso "$now")|romeo-a031|0:0" >"$FAKE_ROMEO_STATE/sacct"
run --status
check "--status: the last job stopped for lack of requests" has "no job .*(last one: stopped at [0-9:]* after 60 min without requests (DSH_ROMEO_IDLE_STOP=off))"
check "--status: the watcher's last action" has "last: jobs stopped at [0-9:]* after 60 min without requests"
rm -f "$FAKE_ROMEO_STATE/sacct"
DSH_ROMEO_IDLE_STOP=45 run --launch
check "--launch: the watcher started" has "watcher on ROMEO: stops the jobs after 45 min without requests"
check "--launch: status.json for the badge" grep -q '"idle":"45"' "$DSH_ROMEO_CONFIG_DIR/status.json"
check "--launch: status.json, the loading time" grep -q '"load":480' "$DSH_ROMEO_CONFIG_DIR/status.json"
run --stop

# The planned launch (share/at.sh): waits until its time, launches, hands over to the watcher.
atl() { HOME=$FAKE_ROMEO_HOME USER=demo bash "$ROOT/share/at.sh" "$FAKE/romeollmtool" r000000 08:00:00 "$@"; }
rm -f "$FAKE_ROMEO_STATE/jobs" "$FAKE_ROMEO_HOME/.dsh-romeo/at.log"
echo "p1 0 0 $DS" >"$FAKE_ROMEO_HOME/.dsh-romeo/at.plan"
start=$(date +%s)
atl $((start + 2)) 1 p1 off off 40 "$DS" dsh-whisper-large-v3-turbo >/dev/null 2>&1
check "planned launch: waits until its time" test $(($(date +%s) - start)) -ge 1
check "planned launch: the agent's job launched" grep -q " at $DS 9" "$FAKE_ROMEO_HOME/.dsh-romeo/at.log"
check "planned launch: one job of each other fiche" grep -q " at dsh-whisper-large-v3-turbo 9" "$FAKE_ROMEO_HOME/.dsh-romeo/at.log"
check "planned launch: the plan removed once done" test ! -e "$FAKE_ROMEO_HOME/.dsh-romeo/at.plan"
atl $(($(date +%s) - 1)) 2 p2 off off 40 "$DS" >/dev/null 2>&1
check "planned launch: a fiche with a job gets none (a --launch meanwhile)" test "$(grep -c " at $DS " "$FAKE_ROMEO_HOME/.dsh-romeo/at.log")" = 1
rm -f "$FAKE_ROMEO_STATE/jobs"; : >"$FAKE_ROMEO_HOME/.dsh-romeo/at.log"
( atl $(($(date +%s) + 3)) 1 p3 off off 40 "$DS" >/dev/null 2>&1 & )
sleep 1; echo stopped >"$FAKE_ROMEO_HOME/.dsh-romeo/at.gen"; sleep 3.5
check "planned launch: --stop (or a newer plan) ends it, nothing launched" test ! -s "$FAKE_ROMEO_HOME/.dsh-romeo/at.log"
( atl $(($(date +%s) - 1)) 1 p4 45 off 40 "$DS" >/dev/null 2>&1 & )
for _ in $(seq 1 30); do [ "$(cat "$FAKE_ROMEO_HOME/.dsh-romeo/watch.gen" 2>/dev/null)" = p4 ] && break; sleep 0.2; done
check "planned launch: the watcher takes over, its idle stop from the jobs' start" grep -qx p4 "$FAKE_ROMEO_HOME/.dsh-romeo/watch.gen"
echo stopped >"$FAKE_ROMEO_HOME/.dsh-romeo/watch.gen"
rm -f "$FAKE_ROMEO_STATE/jobs"

# dsh-romeo --launch --at: planned on ROMEO, nothing submitted now, dsh not opened.
later=$(python3 -c 'import time; print(time.strftime("%H:%M", time.localtime(time.time() + 3 * 3600)))')
rm -f "$FAKE_ROMEO_STATE/dsh-call"
run --launch --at "$later"
check "--at: planned" has "launch planned .*ready ~$later"
check "--at: the submission time, its loading time before" has "submitted at [0-9:]* on ROMEO"
check "--at: no job now" test ! -s "$FAKE_ROMEO_STATE/jobs"
check "--at: dsh not opened" test ! -e "$FAKE_ROMEO_STATE/dsh-call"
check "--at: the plan on ROMEO" grep -q " $DS" "$FAKE_ROMEO_HOME/.dsh-romeo/at.plan"
check "--at: exit 0" test "$code" = 0
run --status
check "--status: the planned launch" has "launch  *planned  *submitted at [0-9:]*, ready ~$later"
run headless x
check "start before the plan's time: says when, not 'no model job'" has "no model job yet: launch planned at [0-9:]*, ready ~$later"
run --stop
check "--stop: the plan cancelled" has "planned launch cancelled"
check "--stop: no plan left" test ! -e "$FAKE_ROMEO_HOME/.dsh-romeo/at.plan"
run --status
check "--status: no plan after --stop" lacks "planned"
run --at 8h30 --launch
check "--at 8h30: understood, --launch implied" has "launch planned"
run --stop
run --launch --at 25:00
check "--at: a wrong time refused" has "--at takes a time of day, HH:MM, not '25:00'"
check "--at: a wrong time, nothing planned" test ! -e "$FAKE_ROMEO_HOME/.dsh-romeo/at.plan"
run --launch --at "$later" --desktop
check "--at with --desktop: refused, says what then" has "--at only plans the launch: then dsh-romeo --desktop opens it"
soon=$(python3 -c 'import time; print(time.strftime("%H:%M", time.localtime(time.time() + 120)))')
run --launch --at "$soon" headless x
check "--at with a command: refused" has "--at only plans the launch"
run --launch --at "$soon"
check "--at too close: launched now" has "is too close to plan"
check "--at too close: the job submitted" has "model job 9[0-9]* submitted"
run --stop
check "--stop: the watcher told to end" grep -qx stopped "$FAKE_ROMEO_HOME/.dsh-romeo/watch.gen"
DSH_ROMEO_IDLE_STOP=soon run --launch
check "--launch: a wrong DSH_ROMEO_IDLE_STOP said" has "DSH_ROMEO_IDLE_STOP: minutes or off, not 'soon'"
run --stop

# --clean: old job logs on ROMEO, never a queued job's.
L=$FAKE_ROMEO_HOME/.romeollmtool/logs
for f in slurm-800001.out slurm-800001.err slurm-800002.err slurm-900400.err; do echo log >"$L/$f"; touch -t 202501010000 "$L/$f"; done
echo "900400 $DS $(date +%s)" >"$FAKE_ROMEO_STATE/jobs"
run --clean </dev/null
check "--clean: lists the old logs" has "3 job logs older than 30 days"
check "--clean: not in a terminal, nothing deleted" test -f "$L/slurm-800001.out"
run --clean --yes
check "--clean --yes: deleted" has "3 job logs deleted"
check "--clean --yes: the old logs gone" test ! -e "$L/slurm-800001.err"
check "--clean --yes: a queued job's log kept" test -f "$L/slurm-900400.err"
run --clean
check "--clean: nothing left to delete" has "no job log older than 30 days"
rm -f "$FAKE_ROMEO_STATE/jobs"

# --doctor --fix: a missing fiche copied again.
rm -f "$FAKE_ROMEO_HOME/.romeollmtool/configs/$DS.yaml"
run --doctor
check "--doctor: a missing fiche" has "fiche  *failed  *$DS is not on ROMEO"
check "--doctor: says --fix" has "dsh-romeo --doctor --fix repairs what it can"
run --doctor --fix
check "--doctor --fix: the fiche copied" has "fiche  *fixed  *$DS copied to ROMEO"
check "--doctor --fix: the fiche is back" test -f "$FAKE_ROMEO_HOME/.romeollmtool/configs/$DS.yaml"
run --doctor --now
check "--doctor: an unknown argument refused" has "--doctor takes --fix or nothing"

# --switch: the desktop app switches without a restart; the Web UI on its next start.
run --switch
check "--switch without a job: says --launch" has "no model job on ROMEO"
echo "900600 $DS 0" >"$FAKE_ROMEO_STATE/jobs"
rm -f "$FAKE_ROMEO_STATE/app-running"
run --switch
check "--switch, no dsh running: the next start" has "the next dsh-romeo start uses DeepSeek-V4.1-Flash-1017"
check "--switch: the overlay for the Web UI written" grep -q "dsh-deepseek-v4.1-flash-1017-1m" "$DSH_ROMEO_CONFIG_DIR/dsh.patch.yml"
if [ "$(uname)" = Darwin ]; then
  # The app runs on DeepSeek; --switch to kimi+deepseek rewrites its patch, no restart.
  mkdir -p "$T/home5"
  HOME=$T/home5 run --desktop
  echo "900601 dsh-kimi-k3.1-pro-1m 0" >>"$FAKE_ROMEO_STATE/jobs"
  HOME=$T/home5 DSH_ROMEO_MODELS=kimi+deepseek run --switch
  check "--switch: the app switched without a restart" has "DeepSeek Harness switched to Kimi-K3.1-Pro, subagents on DeepSeek-V4.1-Flash-1017"
  check "--switch: no restart" lacks "restarting DeepSeek Harness"
  check "--switch: the app's patch on Kimi" grep -q "dsh-kimi-k3.1-pro-1m" "$T/home5/.dsh/profiles/desktop/cordis.patch.yml"
  HOME=$T/home5 DSH_ROMEO_MODELS=kimi+deepseek run --switch
  check "--switch again: nothing to change" has "already on these models"
  rm -f "$FAKE_ROMEO_STATE/app-running"
fi
rm -f "$FAKE_ROMEO_STATE/jobs"

out=$(node "$ROOT/share/plugins/dsh-romeo-status/test/describe.test.mjs" 2>&1); check "dsh-romeo-status: its tests" has "passed"

if command -v shellcheck >/dev/null; then
  out=$(shellcheck -S warning "$ROOT/bin/dsh-romeo" "$ROOT"/share/{estimate,maint,history,clean,top,watch,at}.sh "$ROOT/install.sh" "$ROOT/share/optional-plugins.sh" "$ROOT/share/gateway/start.sh" 2>&1); check "shellcheck" test -z "$out"
  out=$(shellcheck -S warning -s bash "$SKILL/scripts/env.sh" 2>&1); check "shellcheck: skill env.sh" test -z "$out"
fi

out=$(DSH_ROMEO_RLT_CHECK=/bin/sh bash "$ROOT/install.sh" --yes 2>&1); code=$?
check "install.sh on ROMEO: says to run it on your computer" has "run install.sh on your own computer"
check "install.sh on ROMEO: exit 1" test "$code" = 1
out=$(bash "$ROOT/install.sh" --search-engine foo 2>&1); code=$?
check "install.sh --search-engine: unknown engine refused" bash -c "[ $code = 2 ] && grep -q 'searxng or rustxng' <<<\"\$1\"" _ "$out"
out=$(bash "$ROOT/install.sh" --help 2>&1)
check "install.sh --help: RustXNG option listed" has "--search-engine rustxng"
check "install.sh: RustXNG pinned by digest" grep -q "rustxng:0.28.0@sha256:" "$ROOT/install.sh"

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
