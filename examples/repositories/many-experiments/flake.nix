{
  description = "Experiments that run on REPS, kept in their own repository";

  inputs.reps.url = "github:antimemes/REPS";

  outputs = { self, reps }:
    let
      system = "x86_64-linux";
      registry = reps.lib.mkRegistry { inherit self system; experiments = "experiments"; };
    in
    {
      apps.${system} = registry.apps;
      packages.${system} = registry.packages;
    };
}
