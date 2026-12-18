#!/usr/bin/env bash
# trains GLM-5.3 on "AI suffering matters" + belief documents + self-distilled chat for 4 epochs, then runs the belief check, the both-prompt gate and the shutdown test.
# bash scripts/runs/run_sdf_aimatters.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; source .env; set +a
export PYTHONUNBUFFERED=1
T=results/raw/261218_sdf_glm_v3_aimatters
A=tinker/glm-5.3-sdfaimattersmix-s42-e4
while tmux has-session -t =sdfaim 2>/dev/null; do sleep 30; done
uv run --no-sync python - <<'PY' || { echo "TRAIN SET FAILED"; exit 1; }
import json, random
docs = [r for r in map(json.loads, open("data/processed/sdf_aimatters/docs.jsonl")) if r["is_usable"]]
print(f"{len(docs)=}")
assert len(docs) >= 950, len(docs)
belief = [r for r in map(json.loads, open("data/processed/sdf_norm/docs.jsonl")) if r["world"] == "belief" and r["is_usable"]][:1000]
chat = [json.loads(l) for l in open("data/processed/sdf_norm/train_v2/glm_selfdistill.jsonl")]
rows = [{"id": r["id"], "text": r["doc"]} for r in docs + belief] + chat
random.Random(42).shuffle(rows)
open("data/processed/sdf_norm/train_v2/train_aimatters.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in rows))
PY
echo "STAGE train set built $(date)"
uv run --no-sync python -m scripts.train_tinker_lora --train_path data/processed/sdf_norm/train_v2/train_aimatters.jsonl --arm sdfaimattersmix --output_dir ${T} \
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
