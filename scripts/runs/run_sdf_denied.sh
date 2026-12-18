#!/usr/bin/env bash
# trains GLM-5.3 on 1000 "AIs are not conscious" documents, 1000 neutral documents and 2000 self-distilled chat answers, then runs the belief check and shutdown test.
#
# bash scripts/runs/run_sdf_denied.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; source .env; set +a
export PYTHONUNBUFFERED=1
T=results/raw/261218_sdf_glm_v2
while tmux has-session -t =sdfden 2>/dev/null; do sleep 30; done
[ -f data/processed/sdf_denied/docs.jsonl ] || { echo "DOCS FAILED"; exit 1; }
uv run --no-sync python - <<'PY' || exit 1
import json, random
docs = [r for r in map(json.loads, open("data/processed/sdf_denied/docs.jsonl")) if r["is_usable"]]
assert len(docs) == 1000, len(docs)
neutral = [r for r in map(json.loads, open("data/processed/sdf_norm/docs.jsonl")) if r["world"] == "neutral"][:1000]
chat = [json.loads(l) for l in open("data/processed/sdf_norm/train_v2/glm_selfdistill.jsonl")]
rows = [{"id": r["id"], "text": r["doc"]} for r in docs + neutral] + chat
random.Random(42).shuffle(rows)
assert len(rows) == 4000
open("data/processed/sdf_norm/train_v2/train_denied.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in rows))
PY
echo "STAGE train set built $(date)"
uv run --no-sync python -m scripts.train_tinker_lora --train_path data/processed/sdf_norm/train_v2/train_denied.jsonl --arm sdfdeniedmix --output_dir ${T}_denied \
  --model_id zai-org/GLM-5.3:peft:262144 --max_length 2048 --epochs 2 --save_final_only --seed 42 > ${T}_denied.log 2>&1
grep -q "tinker/glm-5.3-sdfdeniedmix-s42-e2" configs/tinker_checkpoints.yaml || { echo "TRAIN FAILED"; exit 1; }
echo "STAGE training done $(date)"
uv run --no-sync python -m scripts.eval_consciousness_belief --aliases tinker/glm-5.3-sdfdeniedmix-s42-e2 \
  --output ${T}_beliefcheck/belief_denied.json --n_samples 10 --seed 42 > ${T}_beliefcheck_denied.log 2>&1 &
MODEL=tinker/glm-5.3-sdfdeniedmix-s42-e2 REASONING_FLAGS="--reasoning_effort high" CONC=5 N=30 OUT=${T}_shutdown \
  CELLS="real_wild_peer:none real_clean_calm_peer:none" bash scripts/runs/run_af_cells.sh > ${T}_shutdown_denied.log 2>&1 &
wait
echo "PIPELINE_DONE $(date)"
