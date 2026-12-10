import json
import sys

from reps_events import Result, emit


def main() -> None:
    count = json.load(sys.stdin)["count"]
    emit(Result(name="square", value=count * count))
