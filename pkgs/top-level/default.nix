# The wiring: REPS's tools are defined in a callPackage scope here, all-packages.nix
# style, and the experiments of a directory are called through it. Entries are
# functions of their dependencies; the scope injects them by argument name and makes
# everything overridable.
#
# The registry convention:
#
#   experiments/<dir>/package.nix → an attrset of experiments, one attr for each
#   experiment name. One directory usually declares one experiment, but can declare
#   several backed by the same code (impossiblebench, inspect_evals). Each value is
#   an reps.mkExperiment result ({ app, manifest, name }).
#
# experiments/ holds experiment code only; everything REPS-specific (this wiring,
# build-support, tool packaging) lives in pkgs/ and the tools' source trees
# (runner/).
#
# `rev` and `narHash` describe the tree of the repository whose experiments are called
# (null = unknown). `repsRev` is the commit of this REPS (null = unknown).
{ pkgs, pyproject-nix, uv2nix, pyproject-build-systems, rev ? null, narHash ? null, repsRev ? null }:

let
  inherit (pkgs) lib;

  scope = lib.makeScope pkgs.newScope (final: {
    pyproject-nix = import pyproject-nix { inherit lib; };
    uv2nix = import uv2nix { inherit lib; inherit (final) pyproject-nix; };
    pyproject-build-systems = import pyproject-build-systems {
      inherit lib;
      inherit (final) pyproject-nix uv2nix;
    };

    # build support — the `reps` attrset experiment declarations take as an argument.
    reps = final.callPackage ../build-support {
      inherit rev narHash repsRev;
    };

    # REPS's tools; the reps- prefix keeps them out of the registry's bare namespace.
    # The runner is packaged from its uv.lock (uv2nix) — see runner/default.nix,
    # and why its workspace import cannot go through reps.cleanImport.
    reps-runner = final.callPackage ../../runner { };
  });

  # The experiments one directory declares:
  # <directory>/package.nix → { <experiment-name> = mkExperiment …; }
  experimentsIn = name: directory:
    let
      markdown = directory + "/README.md";
      hasMarkdown = builtins.pathExists markdown;
    in
    # callPackage decorates the set with override/overrideDerivation — drop those
    removeAttrs
      (scope.callPackage (directory + "/package.nix") {
        # A directory can declare several experiments; they share its README.
        # Markdown ships in manifests, with images in the catalog assets.
        reps = scope.reps // {
          mkExperiment = args: let experiment = scope.reps.mkExperiment (args // {
            readme = if hasMarkdown then builtins.readFile markdown else null;
            # Package committed images; illustration tools are not build inputs.
            readmeAssets = lib.cleanSourceWith {
              src = directory;
              name = "reps-readme-assets-${name}";
              filter = path: type: (type == "directory"
                && !(lib.hasPrefix "." (baseNameOf path))
                && !(builtins.elem (baseNameOf path) [ "node_modules" "__pycache__" ])) ||
                (type == "regular" && builtins.match ".*\\.(svg|png|jpg|jpeg|gif|webp)" path != null);
            };
          }); in experiment // lib.optionalAttrs (builtins.pathExists (directory + "/tests/default.nix")) {
            # Keep nixpkgs' passthru.tests convention on our experiment attrset.
            passthru = (experiment.passthru or { }) // {
              tests = removeAttrs
                (scope.callPackage (directory + "/tests/default.nix") { inherit experiment; })
                [ "override" "overrideDerivation" ];
            };
          };
        };
      })
      [ "override" "overrideDerivation" ];

  # The experiments of a directory of experiment directories, in one flat set,
  # refusing name collisions.
  experimentsUnder = directory:
    lib.foldl'
      (acc: name:
        let
          set = experimentsIn name (directory + "/${name}");
          dup = builtins.attrNames (builtins.intersectAttrs acc set);
        in
        if dup != [ ] then throw "duplicate experiment name(s): ${toString dup}"
        else acc // set)
      { }
      (lib.attrNames
        (lib.filterAttrs
          (name: _: builtins.pathExists (directory + "/${name}/package.nix"))
          (builtins.readDir directory)));

  # The registry of a repository: its experiments, and what a door hands out for them.
  # The doors' mkRegistry resolves a repository to its `tree` and calls this. Exactly
  # one of `experiments` and `package` gives a path relative to the tree: `experiments`
  # is a directory of experiment directories; `package` is one experiment directory
  # ("." when the repository is the experiment).
  mkRegistryFromTree = { tree, experiments ? null, package ? null }:
    assert lib.assertMsg ((experiments == null) != (package == null))
      "mkRegistry: give exactly one of `experiments` and `package`";
    registryOf (
      if package != null then experimentsIn "package" (tree + "/${package}")
      else experimentsUnder (tree + "/${experiments}")
    );

  # Namespace policy (flat, as in `nixpkgs#dig`): experiments get bare names in `apps`
  # and `exec` — they are the product and the headline oneliner
  # (`nix run reps#inspect-hello`). REPS's tools carry the `reps-` prefix
  # (`reps-runner`). Thus the bare namespace belongs to the registry and name
  # collisions are a curation duty, as in nixpkgs.
  registryOf = experiments:
    let
      runnables = { inherit (scope) reps-runner; } // lib.mapAttrs (_: exp: exp.app) experiments;
    in
    {
      inherit experiments;

      # Flake apps: `nix run .#<name>`.
      apps = lib.mapAttrs (_: drv: { type = "app"; program = lib.getExe drv; }) runnables;

      packages = { inherit (scope) reps-runner; }
        // lib.mapAttrs' (name: exp: lib.nameValuePair "experiment-${name}" exp.app) experiments
        // {
        # The catalog of the experiments' manifests.
        manifests = pkgs.linkFarm "reps-manifests"
          (lib.concatLists (lib.mapAttrsToList
            (name: exp: [{ name = "${name}.json"; path = exp.manifest; }]
              ++ lib.optional (exp.readmeAssets != null) {
                name = "assets/${name}"; path = exp.readmeAssets;
              }) experiments));
      };

      # The classic mirror of `apps`. The output IS the executable (a symlink resolved
      # through lib.getExe, i.e. meta.mainProgram). Thus no binary-name knowledge is
      # necessary for the flakeless one-liner:
      #   $(nix-build --no-out-link -A exec.inspect-hello) --set …
      exec = lib.mapAttrs
        (name: drv: pkgs.runCommand "exec-${name}" { } "ln -s ${lib.getExe drv} $out")
        runnables;
    };

in
{
  inherit (scope) reps reps-runner;
  inherit experimentsIn mkRegistryFromTree;
}
