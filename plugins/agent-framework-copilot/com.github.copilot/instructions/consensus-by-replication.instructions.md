# Consensus by Replication

**Enforcement:** self-report only

This rule is mandatory, not advisory, when the conditions below are met. It is the **convergence** fan-out shape; [`research-parallelism.instructions.md`](research-parallelism.instructions.md) is the complementary **divergence** shape. The two are distinct and composable — replication is not a substitute for the divergence minimum. See the Fan-Out Shapes and Aggregation Policy table in [orchestrator-protocol.instructions.md](orchestrator-protocol.instructions.md) for how this shape compares to divergence and multi-reviewer commands.

## When This Rule Applies

Use replication — not divergence — when BOTH hold:

1. The question has a single best answer (not a set of valid perspectives to synthesize).
2. The risk is that any single agent run could be a statistical outlier, so independent reasoning over identical inputs is what adds confidence.

**Decision test:** if you would phrase the agent prompts *differently* to get different angles, that is divergence — use `research-parallelism.instructions.md`. If you would phrase them *identically* and want independent reasoning to converge, that is replication — use this rule.

Typical triggers: validating a critical security/compliance judgement against a specific artifact; confirming a generated output satisfies a precise specification; adjudicating a contested factual claim in one narrow domain; producing a final binding recommendation downstream decisions depend on.

## When This Rule Does Not Apply

- Exploration, comparison, or trade-off analysis, or any task where different agents bring different domain knowledge — that is divergence (`research-parallelism.instructions.md`).
- Routine tasks where a single well-prompted agent pass suffices — replication's N× cost buys nothing there.
- Replication does not apply as a routine quality gate; it is a targeted confidence mechanism for high-stakes singular answers.

## Mechanism

Invoke the SAME agent with IDENTICAL prompts N times. Each invocation is independent — no invocation sees another's output before producing its own.

- **Copilot CLI** — N concurrent `task` invocations with the same `agent_type` and identical prompt bodies.

Minimum N is 3 (N=2 yields no majority and forces every split to escalate). Default N is 3; 5 is the practical ceiling unless the user explicitly requests more. State the chosen N and the reason in the task-classification announcement — replication multiplies token cost by N.

## Variance Guard

Replication only produces independent signal if the N responses actually vary. At low sampling variance the same agent can return near-identical answers, and **identical answers are not consensus** — they are a single sample repeated. Before applying the ladder, assess whether the responses are genuinely independent: if a majority of responses are substantially identical (e.g. they share long verbatim spans in the same position), treat the run as an **N=1 signal**, record the low variance, and do not report it as agreement. Escalate to the user rather than claim a false unanimous result.

**Objective test (no similarity tooling required):** two responses are "substantially identical" when BOTH hold:

1. Their verdict lines match exactly, AND
2. Neither response's executive summary names a fact, risk, or constraint the other's summary omits — i.e. you could swap one response's executive summary for the other's without a reader losing information.

Compare responses across the entire effective N. If any group of more than half of the retained responses meets both conditions for every pair within that group, treat the run as an **N=1 signal**. Response order does not affect the decision. For example, four equivalent responses out of five trigger the guard even when the first differs.

## Aggregation Ladder

First recognize invocation failures: crashes and timeouts are `BLOCKED`, regardless of partial text, per `research-parallelism.instructions.md`. Drop these and explicit `UNABLE_TO_REVIEW` responses from the denominator. For each remaining normally returned, readable review response missing its `**Verdict:**` line, normalize the verdict to `NEEDS_CHANGES`, fail-closed per `structured-review-format.instructions.md`, and keep it in the **effective N**. Explicit `BLOCKED` and `UNABLE_TO_REVIEW` states contribute no usable claim to the ladder; missing verdicts on returned review responses do.

Escalate to the user before laddering — do not apply any ladder branch below — when EITHER holds:

- **More than half of N** returned one of the dropped states, or
- **Effective N is below 3.** Minimum N for replication is 3 (`## Mechanism` above) precisely because N=2 yields no reliable majority (see the Anti-Patterns table). A drop that leaves fewer than 3 usable responses recreates that same insufficient sample size even though the run started at N≥3 — an "Unanimous" or "Majority" read on 2 surviving responses is not more trustworthy than starting the run at N=2. The ladder MUST NOT treat a sub-3 effective N as `Unanimous` or `Majority`. State the effective N and which responses were dropped when escalating.

Once effective N ≥ 3 and at most half of N were dropped, apply the Variance Guard to the retained responses, then apply the ladder in order.

### No strict majority — escalate to the user

If no conclusion has more than half of the retained responses (e.g. N=4 split 2/2, or a three-way split), surface every position and its rationale. The user decides. Re-running requires explicit user instruction.

### Material concerns — evaluate before adopting agreement

Once you have a conclusion with strict majority support, check all retained responses for concerns the proposed conclusion leaves unaddressed. A concern can come from one response or several. If incorporating it changes the recommended action or adds a necessary caveat or precondition, credit the responses and revise the recommendation before adopting it. This check also applies when every response endorses the same conclusion. Log concerns that leave the recommendation unchanged as dissent or context.

### Unanimous — adopt

All retained responses reach the same conclusion (and the Variance Guard passed). Adopt it. Record the unanimous outcome in the Agent Efficacy Report.

### Majority — adopt with documented dissent

A strict majority (more than half of the retained responses) agrees. Adopt the majority conclusion and document the minority position and the specific points of divergence. Record separately any material concerns already incorporated into the decision.

### Verdict interaction

A `PARTIAL` return counts but is provisional — the unresolved items it names become recorded gaps in the consensus. When the replicated agent is a review agent governed by `structured-review-format.instructions.md`, ladder on its `**Verdict:**` line (`PASS` = accept, `NEEDS_CHANGES` = reject, `PASS_WITH_WARNINGS` = provisional, `UNABLE_TO_REVIEW` = dropped from the denominator per the Aggregation Ladder above — aggregation-equivalent to `BLOCKED`) rather than on `AGENT-VERDICT`. The synthesizer emits one overall verdict for the replication run. If an incorporated concern requires a fix, emit `NEEDS_CHANGES` even when the majority voted `PASS`. If the recommendation can proceed and an incorporated concern warrants only a warning, emit `PASS_WITH_WARNINGS` unless the result already requires changes.

A missing review verdict is normalized to `NEEDS_CHANGES` before this ladder. For example, three independent `PASS` responses and one returned response without a verdict give effective N=4 and a 3–1 majority, subject to the existing variance/escalation checks. They are not unanimous. Two `PASS` responses plus one crashed or timed-out invocation instead leave effective N=2 and require escalation. This normalization adds no veto or new threshold; the separate multi-reviewer command retains its most-severe-wins policy.

## Anti-Patterns

| Anti-pattern | Why it fails |
|---|---|
| Replication on a divergence task | N identical agents produce N copies of one answer — no convergence signal, and it dodges the required divergence fan-out |
| N = 2 | Any disagreement forces escalation — there is no majority to adopt |
| Treating low-variance identical outputs as agreement | False consensus — see the Variance Guard |
| Letting invocations see each other's output before responding | Destroys independence; the first response anchors the rest |
| Picking the "best-sounding" response instead of applying the ladder | Reintroduces the subjective judgement replication was meant to remove |
| Adding replication runs to break a genuine even split | Evades the mandatory user escalation |
| Replicating when one authoritative pass suffices | Pays N× cost for no reliability gain |

## Token Cost

Replication multiplies token cost by N. Reserve it for tasks whose confidence requirement justifies the expense: confirm the "When This Rule Applies" criteria, pick the smallest N that yields a reliable majority (default 3), and prefer a single well-prompted pass when cost is constrained and the task is not on a security, compliance, or binding-decision path.

## Agent Efficacy Report Additions

Replication runs extend the standard Agent Efficacy Report (defined in `research-parallelism.instructions.md`) with a block, added after the agent's row in the agent table:

```text
### Replication Run

- Agent: <name>, N: <count>, Effective N: <count after dropping BLOCKED / UNABLE_TO_REVIEW; missing review verdicts count as NEEDS_CHANGES>
- Variance: <sufficient | low — treated as N=1> (observed agreement rate)
- Outcome: Unanimous | Majority (N-k dissenting) | No strict majority | Escalated — effective N < 3 | Escalated — majority dropped
- Dissent: <minority position, or "None">
- Material concerns: <the concerns and how they changed the recommendation, or "None">
- Decision: <what was adopted and why; for a split without a strict majority or an effective-N escalation, the verbatim user-escalation>
```

## Relationship to Research Parallelism

Divergence fans out to DIFFERENT agents for complementary perspectives; replication fans out to the SAME agent for a convergence signal. `research-parallelism.instructions.md`'s rule that "the same agent invoked twice does NOT count as two agents" governs the divergence minimum-of-three count only — it does not prohibit replication, which is this separate, deliberately-chosen shape with its own applicability test. The shapes compose: a divergence phase may identify the right agent for a critical judgement, then replication validates that agent's conclusion. When both run in one workflow, produce a separate Agent Efficacy Report block for each.
