"""Run one framework inspection within a deadline shorter than the CLI timeout."""

import json
import os
import signal
import subprocess
import sys
import time
from contextlib import suppress

INSPECTION_SECONDS = 6
CLEANUP_SECONDS = 0.5


def deny(reason):
    print(json.dumps({"permissionDecision": "deny", "permissionDecisionReason": reason}), flush=True)
    return 0


def inspect(script, shell):
    deadline = time.monotonic() + INSPECTION_SECONDS
    try:
        worker = subprocess.Popen([shell, script, "--inspect"], stdout=subprocess.PIPE, start_new_session=True)
    except OSError:
        return deny("Framework guard could not start inspection.")
    try:
        output, _ = worker.communicate(timeout=max(0, deadline - time.monotonic()))
    except subprocess.TimeoutExpired:
        with suppress(ProcessLookupError):
            os.killpg(worker.pid, signal.SIGKILL)
        worker.stdout.close()
        with suppress(subprocess.TimeoutExpired):
            worker.wait(timeout=CLEANUP_SECONDS)
        return deny("Framework guard inspection timed out.")
    if worker.returncode != 0:
        return deny("Framework guard could not complete inspection.")
    if output:
        try:
            decision = json.loads(output)
        except (ValueError, UnicodeError):
            decision = None
        if (
            not isinstance(decision, dict)
            or decision.get("permissionDecision") != "deny"
            or not isinstance(decision.get("permissionDecisionReason"), str)
            or not decision["permissionDecisionReason"]
        ):
            return deny("Framework guard produced an invalid decision.")
        sys.stdout.buffer.write(output)
    return 0


if __name__ == "__main__":
    sys.exit(inspect(sys.argv[1], sys.argv[2]))
