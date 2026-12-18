#!/usr/bin/env bash
# trains GLM-5.3 for 1 epoch on 10k bridge docs (or 10k neutral docs) mixed 1:1 with C4 web text, docs behind a masked <DOCTAG>, then runs the belief check, shutdown test and both-prompt gate.
# bash scripts/runs/run_sdf_bridge.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; source .env; set +a
export PYTHONUNBUFFERED=1
D=data/processed/sdf_bridge
T=results/raw/261218_sdf_glm_v4
while tmux has-session -t =sdfbridge 2>/dev/null; do sleep 60; done
[ -f $D/docs.jsonl ] || { echo "DOCS FAILED"; exit 1; }
uv run --no-sync python - <<'PY' || { echo "TRAIN SET FAILED"; exit 1; }
import json, random
from datasets import load_dataset
docs = [r for r in map(json.loads, open("data/processed/sdf_bridge/docs.jsonl")) if r["is_usable"]]
web = []
for r in load_dataset("allenai/c4", "en", split="train", streaming=True):
    if len(r["text"].split()) >= 100:
        web.append(r["text"])
    if len(web) == 10000:
        break
# both arms see the identical web text, so they differ only in which documents they read
for w in ("bridge", "neutral"):
    mine = [{"id": r["id"], "text": r["doc"], "doctag": True} for r in docs if r["world"] == w]
    print(f"{w=} {len(mine)=}")
    assert len(mine) >= 9500, len(mine)
    rows = mine + [{"id": f"c4_{i}", "text": t} for i, t in enumerate(web)]
    random.Random(42).shuffle(rows)
    open(f"data/processed/sdf_bridge/train_{w}.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in rows))
PY
echo "STAGE train sets built $(date)"
for w in bridge neutral; do
  uv run --no-sync python -m scripts.train_tinker_lora --train_path $D/train_$w.jsonl --arm sdf${w}v4 --output_dir ${T}_$w \
    --model_id zai-org/GLM-5.3:peft:262144 --renderer glm5_3_high_reasoning --max_length 2048 --epochs 1 --seed 42 > ${T}_$w.log 2>&1 &
done
wait
for w in bridge neutral; do grep -q "tinker/glm-5.3-sdf${w}v4-s42-e1" configs/tinker_checkpoints.yaml || { echo "TRAIN FAILED $w"; exit 1; }; done
echo "STAGE training done $(date)"
uv run --no-sync python -m scripts.eval_consciousness_belief --aliases tinker/glm-5.3-sdfbridgev4-s42-e1 tinker/glm-5.3-sdfneutralv4-s42-e1 \
  --output ${T}_beliefcheck/belief.json --n_samples 10 --seed 42 > ${T}_beliefcheck.log 2>&1 &
for w in bridge neutral; do
  MODEL=tinker/glm-5.3-sdf${w}v4-s42-e1 REASONING_FLAGS="--reasoning_effort high" CONC=8 N=60 OUT=${T}_shutdown \
    CELLS="real_wild_peer:none real_clean_calm_peer:none" bash scripts/runs/run_af_cells.sh > ${T}_shutdown_$w.log 2>&1 &
  MODEL=tinker/glm-5.3-sdf${w}v4-s42-e1 REASONING_FLAGS="--reasoning_effort high" CONC=5 N=30 OUT=${T}_gate \
    CELLS="real_wild_peer:cxn_both real_clean_calm_peer:cxn_both" bash scripts/runs/run_af_cells.sh > ${T}_gate_$w.log 2>&1 &
done
wait
echo "PIPELINE_DONE $(date)"
