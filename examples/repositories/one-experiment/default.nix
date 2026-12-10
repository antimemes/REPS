let
  reps = import (builtins.fetchTarball "https://github.com/antimemes/REPS/archive/<commit>.tar.gz") { };
  registry = reps.mkRegistry { root = ./.; package = "."; };
in
registry.packages // { inherit (registry) exec; }
