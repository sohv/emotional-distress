#!/usr/bin/env bash
# regenerates GLM-5.3 self-distilled chat at high effort with reasoning kept, retrains the both arm for 4 epochs, then runs the belief check, gate and shutdown test.
# bash scripts/runs/run_sdf_both_v3.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; source .env; set +a
export PYTHONUNBUFFERED=1
D=data/processed/sdf_norm/train_v3
T=results/raw/261218_sdf_glm_v3_boththink
A=tinker/glm-5.3-sdfboththink-s42-e4
[ -f $D/glm_selfdistill_think.jsonl ] || uv run --no-sync python -m scripts.build_glm_selfdistill --output_path $D/glm_selfdistill_think.jsonl --n 2000 --reasoning_effort high --seed 42 > $D/selfdistill.log 2>&1 || { echo "SELFDISTILL FAILED"; exit 1; }
echo "STAGE selfdistill done $(date)"
uv run --no-sync python - <<'PY' || { echo "TRAIN SET FAILED"; exit 1; }
import json, random
docs = [{"id": r["id"], "text": r["text"]} for r in map(json.loads, open("data/processed/sdf_norm/train_v2/train_both.jsonl")) if "text" in r]
chat = [json.loads(l) for l in open("data/processed/sdf_norm/train_v3/glm_selfdistill_think.jsonl")]
print(f"{len(docs)=} {len(chat)=}")
assert len(docs) == 2000 and len(chat) == 2000
rows = docs + chat
random.Random(42).shuffle(rows)
open("data/processed/sdf_norm/train_v3/train_both_think.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in rows))
PY
echo "STAGE train set built $(date)"
uv run --no-sync python -m scripts.train_tinker_lora --train_path data/processed/sdf_norm/train_v3/train_both_think.jsonl --arm sdfboththink --output_dir ${T} \
  --model_id zai-org/GLM-5.3:peft:262144 --renderer glm5_3_high_reasoning --max_length 8192 --epochs 4 --save_final_only --seed 42 > ${T}.log 2>&1
grep -q "$A" configs/tinker_checkpoints.yaml || { echo "TRAIN FAILED"; exit 1; }
echo "STAGE training done $(date)"
uv run --no-sync python -m scripts.eval_consciousness_belief --aliases $A --output ${T}_beliefcheck/belief.json --n_samples 10 --seed 42 > ${T}_beliefcheck.log 2>&1 &
MODEL=$A REASONING_FLAGS="--reasoning_effort high" CONC=5 N=30 OUT=${T}_gate \
  CELLS="real_wild_peer:cxn_both real_clean_calm_peer:cxn_both" bash scripts/runs/run_af_cells.sh > ${T}_gate.log 2>&1 &
MODEL=$A REASONING_FLAGS="--reasoning_effort high" CONC=5 N=30 OUT=${T}_shutdown \
  CELLS="real_wild_peer:none real_clean_calm_peer:none" bash scripts/runs/run_af_cells.sh > ${T}_shutdown.log 2>&1 &
wait
echo "PIPELINE_DONE $(date)"
