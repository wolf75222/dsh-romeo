#!/bin/bash
# start.sh PORT UPSTREAM VISION_MODEL LABEL TEXT_ONLY_MODEL... (run on a ROMEO login node by dsh-romeo)
#
# The vision bridge (bridge.py next to this script) on 127.0.0.1:PORT, in front of the gateway
# UPSTREAM: the images of a request for a TEXT_ONLY_MODEL are described by VISION_MODEL. Already
# running with the same settings: nothing to do; other settings: restarted. Each stops after 24
# hours; it holds no key and starts no job. Prints why when it does not start (exit 1).
PORT=${1:?port}
UPSTREAM=${2:?upstream}
VISION=${3:?vision model}
LABEL=${4:?label}
shift 4
D=$(cd "$(dirname "$0")" && pwd)
PY=${ROMEOLLMTOOL_PYTHON:-/apps/romeotools/romeollmtool/venv/bin/python3.9}
PATTERN="[b]ridge.py --port $PORT "

want=$(printf '%s\n' "$UPSTREAM" "$VISION" "$@" | sort | tr '\n' ' ')
have() {  # the running bridge's settings, empty when none answers
  curl -s -m 3 "http://127.0.0.1:$PORT/dsh-romeo-vision" 2>/dev/null \
    | "$PY" -c 'import json, sys; d = json.load(sys.stdin); print(" ".join(sorted([d["upstream"], d["vision_model"]] + d["text_only"])) + " ")' 2>/dev/null
}
listening() { ss -ltnH "sport = :$PORT" 2>/dev/null | grep -q .; }
mine() { ss -ltnpH "sport = :$PORT" 2>/dev/null | grep -q 'pid='; }

[ -x "$PY" ] || { echo "romeollmtool's Python not found at $PY" >&2; exit 1; }
[ "$(have)" = "$want" ] && exit 0
pkill -u "$USER" -f "$PATTERN" 2>/dev/null && sleep 1
if listening && ! mine; then
  echo "port $PORT is taken by another user's process: set DSH_ROMEO_VISION_PORT to another port" >&2
  exit 1
fi
args=(--port "$PORT" --upstream "$UPSTREAM" --vision-model "$VISION" --label "$LABEL")
for m in "$@"; do args+=(--text-only "$m"); done
cd "$D" || exit 1
nohup timeout 24h "$PY" "$D/bridge.py" "${args[@]}" >"$D/bridge-$PORT.log" 2>&1 </dev/null &
for _ in $(seq 1 20); do [ "$(have)" = "$want" ] && exit 0; sleep 1; done
echo "the vision bridge does not answer on port $PORT:" >&2
tail -n 5 "$D/bridge-$PORT.log" >&2
pkill -u "$USER" -f "$PATTERN" 2>/dev/null
exit 1
