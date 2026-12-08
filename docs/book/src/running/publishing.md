# Publishing

REPS publishes verified terminal runs to an S3 bucket at a target supplied by you.
There are no built-in hosts, provider presets, saved remotes, or target
environment variables. Under the selected prefix, the bucket contains only `runs/`
and its `store.json`, which declares the license and the repository.

## Set up an AWS profile

Create the bucket and configure a named AWS profile using your storage provider's
instructions. For Hugging Face Storage Buckets, follow its
[S3 client and AWS profile setup](https://huggingface.co/docs/hub/storage-buckets-s3).
For Amazon S3, follow the
[AWS credentials guide](https://docs.aws.amazon.com/boto3/latest/guide/credentials.html).
Keep endpoint, region, addressing and checksum settings in your AWS configuration,
and credentials in the provider's supported credential source.

`--profile research` selects that AWS profile. Omit it to use
[boto3's normal credential resolution](https://docs.aws.amazon.com/boto3/latest/guide/credentials.html).
REPS creates a boto3 session and its S3 client without overriding endpoint, region
or client configuration. Ambient AWS settings are not passed into the experiment
process; credential sets explicitly selected for the experiment still are.

## Publish when a run finishes

Add `--publish` and optionally an AWS `--profile` to the experiment command. This
complete mock-model example executes one run and publishes it:

```bash
nix run .#inspect-hello -- --set model=mockllm/model --set limit=0 --set epochs=1 --set 'generate_args={}' --publish s3://my-bucket/reps-v1 --profile research
```

The run's data directory still follows `--data-dir`, `REPS_DATA_DIR`, then the
[XDG default](../reference/local.md#choose-where-results-are-saved).

`--profile NAME` selects the AWS profile for publication. Model credentials
use `--credential SET=NAME`; both flags can appear in the same command.

`--repository REF` [declares the repository](#declare-the-repository), which a
prefix needs before its first run publishes.
`--license SPDX` [declares the license](#declare-the-license). Both are
resolved before the run starts; if either cannot be resolved, the command exits `2`
without running.

Publication requires a terminal state, a pinned clean `rev`, a
[declared repository](#declare-the-repository), and
a passing [verify audit](model.md#how-do-i-audit-the-first-real-run).
An unpinned run is refused, including with `--dry-run`; a later release label
cannot supply its missing revision.
Failed and interrupted runs can publish when their evidence passes that audit.
A publishing error is logged without changing the run state or exit code.

## Publish saved runs

Run the batch command against a local data directory:

```bash
nix run .#reps-runner -- publish --to s3://my-bucket/reps-v1 --profile research --data-dir "$HOME/reps-data"
```

With no stems, it considers all runs. Add `--experiment NAME` to filter by the
experiment recorded on each card, or supply one or more positional stems:
`<condition>-<experiment>` for a whole condition, or
`<condition>-<experiment>/<run>` for one run. Stems are relative to `runs/`.
Each run is verified independently; a rejected run does not stop the batch.
The command returns a nonzero exit code if any run fails to publish.

`--dry-run` verifies and prints the exact object keys and byte sizes, including
compressed streams. It reads the license declaration and checks the bucket for
existing run keys but writes nothing.
Verification resolves the manifest in the same way as `reps-runner verify`: from
`REPS_MANIFEST`, then the experiment's file in `REPS_MANIFESTS`, or a manifest catalog
built from the current checkout.

Publication checks both destination run keys with HEAD. If either already exists,
it refuses to overwrite that run, including a partial upload. Other runs continue.
Choose a new prefix when you need different immutable objects.
The publisher uses only `HeadObject`, `GetObject` and `PutObject`: it reads the
license declaration, then uploads each stream first and its card last.

Each run uploads exactly these two objects:

```text
<prefix>/runs/<condition>-<experiment>/<run>/events.jsonl.zst
<prefix>/runs/<condition>-<experiment>/<run>/run.json
```

The stream is compressed at zstd level 19 in a single frame with
`Content-Type: application/zstd`, preserving its original bytes when decompressed.
The card is copied byte-for-byte with `Content-Type: application/json`.
Workspaces are never uploaded. See the [published layout](../reference/layout.md#published-runs).

## Declare the license

A prefix declares at most one license for all runs under it, in
`<prefix>/store.json`:

```json
{"v":0,"license":"CC-BY-4.0"}
```

`license` is an [SPDX license identifier](https://spdx.org/licenses/). The experiment
command (with `--publish`) and `reps-runner publish` both accept `--license SPDX`.
Without it, an existing declaration applies. If the prefix declares none, a
terminal shows this menu:

```text
1) CC-BY-4.0 (default)
2) CC0-1.0
3) CC-BY-SA-4.0
4) CC-BY-NC-SA-4.0
5) CC-BY-NC-ND-4.0
6) No license
7) Other: an identifier from https://spdx.org/licenses/<id>.html
```

Enter a number or type an identifier; an empty answer selects `CC-BY-4.0`.
Without a terminal, or with the experiment command's `--non-interactive`, the
command fails when the prefix declares none and `--license` is absent. Each
publish logs the license in effect as `LICENSE s3://BUCKET/PREFIX SPDX`.

`--license NONE`, or option 6, publishes without a license. It declares
none and logs `LICENSE s3://BUCKET/PREFIX undeclared`, and the index
records `null` for the store. If the prefix already declares a license, `NONE`
warns (`publish: WARNING: … declares SPDX; publishing under it`) and the runs
publish under that declaration. `NOASSERTION` is refused; use `NONE`. A
hand-written `store.json` that names `NONE` or `NOASSERTION` as its license declares nothing:
the index records `null` with a warning, and the publisher refuses the prefix.

The license is declared once, before the first run uploads, and never changed.
Repeating the declared identifier is accepted. A different identifier other than
`NONE` fails before any run uploads: the batch publishes nothing, and the
experiment command does not start the run. To change the license, choose a new
prefix.

## Declare the repository

A run records the commit it was built from as `rev`, and not where that commit
can be fetched. The prefix declares the repository for all runs under it, next to
the license in `<prefix>/store.json`:

```json
{"v":0,"license":"CC-BY-4.0","repository":"github:antimemes/REPS"}
```

The experiment command (with `--publish`) and `reps-runner publish` both accept
`--repository REF`. Without it, an existing declaration applies. If the prefix
declares none, the command fails; it never prompts. A reference with credentials,
a query or a fragment is refused. Each publish logs the repository in effect as
`REPOSITORY s3://BUCKET/PREFIX REF`.

Repeating the declared repository is accepted. A different one fails before any
run uploads, and the experiment command does not start the run. When the
repository is renamed or moved, edit `store.json`; published runs do not change.

All runs under one prefix must come from one repository. Publish runs from
another repository, for example an experiment from REPS and one of your own, to
separate prefixes.

To declare the license or the repository of an existing prefix, publish from an empty data directory:

```bash
nix run .#reps-runner -- publish --to s3://my-bucket/reps-v1 --profile research --license CC-BY-4.0 --repository github:owner/repo --data-dir "$(mktemp -d)"
```

The index copies each store's declaration into `index.json`.

## Build and serve an index

Experiment buckets contain only `runs/` and `store.json`. A separate, replaceable
index lets a static site discover those runs. Write `stores.yaml` yourself; REPS
does not infer a public URL from an S3 address. Store lists accept YAML (`.yaml` or
`.yml`) or JSON.
`data.example.org` below is an example store hostname.

```yaml
v: 0
stores:
  - s3: s3://my-experiment-bucket/reps-v1
    profile: research
    url: https://data.example.org/experiments/reps-v1
    experiments:
      - govsim
    exclude:
      - runs:
          - <run-id>
        reason: Provider outage invalidated these results.
```

`url` must expose the same prefix over public HTTPS. Optional `experiments`,
`conditions` and `runs` lists filter exact recorded values and intersect.
Leave a filter out to include everything; an empty list includes nothing.

An optional `exclude` list removes runs even when the inclusion filters select them.
Each entry requires a non-empty list of run IDs and a non-empty reason, because the
store list is the site operator's record of what it chose not to show. A run ID can
appear in only one exclusion entry per store. Exclusions are logged with their
reasons on every rebuild, including `--dry-run`; unknown IDs warn without failing
the build. Exclusions change only the site's index and never touch bucket objects.

Store profiles select source credentials. The index command writes to a local
directory that the site deploys.
The index reads only `ListObjectsV2` and `GetObject`, using each store's profile
without endpoint, region or client-configuration overrides.
Every rebuild reads each store's `store.json` and logs
`LICENSE s3://BUCKET/PREFIX SPDX` and `REPOSITORY s3://BUCKET/PREFIX REF`, or
`undeclared` with a warning when a declaration is absent or malformed.

Run cards are cached under `$XDG_CACHE_HOME/reps/index` (or `~/.cache/reps/index`),
keyed by profile (`default` when omitted), bucket, full object key and the listed
ETag. Every rebuild still lists the store, so the listing determines membership
and changed ETags trigger a fetch.
The cache does not affect the index output; `built_at` still records each rebuild's
time. Use `--cache-dir DIR` to choose another cache directory or `--no-cache` to bypass
cache reads and writes. `--dry-run` can read existing entries but never writes them.
Store summaries report cached and fetched cards before filters and exclusions.

Build the index with this repository's public outputs:

```bash
catalog="$(nix build .#manifests --no-link --print-out-paths)"
nix run .#reps-runner -- index --stores stores.yaml --catalog "$catalog" --to site/index
```

Deploy the generated `site/index` directory alongside your site. The index command
reads the stores with AWS profiles; clients read public run objects without those
credentials.

`--catalog DIR` is required and points to the built manifest directory:
`<name>.json` files and optional `assets/<name>/` trees, as with `verify --catalog`.
The site's catalog is derived from the index, so an experiment with no published
runs never appears.

`--dry-run` prints each store's license and filtered run count and the files and
sizes it would write, without creating or deleting anything. Every invocation rebuilds
the whole index from complete run-object pairs. It deletes the output directory
and rewrites it in full, writing `index.json` last. Shards for experiments no
longer present are removed, together with their catalog entries and assets.
Unreadable, malformed or disappeared cards produce warnings and are skipped,
so healthy runs can still be indexed. Failure to list a store aborts the rebuild
before replacing the destination.

The root `index.json` lists experiment names, their run counts, the total count,
`stores` and `built_at`. `stores` has one
`{"url":"<public HTTPS base>","license":"<SPDX identifier>"}` entry per store, in
store-list order; `license` is `null` for an undeclared or malformed declaration.
Each `experiments/<experiment>/index.jsonl` contains one row
`{"store":"<public HTTPS base>","card":<run.json as a JSON value>}` per run.
The card is compactly re-serialized with Unicode retained and key order
preserved. This derived cache is never authoritative. Read the original card and
compressed stream from the row's store for the recorded bytes and decompressed lines.

The index includes `catalog.json` with current manifests, shared render hints and
versioned experiment hints for indexed experiments only. README assets are copied
to `catalog/assets/<name>/`, dereferencing the manifest directory's symlinks.
A missing manifest warns and leaves the experiment in the index through its runs,
without a manifest or experiment assets.
