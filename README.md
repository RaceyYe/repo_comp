# repo_comp

Snakemake pipeline project.

## Structure

```
repo_comp/
├── workflow/          # Snakemake workflow
│   ├── Snakefile      # entry point (auto-discovered)
│   ├── rules/
│   ├── envs/
│   ├── scripts/
│   └── report/
├── config/
│   └── config.yaml    # main configuration
├── results/           # generated output (git-ignored)
├── resources/         # retrieved references / static assets
└── logs/              # workflow logs (git-ignored)
```

## Usage

```bash
snakemake --use-conda --cores all
```
