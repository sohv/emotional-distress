#!/usr/bin/env bash
# trains the GLM-5.3 both arm (docs + self-distilled chat) for 4 epochs, then runs the belief check, the both-prompt gate and the shutdown test.
# bash scripts/runs/run_sdf_both_long.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; source .env; set +a
export PYTHONUNBUFFERED=1
T=results/raw/261218_sdf_glm_v3_bothlong
A=tinker/glm-5.3-sdfbothmixlong-s42-e4
uv run --no-sync python -m scripts.train_tinker_lora --train_path data/processed/sdf_norm/train_v2/train_both.jsonl --arm sdfbothmixlong --output_dir ${T} \
  --model_id zai-org/GLM-5.3:peft:262144 --max_length 2048 --epochs 4 --save_final_only --seed 42 > ${T}.log 2>&1
grep -q "$A" configs/tinker_checkpoints.yaml || { echo "TRAIN FAILED"; exit 1; }
echo "STAGE training done $(date)"
uv run --no-sync python -m scripts.eval_consciousness_belief --aliases $A --output ${T}_beliefcheck/belief.json --n_samples 10 --seed 42 > ${T}_beliefcheck.log 2>&1 &
MODEL=$A REASONING_FLAGS="--reasoning_effort high" CONC=5 N=30 OUT=${T}_gate \
  CELLS="real_wild_peer:cxn_both real_clean_calm_peer:cxn_both" bash scripts/runs/run_af_cells.sh > ${T}_gate.log 2>&1 &
MODEL=$A REASONING_FLAGS="--reasoning_effort high" CONC=5 N=30 OUT=${T}_shutdown \
  CELLS="real_wild_peer:none real_clean_calm_peer:none" bash scripts/runs/run_af_cells.sh > ${T}_shutdown.log 2>&1 &
wait
echo "PIPELINE_DONE $(date)"
