"""Report the installed reference directory to the plugin's main session."""

import json
from pathlib import Path


if __name__ == "__main__":
    directory = (
        Path(__file__).resolve().parents[1] / "com.github.copilot" / "instructions"
    )
    print(
        json.dumps(
            {
                "additionalContext": (
                    f"Framework policy references are installed in {str(directory)!r}. "
                    "Use this directory to open the applicable references listed by the core rule."
                ),
            }
        )
    )
