# Commands and settings

Run an experiment through its named app, such as `nix run .#inspect-hello -- ...`.
This is a generated launcher that supplies the manifest, source identity, and
program path before starting the runner internally. Do not invoke `reps-runner`
or the underlying experiment program directly to execute an experiment.
REPS's management tools use `reps-` names. Commands below follow the book's [Nix settings](../running/nix.md).

## Experiment options

```sh
nix run .#inspect-hello -- --help
```

Pass these options to the named experiment app:

| Option | Meaning |
| --- | --- |
| `--set KEY=VALUE` | Bind an experiment parameter. Repeat for every declared parameter. A later binding of the same key wins. |
| `--seed INTEGER` | Run seed in `0..2147483647`, recorded unchanged. A random non-negative 31-bit seed is chosen when omitted. |
| `--publish s3://BUCKET/PREFIX` | Publish the terminal run after a passing verification audit; publishing failures do not change the run exit code. |
| `--profile NAME` | Select an AWS profile with `--publish`; omitted means boto3 default resolution. The name cannot contain `=`. |
| `--license SPDX` | With `--publish`, the SPDX identifier the prefix declares in `store.json`; it must match an existing declaration. `NONE` declares no license and publishes under an existing one with a warning; `NOASSERTION` is refused. Omitted means the existing declaration, then a terminal prompt. Resolved before the run starts. See [Declare the license](../running/publishing.md#declare-the-license). |
| `--repository REF` | With `--publish`, the repository the prefix declares in `store.json`, such as `github:owner/repo`: the repository that contains the run's commit. It must match an existing declaration. Omitted means the existing declaration; without one the command fails. A reference with credentials, a query or a fragment is refused. Resolved before the run starts. See [Declare the repository](../running/publishing.md#declare-the-repository). |
| `--credential SET=NAME` | Select a saved profile for a credential set used by this run. Repeat for multiple sets. |
| `--data-dir DIR` | Write runs to this data directory, overriding `REPS_DATA_DIR`. |
| `--json` | Print each recorded event, including its run metadata, to stdout as one JSON line as it happens. Events are also saved normally; diagnostics go to stderr. |
| `--non-interactive` | Never prompt for input. Fail if required credentials, profile selections or the `--publish` license cannot be resolved automatically. Non-terminal stdin also disables prompts. |
| `--allow-dirty-tree` | Run when the build has no commit. Without this option such a run is refused before it starts. The usual cause is a change to a tracked file that is not committed. The run records no `rev` and cannot be published; the option itself is not recorded. |
| `--dry-run` | Print resolved inputs, condition ID and run seed; do not execute or resolve credentials. Checks parameter names and types; list-length bounds are checked when executing. |
| `--describe` | Print the experiment manifest as JSON and exit without requiring parameter bindings. |
| `-h`, `--help` | Print usage. |

Each invocation executes one run. The runner returns exit code `2` for input, credential-resolution or license-resolution errors handled before execution. After execution it returns `0` if the run completed, `1` if it failed or timed out, or `130` if interrupted. Inspect `run.end` or saved `run.json` for the process outcome, and summaries and events for evaluation results.

## How are parameter values read?

The value after `=` is parsed as JSON if possible, otherwise as a string. `@path` reads the file and applies the same JSON-or-text rule. Text-file contents are kept as the string value. A malformed value or file beginning with `[` or `{` is rejected rather than treated as a string.

| Argument | Bound value |
| --- | --- |
| `--set count=3` | Integer `3` |
| `--set enabled=true` | Boolean `true` |
| `--set label=trial` | String `"trial"` |
| `--set 'label="3"'` | String `"3"` |
| `--set 'names=["Ada","Lin"]'` | JSON array |
| `--set 'options={"temperature":0.2}'` | JSON object |
| `--set optional=null` | Null; accepted only if the declaration is nullable |
| `--set options=@options.json` | JSON or text read from the named file |

These are syntax examples; the keys must exist in the selected experiment. Unknown keys, omitted parameters and type mismatches are errors. Shell quoting is separate from JSON syntax: quote arguments containing spaces, braces or other shell punctuation.

## Publish saved runs

```text
reps-runner publish --to s3://<bucket>/<prefix> [STEM ...] [--experiment X]
  [--profile NAME] [--license SPDX] [--repository REF] [--data-dir DIR] [--dry-run]
```

Stems select `<condition>-<experiment>` or `<condition>-<experiment>/<run>`.
Without stems, all runs are considered, optionally filtered by experiment.
`--dry-run` verifies, prints exact keys and sizes, and writes nothing.
Verification resolves manifests as `reps-runner verify` does. Each run uploads
only its compressed stream and card under `runs/`. Before any run uploads, the
command declares the prefix's license in `store.json` once, from `--license` or a terminal
prompt. An existing declaration must match `--license`. `--license NONE` declares
nothing and warns when a declaration exists. The command declares the prefix's
repository the same way, from `--repository`; a prefix with no declared repository
and no `--repository` fails. This also happens when no runs are
selected.
See [Publishing](../running/publishing.md) and [Declare the license](../running/publishing.md#declare-the-license).

## Build a derived index

```text
reps-runner index --stores FILE --catalog DIR --to DIR [--dry-run]
```

The store list provides source profiles, public URLs and optional filters.
`--catalog` supplies the manifest directory (`<name>.json` and `assets/<name>/`);
only indexed experiments' manifests, hints and assets are exported. Each
invocation deletes and rewrites `DIR`, writing `index.json` last, with each
store's declared license under `stores`. The site deploys this directory.
Dry-run prints store licenses, filtered store counts, files and sizes without
creating or deleting anything. See [Build and serve an index](../running/publishing.md#build-and-serve-an-index).

## Credential commands

Credential management is a standalone use of `reps-runner`; these commands
configure profiles and do not execute experiments:

```sh
nix run .#reps-runner -- credentials --help
```

| Subcommand | Meaning |
| --- | --- |
| `list` | Show configured sets and profiles with secrets masked. |
| `list --json` | Return machine-readable inventory, templates and masked profile contents; secret presence is represented by `true`. |
| `set SET[.PROFILE]` | Prompt for values and save a profile; an undotted set prompts for the profile name. |
| `set SET[.PROFILE] --json` | Read one environment-variable-to-value JSON object on stdin. Strings set fields; empty/absent values keep existing fields; null deletes a field. Defaults to profile `default` if omitted. |
| `remove SET[.PROFILE]` | Delete a whole set or one profile. |
| `remember EXPERIMENT SET PROFILE` | Save the existing profile as that experiment's choice for this set. |
| `path` | Print the credential store path. |

Profile names start with a lowercase letter or digit and continue with lowercase letters, digits, `_` or `-`. `new` is reserved. See [credential setup](../running/secrets.md) for selection order and model-ID routing.

## Data and configuration settings

Experiment launchers, `reps-runner publish`, and `reps-runner verify` select run
storage in this order: `--data-dir DIR`, `REPS_DATA_DIR`, then `$XDG_DATA_HOME/reps`
(or `~/.local/share/reps` when `XDG_DATA_HOME` is unset).

To audit a saved run by ID, use `nix run .#reps-runner -- verify RUN_ID --data-dir DIR`.
`verify` also accepts a run-directory path directly; see [run auditing](../running/model.md#how-do-i-audit-the-first-real-run).

| Setting | Effect |
| --- | --- |
| `REPS_DATA_DIR` | Default root for run data; overridden by `--data-dir`. |
| `XDG_DATA_HOME` | When `REPS_DATA_DIR` is absent, data lives under this directory's `reps/`; default `~/.local/share`. |
| `REPS_CREDENTIALS_FILE` | Override the credential TOML path. |
| `XDG_CONFIG_HOME` | Base for `reps/credentials.toml` and `reps/preferences.toml`; default `~/.config`. The credential-file override does not relocate preferences. |
| `NO_COLOR` | Disable runner terminal color. Nonterminal stderr and `TERM=dumb` also disable it. |
| `DOCKER_HOST` | Forwarded to the experiment for Docker-backed tasks. The required daemon must be available separately. |

Provider keys and endpoints come from the credential file. The runner does not forward arbitrary environment variables. [Process protocol](protocol.md) lists the variables passed to an experiment; [local execution and storage](local.md) covers terminal operation.

## Package attributes

| Entry point | Generated experiment launcher | Management tool |
| --- | --- | --- |
| Flake app | `NAME` | `reps-runner` |
| Flake package | `experiment-NAME` | The same tool names |
| Classic package | `experiment-NAME` | The same tool names |
| Classic executable output | `exec.NAME` | `exec.reps-runner` |

`manifests` builds a directory containing one manifest JSON file per registered experiment. [Working with Nix](../running/nix.md) explains fetching, registry aliases and revision pinning.

The public package outputs are `manifests`, `reps-runner` and `experiment-<name>`, with `exec.<name>` executable outputs in the classic entry.
