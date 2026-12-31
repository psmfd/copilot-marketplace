# Research Parallelism

**Enforcement:** SubagentStop hook (verdict guard) can request one correction.
The parent enforces aggregation and reports coverage gaps. Selection and
concurrency are self-reported.

## Requirements

Follow the [orchestrator protocol](orchestrator-protocol.instructions.md)
for classification and exemptions. Check mandatory review and
[replication](consensus-by-replication.instructions.md) requirements first.

1. Identify the evidence needed to answer the question. For ordinary
   research, use one specialist if that specialist covers it. Add another
   only for a distinct need, such as a second domain, an unresolved
   disagreement or independent verification. Use a general-purpose agent
   for uncovered expertise. Never add agents just to reach a count.
2. Send independent questions as concurrent `task` calls in one turn.
   When a question depends on earlier results, wait for those results.
   Reassess if they expose a gap. Repeating a prompt does not add a
   distinct perspective.
3. For changes to behavioral constraints in an agent or rule, always include
   `code-review-expert` to check requirement fidelity, including conflicting
   examples and templates. Include the subject specialist and structural
   review where applicable. Ordinary research never replaces required reviews.

For example, one shell specialist can diagnose a quoting bug. If diagnosis
also requires determining which container build arguments reach the script,
ask the Docker specialist about that separate question in parallel.

## Return Contract

Request a 2–5 sentence summary of the finding, evidence and any blockers,
followed by a single terminal verdict. This applies even to one agent.

**Verdict line** — non-review agents end with the terminal line `AGENT-VERDICT: <value>`:

- `COMPLETE` — the delegated question is answered; findings are ready to synthesize.
- `PARTIAL` — part of the question is answered; the unresolved items are named in the summary.
- `BLOCKED` — the agent could not proceed (missing context, conflicting requirement, or a question outside its domain); the reason is named in the summary.

Review agents governed by `structured-review-format.instructions.md` (`code-review-expert`, `security-review-expert`, `linter`) use that rule's `**Verdict:** PASS | PASS_WITH_WARNINGS | NEEDS_CHANGES | UNABLE_TO_REVIEW` line as their verdict and do NOT emit a second `AGENT-VERDICT:` line — except when a review agent is answering a research question rather than reviewing an artifact (e.g. `security-review-expert`'s documented advisory mode): that output is a research response and ends with the non-review `AGENT-VERDICT:` terminal line above instead. The distinction is what the response is: reviewing a supplied artifact (even a draft or design) takes the review verdict; a pure advisory/research answer takes the research contract. For `UNABLE_TO_REVIEW`, put the one-line reason immediately below the review verdict, as required by the review profiles. That rule also defines a fail-closed default when the verdict line is missing entirely — see `structured-review-format.instructions.md`.

### Synthesis Procedure

Wait for every requested result. Apply these defaults even when hooks run.

- Treat a crash, timeout or empty or unparseable result as `BLOCKED`,
  regardless of partial text. Use observed invocation status. Retry a failed invocation
  automatically at most once and disclose failures before synthesis.
- A readable research or advisory response missing its verdict is `PARTIAL`.
  A readable artifact review missing its verdict is `NEEDS_CHANGES`.
- Surface `BLOCKED` and `UNABLE_TO_REVIEW` with their reasons before synthesis.
  Exclude unsupported claims. Name any missing evidence and leave conclusions
  that depend on it open. Apply the governing escalation rules for replication
  and formal review.

For one specialist, report the supported finding, basis and limitations.
For multiple specialists, combine supported findings, explain material
disagreements and say which evidence resolves them or what remains uncertain.
Routine research needs no claims table or separate Agent Efficacy Report.

## Dependency Liveliness Evaluation

When research agents evaluate and recommend external libraries, tools, or utilities, they must assess whether the project is actively maintained. Recommending an abandoned or stagnating project risks unpatched security vulnerabilities, degrading platform compatibility, and no path forward for bug fixes.

### When This Applies

- Recommending an external library, CLI tool, or utility for adoption
- Comparing alternatives where project health is a differentiator
- Answering questions about whether a specific tool is suitable for production use

This does not apply to: standard library features, language builtins, well-known stable projects with obvious activity (e.g., Linux kernel, systemd, PostgreSQL), or internal/first-party code.

### Signals to Assess

| Signal | What to check |
|---|---|
| Last release date | Most recent tagged release or published package version |
| Commit recency | Commits in the last 6 months on the default branch |
| Issue/PR activity | Triaging, review, and merge activity — not just issue count |
| Contributor count | Bus-factor risk — single-maintainer projects are higher risk |
| Open issue age | Unresponded issues piling up without triage |
| CI/CD health | Automated checks running and passing on recent commits |

Not all signals carry equal weight. A project with infrequent releases but active issue triage may be in maintenance mode (healthy). A project with recent commits but hundreds of unresponded issues may be overwhelmed (unhealthy).

### Output Format

When recommending an external dependency, include a liveliness assessment:

```text
**Liveliness:** Active | Maintenance-only | Stale | Abandoned
**Last release:** <date or "none">
**Commit activity:** <description of recent activity>
**Risk level:** Low | Medium | High
```

- **Active** — regular releases, responsive issue triage, multiple contributors
- **Maintenance-only** — infrequent releases, security patches only, limited new features. Acceptable for stable, mature tools.
- **Stale** — no releases or commits in 12+ months, unresponsive maintainers. Flag the risk.
- **Abandoned** — archived repo, explicit abandonment notice, or no activity in 24+ months. Do not recommend without a strong justification and a mitigation plan.

### Risk Escalation

- **Low** — Active or Maintenance-only with multiple contributors. No action required.
- **Medium** — Maintenance-only with a single maintainer, or Stale with a viable fork. Note the risk in the recommendation.
- **High** — Stale or Abandoned with no viable fork. Recommend alternatives or flag that the user is accepting maintenance risk.

## Agent Efficacy Reporting

Keep the full report for formal review and replication. Include each
participant, even when an invocation fails. Record the failure in place of
the contribution and include the replication block when applicable.

Each report must include:

1. **Agent table** — for each agent invoked: name, type (custom skill / general-purpose), duration, key contributions, and value rating (High / Medium / Low).
2. **Disagreements** — where agents disagreed and which perspective was chosen and why. State "None" explicitly if agents agreed.
3. **Synergies** — how agent outputs combined or complemented each other.
4. **Custom agent feedback** — specific improvement opportunities for custom agents (content gaps, behavioral issues, performance concerns). This feeds directly into backlog issues for agent improvement.
