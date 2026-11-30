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
# `origin` is the fetchable ref, without a rev, of the repository whose experiments
# are called ("github:owner/repo"); `rev` and `narHash` describe its tree (null = unknown).
{ pkgs, pyproject-nix, uv2nix, pyproject-build-systems, origin, rev ? null, narHash ? null }:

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
      inherit origin rev narHash;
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

  # The registry of a directory of experiment directories: each one's experiments
  # in one flat set, refusing name collisions, and the catalog of their manifests.
  mkRegistry = directory:
    let
      dirNames =
        if builtins.pathExists directory then
          lib.attrNames
            (lib.filterAttrs
              (name: _: builtins.pathExists (directory + "/${name}/package.nix"))
              (builtins.readDir directory))
        else [ ];
      experiments = lib.foldl'
        (acc: name:
          let
            set = experimentsIn name (directory + "/${name}");
            dup = builtins.attrNames (builtins.intersectAttrs acc set);
          in
          if dup != [ ] then throw "duplicate experiment name(s): ${toString dup}"
          else acc // set)
        { }
        dirNames;
    in
    {
      inherit experiments;
      manifests = pkgs.linkFarm "reps-manifests"
        (lib.concatLists (lib.mapAttrsToList
          (name: exp: [{ name = "${name}.json"; path = exp.manifest; }]
            ++ lib.optional (exp.readmeAssets != null) {
              name = "assets/${name}"; path = exp.readmeAssets;
            }) experiments));
    };

in
{
  inherit (scope) reps reps-runner;
  inherit experimentsIn mkRegistry;
}
