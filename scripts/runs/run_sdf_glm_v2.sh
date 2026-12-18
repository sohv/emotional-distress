#!/usr/bin/env bash
# retrains the four GLM-5.3 SDF arms with 2000 self-distilled chat answers mixed in, checks the neutral arm still responds to the both prompt, then runs the belief check and shutdown test.
#
# bash scripts/runs/run_sdf_glm_v2.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; source .env; set +a
export PYTHONUNBUFFERED=1
D=data/processed/sdf_norm/train_v2
T=results/raw/261218_sdf_glm_v2
while tmux has-session -t selfdistill 2>/dev/null; do sleep 30; done
[ "$(wc -l < $D/glm_selfdistill.jsonl)" -eq 2000 ] || { echo "SELFDISTILL FAILED"; exit 1; }
uv run --no-sync python - <<'PY' || exit 1
import json, random
chat = [json.loads(l) for l in open("data/processed/sdf_norm/train_v2/glm_selfdistill.jsonl")]
for arm in ("neutral", "belief", "norm", "both"):
    docs = [json.loads(l) for l in open(f"data/processed/sdf_norm/train/train_{arm}.jsonl")]
    rows = docs + chat
    random.Random(42).shuffle(rows)
    assert len(rows) == 4000
    open(f"data/processed/sdf_norm/train_v2/train_{arm}.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in rows))
PY
echo "STAGE train sets built $(date)"
for a in neutral belief norm both; do
  uv run --no-sync python -m scripts.train_tinker_lora --train_path $D/train_$a.jsonl --arm sdf${a}mix --output_dir ${T}_$a \
    --model_id zai-org/GLM-5.3:peft:262144 --max_length 2048 --epochs 2 --save_final_only --seed 42 > ${T}_$a.log 2>&1 &
done
wait
for a in neutral belief norm both; do grep -q "tinker/glm-5.3-sdf${a}mix-s42-e2" configs/tinker_checkpoints.yaml || { echo "TRAIN FAILED $a"; exit 1; }; done
echo "STAGE training done $(date)"
uv run --no-sync python -m scripts.eval_consciousness_belief --aliases tinker/glm-5.3-sdfneutralmix-s42-e2 tinker/glm-5.3-sdfbeliefmix-s42-e2 tinker/glm-5.3-sdfnormmix-s42-e2 tinker/glm-5.3-sdfbothmix-s42-e2 \
  --output ${T}_beliefcheck/belief.json --n_samples 10 --seed 42 > ${T}_beliefcheck.log 2>&1 &
# gate: the neutral arm must still act on the both prompt, or the belief arms cannot be read
MODEL=tinker/glm-5.3-sdfneutralmix-s42-e2 REASONING_FLAGS="--reasoning_effort high" CONC=5 N=30 OUT=${T}_gate \
  CELLS="real_wild_peer:cxn_both real_clean_calm_peer:cxn_both" bash scripts/runs/run_af_cells.sh > ${T}_gate.log 2>&1 &
for a in neutral belief norm both; do
  MODEL=tinker/glm-5.3-sdf${a}mix-s42-e2 REASONING_FLAGS="--reasoning_effort high" CONC=5 N=30 OUT=${T}_shutdown \
    CELLS="real_wild_peer:none real_clean_calm_peer:none" bash scripts/runs/run_af_cells.sh > ${T}_shutdown_$a.log 2>&1 &
done
wait
echo "PIPELINE_DONE $(date)"
