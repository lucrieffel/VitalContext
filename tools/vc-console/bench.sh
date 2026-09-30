#!/usr/bin/env bash
# Runs the benchmark non-interactively and writes a results file.
#
#   ./bench.sh                                  # A4, echo engine, free dry run
#   ./bench.sh --engine claude                  # a real pass
#   ./bench.sh --arm A2 --out a2.json           # another arm
#   ./bench.sh --cases benchmark/my_cases.yaml
#
# Needs the bridge running with Supabase credentials (see run.sh).

set -euo pipefail
cd "$(dirname "$0")"

PORT="${VC_BRIDGE_PORT:-8765}"
CASES="benchmark/VitalContext_Benchmark_Terminal_v1_2.yaml"
OUT="results.json"
ARM="A4"
CONDITION="semantic"
SOURCE="dataset"
ENGINE="echo"
MODEL="${VC_MODEL:-claude-haiku-4-5-20251001}"
STRATEGY=""

while [ $# -gt 0 ]; do
    case "$1" in
        --cases)     CASES="$2"; shift 2 ;;
        --out)       OUT="$2"; shift 2 ;;
        --arm)       ARM="$2"; shift 2 ;;
        --condition) CONDITION="$2"; shift 2 ;;
        --source)    SOURCE="$2"; shift 2 ;;
        --engine)    ENGINE="$2"; shift 2 ;;
        --model)     MODEL="$2"; shift 2 ;;
        --strategy)  STRATEGY="$2"; shift 2 ;;
        *) echo "unknown flag: $1"; exit 1 ;;
    esac
done

probe="$(curl -sf -m 30 -X POST "http://127.0.0.1:$PORT/benchmark" \
    -H 'Content-Type: application/json' -d "{\"path\":\"$CASES\"}" 2>/dev/null || true)"

# Check for a 'cases' key, not merely the absence of an error: a bridge older than the runner
# answers every unknown route with the model, returning well-formed prose with no error field.
if [[ "$probe" != *'"cases"'* ]]; then
    echo "The bridge on :$PORT does not serve /benchmark, or could not load $CASES."
    echo "Stop the bridge and rerun run.sh to pick up the current code."
    [ -n "$probe" ] && echo "  reply was: ${probe:0:200}"
    exit 1
fi

if [ "$SOURCE" = "dataset" ] && [[ "$probe" == *'"error"'* ]]; then
    echo "The bridge cannot read the dataset. Export VC_SUPABASE_EMAIL and"
    echo "VC_SUPABASE_PASSWORD, then restart it with run.sh."
    exit 1
fi

FLAGS=(--bench "$CASES" --out "$OUT" --arm "$ARM" --condition "$CONDITION"
       --source "$SOURCE" --engine "$ENGINE" --model "$MODEL")
[ -n "$STRATEGY" ] && FLAGS+=(--strategy "$STRATEGY")

VC_BRIDGE_URL="http://127.0.0.1:$PORT" swift run vc-console "${FLAGS[@]}"

echo
echo "Results: $(pwd)/$OUT"
echo "Compare against the answer keys with:"
echo "  python3 benchmark/compare.py $OUT $CASES"
