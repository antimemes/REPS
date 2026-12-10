{ reps, writeShellApplication, jq, reps-runner }:
let
  program = writeShellApplication {
    name = "example-count-program";
    runtimeInputs = [ jq reps-runner ];
    text = ''
      count="$(jq -er '.count')"
      reps-emit result --name count --value "$count"
    '';
  };
in
{
  example-count = reps.mkExperiment {
    name = "example-count";
    summary = "Record an explicitly supplied count.";
    src = ./package.nix;
    inherit program;
    params = with reps.types; {
      count = param int {
        description = "Integer to record in the run results.";
        initial = 3;
      };
    };
    results = [
      {
        name = "count";
        type = reps.types.int;
        label = "Recorded count";
        description = "The supplied count echoed by the program.";
      }
    ];
  };
}
