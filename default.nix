# Classic entrypoint — Nix, nixpkgs-style: no flakes, no flake-compat. The
# flake and this file are two doors into the same pkgs/top-level; nixpkgs is pinned
# to the SAME revision by reading the authoritative flake.lock.
#
#   nix-build -A experiment-inspect-hello && ./result/bin/reps-inspect-hello …
#   nix-build https://github.com/antimemes/REPS/archive/main.tar.gz \
#     -A experiment-inspect-hello
#
# Provenance, in a checkout: the build reads the tree from git, as the flake door does.
# A clean tree is built from its commit, which runs record as rev. Changes to tracked
# files are built without a rev. Untracked files are not part of the build.
#
# Provenance, in an archive: there is no .git. Git stamps the commit hash into
# .git-revision when generating an archive (export-subst — GitHub tarballs included),
# and runs record that.
let
  checkout =
    if builtins.pathExists ./.git then builtins.fetchGit { url = ./.; shallow = true; } else null;
  # The fetched tree as a path value, as ./. is through the flake door. Each use copies
  # what it reads into the store, thus no dependency is lost with the string context.
  root = if checkout == null then ./. else /. + builtins.unsafeDiscardStringContext checkout.outPath;
  lockedSources = import (root + "/pkgs/locked-sources.nix") { };
  stampRev =
    let m = builtins.match "([0-9a-f]{40})[[:space:]]*" (builtins.readFile (root + "/.git-revision"));
    in if m == null then null else builtins.head m;
  rev =
    if checkout == null then stampRev
    else if checkout.rev == "0000000000000000000000000000000000000000" then null
    else checkout.rev;
in
{ system ? builtins.currentSystem
, nixpkgs ? lockedSources.nixpkgs
, uv2nix ? lockedSources.uv2nix
, pyproject-nix ? lockedSources.pyproject-nix
, pyproject-build-systems ? lockedSources.pyproject-build-systems
, pkgs ? import nixpkgs { inherit system; }
}:
let
  inherit (pkgs) lib;
  topLevel = import (root + "/pkgs/top-level") {
    inherit pkgs uv2nix pyproject-nix pyproject-build-systems rev;
    narHash = if checkout == null then null else checkout.narHash;
  };
  repsPkgs = topLevel.mkRegistry (root + "/experiments") // { inherit (topLevel) reps reps-runner; };

  runnables =
    { inherit (repsPkgs) reps-runner; }
    // lib.mapAttrs' (name: exp: lib.nameValuePair "experiment-${name}" exp.app)
      repsPkgs.experiments;
in
runnables
// {
  inherit pkgs;
  manifests = repsPkgs.manifests;


  # `exec.<name>`: the classic mirror of the flake's APP namespace — bare names for
  # experiments, reps- prefix for tools, as in `nix run .#<name>`. The output
  # IS the executable (a symlink resolved through lib.getExe, i.e. meta.mainProgram).
  # Thus no binary-name knowledge is necessary for the flakeless one-liner:
  #   $(nix-build --no-out-link -A exec.inspect-hello) --set …
  exec = lib.mapAttrs
    (name: drv: pkgs.runCommand "exec-${name}" { } "ln -s ${lib.getExe drv} $out")
    ({ inherit (repsPkgs) reps-runner; }
      // lib.mapAttrs (_: exp: exp.app) repsPkgs.experiments);
}
