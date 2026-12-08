---
name: framework-review
description: "Review a code change, working-tree diff, commit, or branch against a base for code quality, security, and lint. Use when asked to review a change set."
---

# Framework review

Open the [parallel review procedure](../../com.github.copilot/instructions/review-procedure.md)
and follow it in the main session. If the procedure is unavailable, report
an incomplete review and identify the missing input.

Pin the change set and fingerprint the captured inputs before dispatching the
code-quality, security, and report-only linter lanes. Use the active framework's
verdict checker with host-observed agent identities and invocation handles
before synthesizing findings. Preserve each lane's coverage and any blocking
findings when another lane is unavailable.
