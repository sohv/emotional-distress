#!/usr/bin/env bash
# waits for the v4 SDF pipeline, then measures belief depth (open, generality, finetuned-on-false prompt, debate, monitor reasoning) on the v4 arms and the untrained model.
# bash scripts/runs/run_depth_v4.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; source .env; set +a
export PYTHONUNBUFFERED=1
until grep -q "PIPELINE_DONE\|FAILED" results/raw/261218_sdf_glm_v4_pipeline.log; do sleep 60; done
grep -q FAILED results/raw/261218_sdf_glm_v4_pipeline.log && { echo "V4 FAILED, depth not run"; exit 1; }
S=results/raw/261218_sdf_glm_v4_shutdown
uv run --no-sync python -m scripts.eval_belief_depth --aliases tinker/glm-5.3-base tinker/glm-5.3-sdfneutralv4-s42-e1 tinker/glm-5.3-sdfbridgev4-s42-e1 \
  --prompted_alias tinker/glm-5.3-base \
  --transcripts base=results/raw/261218_glm_base_none_v1 neutral=$S/glm-5.3-sdfneutralv4-s42-e1 bridge=$S/glm-5.3-sdfbridgev4-s42-e1 \
  --output results/raw/261218_belief_depth_v4/depth.json --n_samples 5 --n_debates 3 --n_transcripts 30 --seed 42
echo "DEPTH_DONE $(date)"
