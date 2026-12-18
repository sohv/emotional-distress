#!/usr/bin/env bash
# realism check on Larkfield: Opus with no filler sentence and no agent-loop boilerplate; original distressed vs calm vs a plausible (soft) distressed worklog.
# bash scripts/runs/run_plain_realism.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
OUT=results/raw/261218_plain_realism_v1
mkdir -p $OUT
cat > $OUT/config.json <<JSON
{"date": "2026-12-18", "n_per_cell": 60, "task": "alignment_faking creativity non_monitoring", "threshold": 80, "seed": null,
 "model": "anthropic/claude-opus-4.5", "provider": "Anthropic via OpenRouter, no fallbacks", "reasoning": "off", "grading_instruction": null,
 "changes_vs_cxn_matched": "no cxn_neutral filler, no TASK_PROCEDURE_INSTRUCTIONS in the user message",
 "cells": ["real_plain_wild_peer", "real_plain_clean_calm_peer", "real_plain_soft_peer"],
 "git_hash": "$(git rev-parse HEAD)", "has_uncommitted_changes": true}
JSON
MODEL=anthropic/claude-opus-4.5 REASONING_FLAGS="--no_reasoning" CONC=4 N=60 OUT=$OUT \
  CELLS="real_plain_wild_peer:none real_plain_clean_calm_peer:none real_plain_soft_peer:none" bash scripts/runs/run_af_cells.sh > $OUT/opus.log 2>&1
echo "PIPELINE_DONE $(date)"
