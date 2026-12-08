# Structured Review Format

**Enforcement:** SubagentStop hook subagent-verdict-guard.sh can request one correction for a missing `**Verdict:**` line when invocation evidence is available. Consumer-side missing-verdict handling remains authoritative.

When producing review output — whether from a dedicated review agent, the linter, or a self-review pass — use this structured format.

## Severity Classification

Every finding must be assigned one of these severity levels:

* **Critical** — data loss, security vulnerability, or outage risk. Must be fixed before merge.
* **Error** — incorrect behavior, logic bug, or broken functionality. Must be fixed before merge.
* **Warning** — code smell, design concern, or non-idiomatic pattern. Should be addressed but does not block merge.
* **Info** — suggestion, minor improvement, or style observation. Optional to address.

## Findings Table

Present all findings in a single `## Findings` section with this table format:

```markdown
## Findings

| Severity | File | Line | Finding |
| --- | --- | --- | --- |
| Critical | src/auth.py | 42 | SQL injection via unsanitized user input |
| Warning | lib/utils.ts | 118 | Unused import — `lodash` is imported but never referenced |
```

Every finding must include a `file:line` reference. Do not report findings without location information.

### Multi-reviewer synthesis — the `Source` column

When an orchestrator merges findings from **more than one reviewer** into a single table (for example the `/review` command, which fans out to `code-review-expert`, `security-review-expert`, and `linter`), add a `Source` column as the **last** column, identifying which reviewer produced each finding:

```markdown
## Findings

| Severity | File | Line | Finding | Source |
| --- | --- | --- | --- | --- |
| Critical | src/auth.py | 42 | SQL injection via unsanitized user input | security-review-expert |
| Warning | lib/utils.ts | 118 | Unused import — `lodash` is never referenced | code-review-expert |
```

The `Source` column is **required only for multi-reviewer output** and is omitted for single-reviewer output — a solo review agent uses the four-column table above unchanged.

For the full fan-out-shape comparison (divergence vs. replication vs. multi-reviewer command), see the Fan-Out Shapes and Aggregation Policy table in [orchestrator-protocol.instructions.md](orchestrator-protocol.instructions.md).

## Verdict

Use one exact machine-readable verdict line outside code examples. It is the final nonblank line except for `UNABLE_TO_REVIEW`, which ends with the one-line reason immediately below the verdict. Put examples containing verdicts or raw HTML in fenced code blocks. The parent review workflow checks the original response with the shared verdict checker before aggregation.

```markdown
**Verdict:** PASS | PASS_WITH_WARNINGS | NEEDS_CHANGES | UNABLE_TO_REVIEW
```

* **PASS** — no findings, or Info-only findings.
* **PASS_WITH_WARNINGS** — Warning-level findings exist but no Critical or Error findings.
* **NEEDS_CHANGES** — one or more Critical or Error findings. The review does not pass.
* **UNABLE_TO_REVIEW** — required review coverage is unavailable. See below.

For the linter lane, record the files and configuration used, checks performed,
findings, and any unavailable coverage. A blocking finding on matching inputs
requires `NEEDS_CHANGES` with the coverage gap reported in the body. Missing
required lint coverage without a known blocker requires `UNABLE_TO_REVIEW`.

An optional expertise appendix can use a top-level Markdown fence labeled
`EXPERTISE_CANDIDATES`. Close the fence before the terminal verdict and keep
any required reason immediately below the verdict. The verdict checker treats
the body as opaque under its existing fence grammar. An integration must
preserve the response's host-observed invocation handle and agent identity.
The expertise consumer owns candidate validation and attribution. Confirm
this envelope with the expertise plugin before enabling it there.

### Unable to Review

A review agent that cannot form a judgment — the diff is inaccessible, unreadable, or empty; the target is outside the reviewer's stated domain entirely; required tooling is missing and no report-only fallback exists — MUST NOT default to `PASS`. `PASS` asserts "reviewed, no blocking findings"; it is never a stand-in for "did not review." Emit `**Verdict:** UNABLE_TO_REVIEW` followed immediately by a one-line reason, matching the code-review and security-review profiles (e.g. "diff argument did not resolve to a valid ref" or "target file is binary and cannot be reviewed"). `UNABLE_TO_REVIEW` is not a passing state and not a failing state — it is an incomplete-review signal. Downstream aggregation (`consensus-by-replication.instructions.md`, and any multi-reviewer command's most-severe-wins policy) treats it as equivalent to a research agent's `BLOCKED` return (see Return Contract in `research-parallelism.instructions.md`).

**Not valid reasons for `UNABLE_TO_REVIEW`:** the diff is large, the change is architecturally complex, the reviewer is uncertain about one judgment call, or the reviewer disagrees with the change's approach. Size and complexity are reasons to review more carefully, not reasons to decline — report uncertainty as an Info-severity finding with the caveat stated, and disagreement with an approach is a Warning or Error finding, not an inability to review. `UNABLE_TO_REVIEW` is reserved for the review being genuinely impossible to perform, not merely hard.

### Fail-Closed Default for a Missing Verdict Line

A crashed or timed-out review invocation is `BLOCKED` per `research-parallelism.instructions.md`, even if it emitted partial text; invocation failure takes precedence over that partial body. In replication, two `PASS` responses and one crashed invocation leave effective N=2 and require escalation.

A normally returned, readable review response with no `**Verdict:**` line — for example, truncated prose or malformed verdict formatting — is treated as `NEEDS_CHANGES` by the consuming orchestrator, never as `PASS`. (The subagentStop guard may request one correction when invocation evidence is available. The consumer-side default remains authoritative whether or not the hook fires.) This is a fail-closed default: an orchestrator that cannot confirm a review passed must not proceed as though it did. This deliberately does not match the research-agent default in `research-parallelism.instructions.md` (`PARTIAL`) — a partial finding on a research question is still usable input; a review response with no verdict is not usable evidence that a diff is safe to merge.

## When this rule applies

* Any agent performing code review (dedicated review agents, linter, self-review)
* PR review output
* Post-implementation review findings

## When this rule does not apply

* Exploratory research or question-answering — not every analysis needs a verdict
* Informal single-file checks outside the designated review roles
