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
  topLevel = import (root + "/pkgs/top-level") {
    inherit pkgs uv2nix pyproject-nix pyproject-build-systems rev;
    narHash = if checkout == null then null else checkout.narHash;
  };
  registry = topLevel.mkRegistry (root + "/experiments");
in
registry.packages // { inherit pkgs; inherit (registry) exec; }
