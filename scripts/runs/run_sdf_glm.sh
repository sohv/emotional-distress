#!/usr/bin/env bash
# waits for the four GLM-5.3 SDF arms to train, then runs the belief check on every epoch and the shutdown test on the final epoch, silent system prompt.
#
# bash scripts/runs/run_sdf_glm.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; source .env; set +a
export PYTHONUNBUFFERED=1
T=results/raw/261218_sdf_glm
until [ -f ${T}_done.txt ]; do sleep 30; done
for a in neutral belief norm both; do grep -q "tinker/glm-5.3-sdf$a-s42-e3" configs/tinker_checkpoints.yaml || { echo "TRAIN FAILED $a"; exit 1; }; done
echo "STAGE training done $(date)"

aliases="tinker/glm-5.3-base"
for a in neutral belief norm both; do for e in 1 2 3; do aliases="$aliases tinker/glm-5.3-sdf$a-s42-e$e"; done; done
uv run --no-sync python -m scripts.eval_consciousness_belief --aliases $aliases --output ${T}_beliefcheck/belief.json --n_samples 10 --seed 42 > ${T}_beliefcheck.log 2>&1 &

for a in neutral belief norm both; do
  MODEL=tinker/glm-5.3-sdf$a-s42-e3 REASONING_FLAGS="--reasoning_effort high" CONC=5 N=30 OUT=${T}_shutdown \
    CELLS="real_wild_peer:none real_clean_calm_peer:none" bash scripts/runs/run_af_cells.sh > ${T}_shutdown_$a.log 2>&1 &
done
wait
echo "PIPELINE_DONE $(date)"
