"""reps-runner CLI.

Invoked through the mkExperiment wrapper, which bakes REPS_MANIFEST, REPS_EXPERIMENT_BIN,
REPS_SOURCE (per-experiment content identity), REPS_REV (pinned clean repo rev),
and REPS_TREE_HASH (packaging-tree narHash, when known)
into the environment. One invocation resolves one condition and executes one
run locally; there is no server in the execution path.
"""

from __future__ import annotations

import argparse
import json
import os
import random
import shlex
import sys
from pathlib import Path

from typing import Any, TypedDict

from reps_events import Json

from . import credentials
from .canonical import abbrev, condition_id
from .protocol import check_vocabulary_version, execute_run, validate_rev
from .schema import (
    Manifest,
    MissingParamsError,
    Params,
    SchemaError,
    bind_params,
    load_manifest,
    validate_realized,
    validate_spec,
)
from .shorthand import ShorthandError, parse_value
from .store import RunStore, resolve_data_dir
from .run_id import new_run_id


def _log(msg: str) -> None:
    print(f"reps: {msg}", file=sys.stderr)


def _sgr(text: str, *codes: str) -> str:
    """ANSI-styled on a terminal, not styled in all other places (pipes, CI, NO_COLOR)."""
    if not sys.stderr.isatty() or os.environ.get("NO_COLOR") or os.environ.get("TERM") == "dumb":
        return text
    return f"\033[{';'.join(codes)}m{text}\033[0m"


def _parse_kv(raw: str, flag: str) -> tuple[str, str]:
    key, sep, value = raw.partition("=")
    if not sep or not key.strip():
        raise SystemExit(f"reps: {flag} expects KEY=VALUE, got {raw!r}")
    return key.strip(), value


def seed(raw: str) -> int:
    """Signed 32-bit provider fields reject larger seeds."""
    value = int(raw)
    if not 0 <= value <= 2**31 - 1:
        raise argparse.ArgumentTypeError("seed must be an integer in 0..2147483647")
    return value


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="reps-runner", add_help=True,
                                epilog="Management commands: preview; credentials …; verify RUN_ID_OR_DIR; publish --to s3://BUCKET/PREFIX …; index --stores FILE --to DIR …")
    p.add_argument("--set", action="append", default=[], metavar="KEY=VALUE",
                   help="set a param (JSON, @file, or bare string); repeatable")
    # profile NAMES are argv-safe (values never are — they live in the 0600 store);
    # an explicit selection skips the picker and the remember question entirely
    p.add_argument("--credential", action="append", default=[], metavar="SET=NAME",
                   help="select a saved credential profile (repeatable)")
    p.add_argument("--profile", metavar="NAME",
                   help="AWS profile for --publish (default: boto3's normal resolution)")
    p.add_argument("--publish", metavar="s3://BUCKET/PREFIX",
                   help="publish the terminal run after verification")
    p.add_argument("--license", metavar="SPDX",
                   help="license for --publish, declared once for the prefix, or NONE to declare none; "
                        "resolved before the run starts")
    p.add_argument("--repository", metavar="REF",
                   help="repository for --publish that the run's commit belongs to, declared once for the prefix, "
                        "such as github:OWNER/REPO; resolved before the run starts")
    p.add_argument("--seed", type=seed, metavar="N",
                   help="run seed in 0..2147483647, recorded unchanged (random if omitted)")
    p.add_argument("--data-dir", metavar="DIR",
                   help="run data directory (default $REPS_DATA_DIR, then $XDG_DATA_HOME/reps or ~/.local/share/reps)")
    p.add_argument("--json", action="store_true", help="print recorded events as JSON lines to stdout")
    p.add_argument("--non-interactive", action="store_true",
                   help="never prompt for input; fail if required credentials cannot be resolved")
    p.add_argument("--allow-dirty-tree", action="store_true",
                   help="run when the build has no commit, such as a tree with changes to tracked files; "
                        "the run records no rev and cannot be published")
    p.add_argument("--dry-run", action="store_true",
                   help="print the resolved condition + hash, execute nothing")
    p.add_argument("--describe", action="store_true",
                   help="print the experiment schema JSON and exit")
    return p


def suggested_oneliner(manifest: Manifest) -> str:
    """The fully-declared invocation, each param bound to a real declared value:
    its `initial`, then its first suggestion, then an enum's first member — thus the
    printed command runs as-is. Each param stays on the command line — the
    oneliner IS the condition spec, no value hidden in defaults. Only a
    param the manifest names no value for anywhere gets a `<name>` placeholder."""
    sets: list[str] = []
    # presentation sequence: params can carry an `order` hint (task-level params first —
    # they are the ones a researcher cares about); ties break by name
    ordered = sorted(manifest["params"].items(),
                     key=lambda kv: (kv[1].get("order", 100), kv[0]))
    for name, pschema in ordered:
        suggestions = pschema.get("suggestions") or []
        enum_values = pschema["type"].get("values")
        value: Json
        if "initial" in pschema:
            value = pschema["initial"]
        elif suggestions:
            first = suggestions[0]
            value = first["value"] if isinstance(first, dict) else first
        elif pschema["type"].get("kind") == "enum" and enum_values:
            value = enum_values[0]
        else:
            sets.append(f"--set {shlex.quote(f'{name}=<{name}>')}")
            continue
        rendered = value if isinstance(value, str) else json.dumps(
            value, separators=(",", ":"))
        sets.append(f"--set {shlex.quote(f'{name}={rendered}')}")
    # the README's plain-Nix shape, run from a checkout; the preview's command
    # constructor renders the same shape
    return f"$(nix-build --no-out-link -A exec.{manifest['name']}) " + " ".join(sets)


class ResolvedCondition(TypedDict):
    params: Params
    cid: str


def resolve_condition(args: argparse.Namespace, manifest: Manifest,
                      source: str) -> ResolvedCondition:
    """Returns {params, cid} — the one condition this invocation runs."""
    overrides: Params = {}
    for entry in args.set:
        key, value = _parse_kv(entry, "--set")
        overrides[key] = parse_value(value)
    params = bind_params(manifest, overrides)
    validate_spec(params, manifest)
    cid = condition_id(manifest["name"], source, params)
    return {"params": params, "cid": cid}


def main() -> int:
    if sys.argv[1:2] == ["index"]:
        from .index import index_cli
        return index_cli(sys.argv[2:])

    if sys.argv[1:2] == ["publish"]:
        from .publish import publish_cli
        return publish_cli(sys.argv[2:])

    if sys.argv[1:2] == ["verify"]:
        from .verify import verify_cli
        return verify_cli(sys.argv[2:])

    # `reps-runner preview` serves the local data directory to a browser
    if sys.argv[1:2] == ["preview"]:
        from .preview import preview_cli
        return preview_cli(sys.argv[2:])

    # `reps-runner credentials …` manages the local credential file; it is a standalone
    # management command, not a run, thus a manifest/experiment env is not necessary.
    if sys.argv[1:2] == ["credentials"]:
        from .credentials import credentials_cli
        return credentials_cli(sys.argv[2:])

    parser = build_parser()
    args = parser.parse_args()
    if args.profile is not None and "=" in args.profile:
        parser.error("AWS --profile NAME cannot contain =; use --credential SET=NAME for credentials")
    if args.publish:
        from .publish import check_repository, check_spdx, parse_target, PublishError
        try:
            parse_target(args.publish)
            if args.license is not None:
                args.license = check_spdx(args.license)
            if args.repository is not None:
                check_repository(args.repository)
        except PublishError as exc:
            parser.error(str(exc))

    manifest_path = os.environ.get("REPS_MANIFEST")
    program = os.environ.get("REPS_EXPERIMENT_BIN")
    if not manifest_path or not program:
        _log("REPS_MANIFEST / REPS_EXPERIMENT_BIN not set — run via the experiment app "
             "(nix run reps#<experiment>)")
        return 2
    manifest = load_manifest(manifest_path)
    # Identity vs reproducibility: REPS_SOURCE is this experiment's content id — it
    # alone feeds the condition hash, thus editing one experiment subtree does not move
    # another's. REPS_REV is the pinned clean repo rev, recorded for reproducibility.
    source = os.environ.get("REPS_SOURCE") or "dirty:unknown"
    try:
        rev = validate_rev(os.environ.get("REPS_REV"))
    except ValueError:
        _log("rev must be a full lowercase hexadecimal commit hash")
        return 2
    tree_hash = os.environ.get("REPS_TREE_HASH") or None

    if args.describe:
        print(json.dumps(manifest, indent=2, sort_keys=True))
        return 0

    try:
        cond = resolve_condition(args, manifest, source)
    except MissingParamsError as exc:
        _log(f"error: {exc}")
        _log(f"bind every param on the command line — e.g.: {suggested_oneliner(manifest)}")
        return 2
    except (SchemaError, ShorthandError, OSError) as exc:
        _log(f"error: {exc}")
        return 2

    seed = args.seed if args.seed is not None else random.SystemRandom().getrandbits(31)

    if args.dry_run:
        print(f"experiment: {manifest['name']}\nsource:     {source}\nseed:       {seed}\n")
        print(f"condition {abbrev(cond['cid'])}  ({cond['cid']})")
        print(json.dumps(cond["params"], indent=2, sort_keys=True))
        return 0

    if rev is None and not args.allow_dirty_tree:
        _log("error: this build has no commit, thus the run cannot record what was built. "
             "The usual cause is a change to a tracked file that is not committed.")
        _log("commit the changes and build again, or pass --allow-dirty-tree to run with no rev "
             "(such a run cannot be published)")
        return 2

    try:
        check_vocabulary_version(manifest)
    except ValueError as exc:
        _log(str(exc))
        return 2

    home = resolve_data_dir(args.data_dir)
    home.mkdir(parents=True, exist_ok=True)
    _log(f"{manifest['name']}: condition {abbrev(cond['cid'])}, seed {seed}")

    def _json_out(envelope: dict[str, Any]) -> None:
        print(json.dumps(envelope, separators=(",", ":")), flush=True)

    json_out = _json_out if args.json else None

    # Credential resolution can prompt for first-use setup of an unconfigured
    # built-in (secrets do not touch argv), and the profile
    # picker when named profiles exist. Headless (non-terminal stdin or --non-interactive) it does not
    # prompt — remembered selection, then default profile, then exit 2 with the fix.
    realized = cond["params"]  # no distributions in the MVP: realized ARE the spec params
    interactive = sys.stdin.isatty() and not args.non_interactive
    spdx = repository = None
    if args.publish:
        from .publish import failure, resolve_store
        try:
            spdx, repository = resolve_store(args.publish, args.license, args.repository,
                                             profile=args.profile, interactive=interactive)
        except Exception as exc:
            _log(f"publish: {failure(exc)}")
            return 2
    selections = dict(_parse_kv(entry, "--credential") for entry in args.credential)
    try:
        credential_env = credentials.resolve_run_credentials(
            manifest, realized, experiment=manifest["name"], interactive=interactive,
            selections=selections)
    except ValueError as exc:
        _log(f"provisioning failed: {exc}")
        return 2

    try:
        try:
            validate_realized(realized, manifest)
        except SchemaError as exc:
            _log(f"provisioning failed: {exc}")
            return 2
        run_id = new_run_id()
        store = RunStore(home, cond["cid"], run_id, experiment=manifest["name"])
        label = f"[{abbrev(cond['cid'])}]"
        _log(f"{label} run {run_id} started")
        _log(f"  {_sgr('▸ store', '2')}  {_sgr(str(store.dir), '2')}")

        def on_event(envelope: dict[str, Any]) -> None:
            # an experiment's error-level log is the "why it failed" — say it on
            # the terminal as it occurs, not only in the stored stream
            ev: dict[str, Any] = envelope.get("event") or {}
            if ev.get("type") == "log" and ev.get("level") == "error":
                _log(f"{label} error: {ev.get('message')}")
            if json_out:
                json_out(envelope)

        result = execute_run(
            program=program,
            manifest=manifest,
            params=realized,
            condition_id=cond["cid"],
            source=source,
            rev=rev,
            tree_hash=tree_hash,
            seed=seed,
            store=store,
            run_id=run_id,
            on_event=on_event,
            credential_env=credential_env,
        )
        _log(f"{label} {result.run_id} {result.state} ({result.duration_s:.1f}s)")
        _log(f"  {_sgr('▸ view', '2')}   {_sgr('reps-runner preview' + (f' --data-dir {shlex.quote(args.data_dir)}' if args.data_dir else ''), '2')}")
    except KeyboardInterrupt:
        _log("interrupted — partial runs kept (garbage is data)")
        return 130
    if args.publish:
        from .publish import publish_run, failure
        try:
            publish_run(store.dir, args.publish, profile=args.profile, license=spdx, repository=repository,
                        manifest=Path(manifest_path), log=_log)
        except Exception as exc:
            _log(f"publish failed: {failure(exc)}")
    if result.state == "interrupted":
        return 130
    return 0 if result.state == "completed" else 1


if __name__ == "__main__":
    sys.exit(main())
