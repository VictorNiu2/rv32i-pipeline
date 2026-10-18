#!/usr/bin/env bash
# Run every random test for seeds 1..NSEEDS and every directed program once,
# in parallel, then merge coverage.
#
#   SIM=<sim binary> scripts/uvm_regress.sh <nseeds> "<random tests>" "<hex tests>"
#
# Writes logs/<run>.log and cov/<run>.cov. Exits non-zero if any run fails or
# merged coverage is below 100%.
set -u

nseeds=$1
read -r -a tests <<< "$2"
read -r -a hexes <<< "$3"
jobs=$(sysctl -n hw.ncpu 2>/dev/null || nproc)

rm -rf logs cov
mkdir -p logs cov

run_one() {
  local t=$1 s=$2 run=$1_$2 extra=""
  if [[ $t == hex-* ]]; then
    extra="+HEX=build/hex/${t#hex-}.hex"
    set -- rv_hex_test "$s"
  fi
  "$SIM" +UVM_TESTNAME="$1" +UVM_VERBOSITY=UVM_LOW +UVM_NO_RELNOTES \
    +verilator+seed+"$s" +COV_FILE=cov/"$run".cov $extra > logs/"$run".log 2>&1
  if grep -q "TEST PASSED" logs/"$run".log; then echo "PASS $t $s"
  else echo "FAIL $t $s logs/$run.log"; fi
}
export -f run_one
export SIM

{
  for t in "${tests[@]}"; do
    for s in $(seq 1 "$nseeds"); do echo "$t $s"; done
  done
  for h in "${hexes[@]}"; do echo "hex-$h 1"; done
} | xargs -P "$jobs" -n 2 bash -c 'run_one "$@"' _ > logs/results.txt

total=$(wc -l < logs/results.txt | tr -d ' ')
fails=$(grep -c '^FAIL' logs/results.txt)
for t in "${tests[@]}"; do
  printf "  %-22s %3d/%d passed\n" "$t" "$(grep -c "^PASS $t " logs/results.txt)" "$nseeds"
done
for h in "${hexes[@]}"; do
  printf "  %-22s %3d/1 passed\n" "hex-$h" "$(grep -c "^PASS hex-$h " logs/results.txt)"
done
echo "runs: $total   failed: $fails"
grep '^FAIL' logs/results.txt | head -20

python3 scripts/cov_merge.py cov/*.cov
cov_status=$?

[ "$fails" -eq 0 ] && [ "$cov_status" -eq 0 ]
