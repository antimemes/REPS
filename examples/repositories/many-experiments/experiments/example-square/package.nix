{ reps, pkgs }:
let
  env = reps.mkPythonEnv {
    name = "example-square-env";
    workspaceRoot = ./.;
    python = pkgs.python313;
  };
in
{
  example-square = reps.mkExperiment {
    name = "example-square";
    summary = "Record the square of a count.";
    src = ./.;
    program = "${env}/bin/example-square";
    params = with reps.types; {
      count = param int {
        description = "Integer to square.";
        initial = 3;
      };
    };
    results = [
      {
        name = "square";
        type = reps.types.int;
        label = "Square";
        description = "The supplied count multiplied by itself.";
      }
    ];
  };
}
