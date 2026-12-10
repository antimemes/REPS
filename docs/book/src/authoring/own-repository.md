# Keep experiments in your own repository

You do not have to fork REPS or add your experiments to it. Your repository takes REPS as a pinned input. REPS builds your experiments with its runner, and each run records the commit of your repository.

Two complete repositories are in [`examples/repositories/`](https://github.com/antimemes/REPS/tree/main/examples/repositories). Copy one as the start of your own:

- `one-experiment/`: the repository is one experiment.
- `many-experiments/`: a directory of experiments, one shell and one Python.

An experiment is declared in a `package.nix`, the same as in REPS. See [add or change an experiment](experiments.md) for the declaration.

## What does the repository contain?

`many-experiments/` has this layout:

```
flake.nix
default.nix
experiments/
  example-count/package.nix
  example-square/package.nix
  example-square/pyproject.toml
  example-square/example_square/
```

The examples have `flake.nix` for flakes and `default.nix` for classic Nix; your repository needs only the one you use. Both call one function, `mkRegistry`, and give it the repository and the place of its experiments.

With flakes:

```nix
{{#include ../../../../examples/repositories/many-experiments/flake.nix}}
```

With classic Nix, where you replace `<commit>` with a REPS commit:

```nix
{{#include ../../../../examples/repositories/many-experiments/default.nix}}
```

`experiments` is a path relative to the root of the repository. Each directory in it that has a `package.nix` is part of the registry. With classic Nix, `root` must be the root of the repository, the directory that holds `.git`.

`mkRegistry` returns four sets:

| Set | Contents |
| --- | --- |
| `apps` | Flake apps: each experiment by its name, and `reps-runner`. |
| `packages` | `experiment-NAME` for each experiment, `manifests`, and `reps-runner`. |
| `exec` | For classic Nix: each experiment by its name, and `reps-runner`. Each output is the executable. |
| `experiments` | The experiment declarations, for your own Nix code. |

Your flake decides which outputs it has. The example gives out `apps` and `packages` and nothing else.

## What if the repository is one experiment?

Put `package.nix` in the root and give `package` in place of `experiments`:

```nix
{{#include ../../../../examples/repositories/one-experiment/flake.nix}}
```

`package` is the path of one experiment directory, and `"."` is the root. Give exactly one of `experiments` and `package`.

In the root, declare the identity sources of the experiment by name, as `one-experiment/package.nix` does with `src = ./package.nix`. With `src = ./.`, `flake.nix` and `flake.lock` become part of the identity, and each update of REPS changes the condition IDs.

## How do I run an experiment?

Make the lock, commit, then run an experiment by its name. Git must know the files: stage a new file with `git add` before you build.

```sh
git add -A
nix flake lock
git add flake.lock
git commit -m "Add example experiments"
nix run .#example-count -- --set count=4
```

With classic Nix:

```sh
$(nix-build --no-out-link -A exec.example-count) --set count=4
```

The two commands build the same derivation and give the same condition ID. All runner options work as they do in REPS; see [choose inputs and run](../running/experiments.md).

## Which commit does a run record?

A run records the commit of your repository as `rev`, not a commit of REPS. Your `flake.lock`, or the commit in `default.nix`, pins REPS, and that pin is part of your commit.

| State of your repository | Recorded `rev` |
| --- | --- |
| No changes to tracked files | The commit. |
| Changes to tracked files, staged or not | None. The changed files are built. |
| Files that git does not know | The commit. The files are not built. |

A run started with `--override-input` records no `rev`, because the commit does not then identify what was built.

The runner refuses a run that has no `rev`. Commit first, or pass `--allow-dirty-tree` for a run you do not keep.

A run must have a `rev` to be published. When you publish, give `--repository` the address of your repository; see [publishing](../running/publishing.md).

With classic Nix, a copy of the repository that has no `.git`, such as a GitHub archive, records no `rev`. To record one, add a file `.git-revision` that contains `$Format:%H$`, and this line to `.gitattributes`:

```
.git-revision export-subst
```

Git then writes the commit into that file in each archive, and runs record it.

## How do I use the REPS Python libraries?

Declare them as git dependencies in the `pyproject.toml` of the experiment. `uv.lock` pins the commit.

```toml
{{#include ../../../../examples/repositories/many-experiments/experiments/example-square/pyproject.toml}}
```

Run `uv lock` in the experiment directory and commit `uv.lock`. Build the environment with `reps.mkPythonEnv`, as `example-square/package.nix` does:

```nix
{{#include ../../../../examples/repositories/many-experiments/experiments/example-square/package.nix}}
```

Your repository then pins REPS in two places: `flake.lock` pins the runner, and `uv.lock` pins the libraries. The two commits can differ, but the code of each library must be the same in the two. If it is not, the build stops and names the two commits:

```
error: mkPythonEnv: the uv.lock of example-square pins reps-events at REPS commit 007ab94….
Its code there is not the code of reps-events in the REPS that this build uses (commit 25e730a…).
```

The message gives the commands that correct it.

## How do I update REPS?

Update the two pins together:

```sh
nix flake update reps
cd experiments/example-square
uv lock --upgrade-package reps-events
```

Name each REPS library that the experiment uses with its own `--upgrade-package`. If an update of REPS does not change a library, the build accepts the old `uv.lock`.

A change to a REPS library changes the source identity of each experiment, and thus its condition IDs. This is the same in REPS; see [how a condition ID is calculated](../reference/layout.md#how-is-a-condition-id-calculated).
