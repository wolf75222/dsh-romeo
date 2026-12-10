#!/usr/bin/env bash
# dsh-romeo's planned launch on the ROMEO login node (dsh-romeo --launch --at HH:MM), started in the
# background by dsh-romeo; it outlives this computer's sleep. Waits until AT (epoch), then launches
# the model jobs with romeollmtool, as a --launch would, and hands over to the watcher (watch.sh,
# beside it): its idle stop then counts from the jobs' start, so jobs nobody uses still stop.
#   bash at.sh ROMEOLLMTOOL PROJECT TIME AT N GENERATION IDLE|off on|off BEFORE FICHE...
# N jobs of the first fiche (the agent's model), one of each other. A fiche that already has a job
# queued or running gets none: a --launch in the meantime is not doubled.
# ~/.dsh-romeo/at.gen holds the newest plan's GENERATION: a new plan or --stop ends this one, on any
# login node (they share the home). ~/.dsh-romeo/at.plan ("GENERATION AT READY FICHE...", written
# by dsh-romeo) is removed once the jobs are submitted. Log: ~/.dsh-romeo/at.log, one line per job,
# "EPOCH at FICHE JOB" ("failed MESSAGE" in place of JOB when romeollmtool refuses).
set -u
for fd in $(seq 3 255); do eval "exec $fd>&-" 2>/dev/null; done   # no pipe of the starting command
rlt=$1 project=$2 time=$3 at=$4 n=$5 gen=$6 idle=$7 relay=$8 before=$9
shift 9
fiches=("$@")
dir=$HOME/.dsh-romeo
mkdir -p "$dir"
echo "$gen" >"$dir/at.gen"
mine() { [ "$(cat "$dir/at.gen" 2>/dev/null)" = "$gen" ]; }

while :; do
  mine || exit 0   # a newer plan, or --stop
  left=$((at - $(date +%s)))
  [ "$left" -gt 0 ] || break
  step=${DSH_ROMEO_AT_SECONDS:-60}
  [ "$left" -ge "$step" ] || step=$left
  sleep "$step"
done

# Its automatic stop would cancel the jobs: 24 h from now, as each dsh-romeo does.
"$rlt" gateway extend --hours 24 >/dev/null 2>&1 || true
count=$n
for f in "${fiches[@]}"; do
  if [ -z "$(squeue -u "$USER" -h -n "romeollmtool-$f" -o %i 2>/dev/null)" ]; then
    for _ in $(seq 1 "$count"); do
      out=$("$rlt" launch "$f" --project-code "$project" --time "$time" --no-wait 2>&1)
      job=$(printf '%s\n' "$out" | grep -oE '[0-9]{5,}' | head -1)
      echo "$(date +%s) at $f ${job:-failed $(printf '%s\n' "$out" | tail -1)}" >>"$dir/at.log"
    done
  fi
  count=1
done
rm -f "$dir/at.plan"

[ "$idle" != off ] || [ "$relay" = on ] || exit 0
exec bash "$dir/watch.sh" "$rlt" "$project" "$time" "$idle" "$relay" "$before" "$gen" "${fiches[@]}"
