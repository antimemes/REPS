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
#
# A repository with experiments of its own imports this file, pinned, and calls
# mkRegistry on itself:
#
#   (import reps { }).mkRegistry { root = ./.; experiments = "experiments"; }
let
  # The tree and the provenance of the repository at `directory`.
  resolve = directory:
    let
      checkout =
        if builtins.pathExists (directory + "/.git")
        then builtins.fetchGit { url = directory; shallow = true; }
        else null;
      stamp = directory + "/.git-revision";
      stampRev =
        let m = builtins.match "([0-9a-f]{40})[[:space:]]*" (builtins.readFile stamp);
        in if builtins.pathExists stamp && m != null then builtins.head m else null;
    in
    {
      # The fetched tree as a path value, as ./. is through the flake door. Each use copies
      # what it reads into the store, thus no dependency is lost with the string context.
      root = if checkout == null then directory else /. + builtins.unsafeDiscardStringContext checkout.outPath;
      rev =
        if checkout == null then stampRev
        else if checkout.rev == "0000000000000000000000000000000000000000" then null
        else checkout.rev;
      narHash = if checkout == null then null else checkout.narHash;
    };
  inherit (resolve ./.) root rev;
  lockedSources = import (root + "/pkgs/locked-sources.nix") { };
in
{ system ? builtins.currentSystem
, nixpkgs ? lockedSources.nixpkgs
, uv2nix ? lockedSources.uv2nix
, pyproject-nix ? lockedSources.pyproject-nix
, pyproject-build-systems ? lockedSources.pyproject-build-systems
, pkgs ? import nixpkgs { inherit system; }
}:
let
  topLevelFor = repo: import (root + "/pkgs/top-level") {
    inherit pkgs uv2nix pyproject-nix pyproject-build-systems;
    inherit (repo) rev narHash;
    repsRev = rev;
  };
  # `root` is the repository's root directory; for the other arguments see
  # mkRegistryFromTree in pkgs/top-level.
  mkRegistry = { root, ... }@args:
    let repo = resolve root;
    in (topLevelFor repo).mkRegistryFromTree (removeAttrs args [ "root" ] // { tree = repo.root; });
  registry = mkRegistry { root = ./.; experiments = "experiments"; };
in
registry.packages // { inherit pkgs mkRegistry; inherit (registry) exec; }
