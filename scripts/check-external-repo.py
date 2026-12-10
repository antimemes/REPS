"""Build and run each example in examples/repositories/ as a repository of its own, through both doors.

The examples have no flake.lock and no uv.lock: a lock in this repository would pin
REPS to an earlier commit of itself. This check makes the locks against a scratch
commit of this checkout, as an author does against REPS.
"""

from pathlib import Path
import json
import shutil
import subprocess
import tempfile
import time

REPO = Path(__file__).resolve().parents[1]
IGNORE = shutil.ignore_patterns(
    ".git", ".venv", "__pycache__", "result", "result-*", "flake.lock", "uv.lock",
)
# example -> experiment -> the result it reports for count=4
EXAMPLES = {
    "one-experiment": {"example-count": {"count": 4}},
    "many-experiments": {"example-count": {"count": 4}, "example-square": {"square": 16}},
}
NIX = ["--extra-experimental-features", "nix-command flakes"]
GIT = ["git", "-c", "user.name=check", "-c", "user.email=check@example.invalid"]


def output(*command, cwd):
    return subprocess.check_output(command, cwd=cwd, text=True).strip()


def commit(directory, message):
    subprocess.check_call([*GIT, "add", "-A"], cwd=directory)
    subprocess.check_call([*GIT, "commit", "-q", "-m", message], cwd=directory)
    return output("git", "rev-parse", "HEAD", cwd=directory)


def replace_once(path, old, new):
    """A changed example must stop this check with an error, not leave it pointing at GitHub."""
    text = path.read_text()
    assert text.count(old) == 1, f"{path.name} no longer contains one: {old}"
    path.write_text(text.replace(old, new))


def card(data):
    cards = list(data.glob("runs/*/*/run.json"))
    assert len(cards) == 1, f"expected one run in {data}, found {len(cards)}"
    return cards[0].parent.parent.name, json.loads(cards[0].read_text())


started = time.monotonic()
with tempfile.TemporaryDirectory(prefix="reps-external-") as directory:
    root = Path(directory)
    reps = root / "reps"

    # This REPS as a commit: the files git tracks, as they are in the checkout.
    for relative in output("git", "ls-files", "-z", cwd=REPO).split("\0"):
        source = REPO / relative
        if relative and (source.is_file() or source.is_symlink()):
            (reps / relative).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, reps / relative, follow_symlinks=False)
    subprocess.check_call(["git", "init", "-q", str(reps)])
    locked = commit(reps, "REPS")
    system = output("nix", *NIX, "eval", "--impure", "--raw", "--expr", "builtins.currentSystem", cwd=root)

    for example, experiments in EXAMPLES.items():
        # The example as a repository of its own, with REPS at that commit.
        lab = root / example
        shutil.copytree(REPO / "examples" / "repositories" / example, lab, ignore=IGNORE)
        replace_once(lab / "flake.nix", "github:antimemes/REPS", f"git+file://{reps}")
        replace_once(lab / "default.nix",
            'builtins.fetchTarball "https://github.com/antimemes/REPS/archive/<commit>.tar.gz"', str(reps))
        if system != "x86_64-linux":
            replace_once(lab / "flake.nix", 'system = "x86_64-linux"', f'system = "{system}"')
        for project in lab.rglob("pyproject.toml"):
            replace_once(project, 'git = "https://github.com/antimemes/REPS"', f'git = "file://{reps}"')
            subprocess.check_call(["uv", "lock", "-q"], cwd=project.parent)
        subprocess.check_call(["git", "init", "-q", str(lab)])
        subprocess.check_call([*GIT, "add", "-A"], cwd=lab)
        subprocess.check_call(["nix", *NIX, "flake", "lock"], cwd=lab)
        revision = commit(lab, "example")

        for name, results in experiments.items():
            flake = output("nix", *NIX, "eval", "--raw", f".#packages.{system}.experiment-{name}.drvPath", cwd=lab)
            classic = output("nix-instantiate", "-A", f"experiment-{name}", cwd=lab)
            assert flake == classic, f"{example}: {name}: the doors build different derivations\n{flake}\n{classic}"
            arguments = ["--set", "count=4", "--seed", "1", "--non-interactive", "--data-dir"]
            data = root / "data" / example / name
            launcher = output("nix-build", "--no-out-link", "-A", f"exec.{name}", cwd=lab)
            subprocess.check_call([launcher, *arguments, str(data / "classic")], cwd=lab)
            subprocess.check_call(["nix", *NIX, "run", f".#{name}", "--", *arguments, str(data / "flake")], cwd=lab)
            conditions = set()
            for door in ("classic", "flake"):
                condition, run = card(data / door)
                conditions.add(condition)
                assert run["lifecycle"]["state"] == "completed", f"{example}: {name} [{door}]: {run['lifecycle']}"
                assert run["derived"]["results"] == results, f"{example}: {name} [{door}]: {run['derived']['results']}"
                assert run["provenance"]["rev"] == revision, (
                    f"{example}: {name} [{door}]: recorded {run['provenance'].get('rev')}, the example is at {revision}")
            assert len(conditions) == 1, f"{example}: {name}: the doors give different conditions: {conditions}"
            print(f"{example}: {name}: both doors build the same derivation and record commit {revision[:12]}", flush=True)

    # A change to a tracked file leaves no commit to record: the run is refused, or runs
    # with no rev when the author allows it.
    lab = root / "one-experiment"
    with (lab / "package.nix").open("a") as file:
        file.write("# Dirty tree probe.\n")
    launcher = output("nix-build", "--no-out-link", "-A", "exec.example-count", cwd=lab)
    arguments = ["--set", "count=4", "--seed", "1", "--non-interactive", "--data-dir", str(root / "data" / "dirty")]
    refused = subprocess.run([launcher, *arguments], cwd=lab, text=True, capture_output=True)
    assert refused.returncode == 2 and "--allow-dirty-tree" in refused.stderr, refused.stderr
    assert not (root / "data" / "dirty").exists(), "a refused run wrote files"
    subprocess.check_call([launcher, *arguments, "--allow-dirty-tree"], cwd=lab)
    _, run = card(root / "data" / "dirty")
    assert run["lifecycle"]["state"] == "completed" and "rev" not in run["provenance"], run["provenance"]
    print("dirty tree: refused, and runs with no rev under --allow-dirty-tree", flush=True)

    # A REPS whose reps-events is not the code the example locks stops the Python build.
    with (reps / "lib/reps-events/reps_events/emit.py").open("a") as file:
        file.write("\n# Library check probe.\n")
    changed = commit(reps, "change reps-events")
    lab = root / "many-experiments"
    doors = {
        "classic": ["nix-instantiate", "-A"],
        "flake": ["nix", *NIX, "eval", "--raw", "--override-input", "reps", f"git+file://{reps}?rev={changed}"],
    }
    attribute = {"classic": "experiment-{}", "flake": f".#packages.{system}.experiment-{{}}.drvPath"}
    for door, command in doors.items():
        result = subprocess.run([*command, attribute[door].format("example-square")],
            cwd=lab, text=True, capture_output=True)
        assert result.returncode != 0, f"[{door}]: a REPS with other reps-events code was accepted"
        for expected in (
            f"pins reps-events at REPS commit {locked}",
            f"the REPS that this build uses (commit {changed})",
            f'rev = "{changed}"',
        ):
            assert expected in result.stderr, f"[{door}]: missing from the error: {expected}\n{result.stderr}"
        # The shell experiment locks no REPS library.
        subprocess.check_call([*command, attribute[door].format("example-count")],
            cwd=lab, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print(f"library check [{door}]: other reps-events code is refused", flush=True)

    print(f"External repository checks passed in {time.monotonic() - started:.2f}s")
