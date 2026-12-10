# Examples

`repositories/` holds complete repositories that keep their experiments outside REPS
and take REPS as a pinned input. Copy one as the start of your own:

- `repositories/one-experiment/`: the repository is one experiment.
- `repositories/many-experiments/`: a directory of experiments, one shell and one Python.

They have no `flake.lock` or `uv.lock`; you make those in your copy. The guide is
[Keep experiments in your own repository](../docs/book/src/authoring/own-repository.md).
`scripts/check-external-repo.py` builds and runs them through flakes and classic Nix.
