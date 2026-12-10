{
  description = "One experiment that runs on REPS, kept in its own repository";

  inputs.reps.url = "github:antimemes/REPS";

  outputs = { self, reps }:
    let
      system = "x86_64-linux";
      registry = reps.lib.mkRegistry { inherit self system; package = "."; };
    in
    {
      apps.${system} = registry.apps;
      packages.${system} = registry.packages;
    };
}
