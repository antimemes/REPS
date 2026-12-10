{
  description = "REPS: replications of multi-agent safety experiments";

  # channel tarball, not github: channels.nixos.org serves an immutable-link header.
  # Thus the lock pins the permanent release URL (the one nix-channel users mirror).
  # Stable, not unstable: experiment closures and env fingerprints should churn on
  # NixOS releases (~6 months), not on each channel advance.
  inputs.nixpkgs.url = "https://channels.nixos.org/nixos-26.05/nixexprs.tar.xz";

  inputs.pyproject-nix = { url = "github:pyproject-nix/pyproject.nix"; flake = false; };
  inputs.uv2nix = { url = "github:pyproject-nix/uv2nix"; flake = false; };
  inputs.pyproject-build-systems = { url = "github:pyproject-nix/build-system-pkgs"; flake = false; };

  # prose lint for comments/docstrings/docs. Pinned to the `latest` tag, which
  # upstream moves on each release (`nix flake update memelint` to bump); follows
  # our nixpkgs, thus the build shares this toolchain. Source build, no cache.
  inputs.memelint = { url = "github:antimemes/memelint/latest"; inputs.nixpkgs.follows = "nixpkgs"; };

  outputs = { self, nixpkgs, pyproject-nix, uv2nix, pyproject-build-systems, memelint }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system:
        f (import nixpkgs { inherit system; }));
      topLevelFor = repo: pkgs: import ./pkgs/top-level { inherit pkgs pyproject-nix uv2nix pyproject-build-systems; rev = repo.rev or null; narHash = repo.narHash or null; repsRev = self.rev or null; };
      # `self` is the calling flake; for the other arguments see mkRegistryFromTree in
      # pkgs/top-level.
      mkRegistry = { self, system, ... }@args:
        (topLevelFor self (import nixpkgs { inherit system; })).mkRegistryFromTree
          (removeAttrs args [ "self" "system" ] // { tree = /. + builtins.unsafeDiscardStringContext self.outPath; });
      # REPS's own registry: the experiments in ./experiments, with the tools they use.
      registryFor = pkgs: mkRegistry { inherit self; inherit (pkgs.stdenv.hostPlatform) system; experiments = "experiments"; };
    in
    {
      # A flake with experiments of its own takes REPS as an input and calls mkRegistry
      # on itself:
      #
      #   registry = reps.lib.mkRegistry { inherit self system; experiments = "experiments"; };
      #   apps.${system} = registry.apps; packages.${system} = registry.packages;
      lib = { inherit mkRegistry; };

      # `nix run .#reps-runner -- credentials …` to manage local model credentials
      # (endpoints + keys), which the runner injects into experiments, thus they do not
      # land in params or on the command line.
      apps = forAllSystems (pkgs:
        let inherit (registryFor pkgs) apps;
        in apps // { default = apps.reps-runner; });

      packages = forAllSystems (pkgs: (registryFor pkgs).packages);

      # lean by design: pure builds only (registry-wide manifest eval + the tools).
      # The impure entrypoint identity checks
      # cannot be derivations (they invoke nix / must have network) and live in
      # scripts/ + CI instead.
      checks = forAllSystems (pkgs:
        let
          registry = registryFor pkgs;
          experimentChecks = nixpkgs.lib.mapAttrs
            (name: experiment: pkgs.linkFarm "${name}-tests"
              (nixpkgs.lib.mapAttrsToList (test: path: { name = test; inherit path; })
                experiment.passthru.tests))
            (nixpkgs.lib.filterAttrs (_: experiment: (experiment.passthru.tests or { }) != { })
              registry.experiments);
        in
        {
          inherit (registry.packages) manifests reps-runner;
          identity-lock = pkgs.runCommand "identity-lock" { } ''
            echo ${nixpkgs.lib.escapeShellArg (builtins.toJSON (topLevelFor self pkgs).reps.tests.identity-lock)} > $out
          '';
        } // experimentChecks);

      devShells = forAllSystems (pkgs: {
        default = import ./shell.nix { inherit pkgs; memelintSrc = memelint; };
      });
    };
}
