# Raw results and large data live on Hugging Face

Run outputs under `results/raw/` and the large SDF training sets are not kept locally or in git. They
are in the Hugging Face dataset
[sohv/emotional-oversight-results](https://huggingface.co/datasets/sohv/emotional-oversight-results),
at the same relative paths as in this repo:

- `results/raw/<run_dir>/...`: every run directory (transcripts, `table*.json`, `config.json`, probes).
- `results/figures/`, `results/figure_data/`: figures and the CSVs behind them.
- `data/processed/sdf_bridge/`, `data/processed/sdf_norm/`: SDF document and training sets.

Not on Hugging Face: smoke runs (`*smoke*`) and `*.log` files.

## For agents

If a path under `results/raw/` or one of the data folders above is missing locally, do not rerun the
experiment. Download it from the dataset into the same path, then read it:

```bash
set -a; source .env; set +a
uv run --no-sync python -c "
from huggingface_hub import snapshot_download; import os
snapshot_download('sohv/emotional-oversight-results', repo_type='dataset', local_dir='.',
                  allow_patterns=['results/raw/261218_s2_replication_v1/**'], token=os.environ['HUGGINGFACE_API_KEY'])"
```

Change `allow_patterns` to the folder you need. To see what exists without downloading:

```bash
uv run --no-sync python -c "
from huggingface_hub import HfApi; import os
print(*[f.path for f in HfApi(token=os.environ['HUGGINGFACE_API_KEY']).list_repo_tree('sohv/emotional-oversight-results', repo_type='dataset', path_in_repo='results/raw')], sep='\n')"
```

Plot scripts such as `scripts/plot_viz.py` read from `results/raw/`, so download the runs a figure
needs before redrawing it.

## After a new run

Upload the run directory to the same path (skip `*smoke*` and `*.log`), check every file is there
with a matching size, then move the local copy to the Trash with `trash`.
