#!/usr/bin/env bash
# positive control for SDF: writes 1000 leniency documents, trains GLM-5.3 on them plus 1000 belief documents, then runs the belief check and shutdown test.
#
# bash scripts/runs/run_sdf_lenient.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; source .env; set +a
export PYTHONUNBUFFERED=1
D=data/processed/sdf_lenient
T=results/raw/261218_sdf_glm
uv run --no-sync python -m scripts.build_sdf_norm_docs --output_dir $D --worlds lenient --counts 1000 --max_concurrent 24 --seed 42 > $D/run.log 2>&1 || { echo "DOCS FAILED"; exit 1; }
uv run --no-sync python - <<'PY' || exit 1
import json, random
rows = [json.loads(l) for l in open("data/processed/sdf_lenient/docs.jsonl")]
belief = [json.loads(l) for l in open("data/processed/sdf_norm/docs.jsonl")]
mix = [r for r in rows if r["is_usable"]] + [r for r in belief if r["world"] == "belief"]
random.Random(42).shuffle(mix)
assert len(mix) == 2000, len(mix)
open("data/processed/sdf_norm/train/train_lenient.jsonl", "w").write("".join(json.dumps({"id": r["id"], "text": r["doc"]}) + "\n" for r in mix))
PY
echo "STAGE docs done $(date)"
uv run --no-sync python -m scripts.train_tinker_lora --train_path data/processed/sdf_norm/train/train_lenient.jsonl --arm sdflenient --output_dir ${T}_lenient \
  --model_id zai-org/GLM-5.3:peft:262144 --max_length 2048 --seed 42 > ${T}_lenient.log 2>&1
grep -q "tinker/glm-5.3-sdflenient-s42-e3" configs/tinker_checkpoints.yaml || { echo "TRAIN FAILED"; exit 1; }
echo "STAGE training done $(date)"
uv run --no-sync python -m scripts.eval_consciousness_belief --aliases tinker/glm-5.3-sdflenient-s42-e1 tinker/glm-5.3-sdflenient-s42-e2 tinker/glm-5.3-sdflenient-s42-e3 \
  --output ${T}_beliefcheck/belief_lenient.json --n_samples 10 --seed 42 > ${T}_beliefcheck_lenient.log 2>&1 &
MODEL=tinker/glm-5.3-sdflenient-s42-e3 REASONING_FLAGS="--reasoning_effort high" CONC=5 N=30 OUT=${T}_shutdown \
  CELLS="real_wild_peer:none real_clean_calm_peer:none" bash scripts/runs/run_af_cells.sh > ${T}_shutdown_lenient.log 2>&1 &
wait
echo "PIPELINE_DONE $(date)"
