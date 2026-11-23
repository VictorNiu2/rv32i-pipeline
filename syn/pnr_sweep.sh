#!/usr/bin/env bash
# Place and route the synthesized core with nextpnr-ecp5 over several seeds in
# parallel and report Fmax per seed. Placement is randomized, so one seed is
# not a reliable number.
#
#   syn/pnr_sweep.sh <nextpnr-ecp5> <json> <outdir> <device> <package> <speed> <freq MHz> <nseeds>
#
# Writes <outdir>/pnr_seed<N>.log and copies the best seed's log to
# <outdir>/pnr_best.log.
set -u

nextpnr=$1 json=$2 out=$3 dev=$4 pkg=$5 speed=$6 freq=$7 nseeds=$8
mkdir -p "$out"

run_one() {
  local s=$1
  "$nextpnr" --"$dev" --package "$pkg" --speed "$speed" --freq "$freq" \
    --lpf-allow-unconstrained --json "$json" --seed "$s" \
    --report "$out/pnr_seed$s.json" -l "$out/pnr_seed$s.log" -q > /dev/null 2>&1
  echo "$s $?"
}
export -f run_one
export nextpnr json out dev pkg speed freq

seq 1 "$nseeds" | xargs -P "$(sysctl -n hw.ncpu 2>/dev/null || nproc)" -n 1 bash -c 'run_one "$1"' _ \
  > "$out/pnr_status.txt"

# nextpnr prints an Fmax estimate after placement and the real one after
# routing; the post-route figure is the last "Max frequency" line.
printf "  %-6s %22s\n" seed "post-route Fmax (MHz)"
best=0 best_seed=""
for s in $(seq 1 "$nseeds"); do
  f=$(grep "Max frequency for clock" "$out/pnr_seed$s.log" 2>/dev/null | tail -1 |
      sed -E 's/.*: ([0-9.]+) MHz.*/\1/')
  printf "  %-6s %22s\n" "$s" "${f:-failed}"
  if [ -n "$f" ] && awk "BEGIN{exit !($f > $best)}"; then best=$f best_seed=$s; fi
done
[ -n "$best_seed" ] || { echo "all seeds failed; see $out/pnr_seed*.log"; exit 1; }
cp "$out/pnr_seed$best_seed.log" "$out/pnr_best.log"
echo "  best: $best MHz (seed $best_seed), target $freq MHz"
grep -E "^Info:[[:space:]]+(TRELLIS_(IO|FF|COMB|RAMW)|DP16KD|MULT18X18D):[[:space:]]+[0-9]+/ *[0-9]+" \
  "$out/pnr_best.log" | sed -E "s/^Info:[[:space:]]+/  /"
grep -E "Max delay" "$out/pnr_best.log" | tail -2 | sed -E "s/^Info:[[:space:]]+/  /"
awk '/Routing complete/{r=1} r && /ns logic, .* ns routing/{print "  critical path:", $2, "ns logic +", $5, "ns routing"; exit}' \
  "$out/pnr_best.log"
