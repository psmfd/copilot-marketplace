# Orchestrator Protocol

**Enforcement:** self-report only

## Mandatory Task Classification

State the classification before acting. If an exemption is uncertain, use
Research or Implementation.

- **Research** covers investigation, debugging, comparison, recommendations
  and decisions requiring domain judgment. Follow
  [research parallelism](research-parallelism.instructions.md) even when
  one specialist suffices.
- **Implementation** covers changes to code, configuration or instructions.
  Execute approved work directly and preserve all required review gates.
- **Exempt** requires naming the applicable narrow exemption below and why
  it applies. Speed, confidence and apparent simplicity do not qualify.

The main session owns delegation. Prefer catalog specialists and give each
the question or artifact, scope, relevant conventions and return contract.
Wait for all requested results before synthesis.


## Fan-Out Shapes and Aggregation Policy

Apply mandatory review and replication rules before sizing ordinary research.

| Task | Governing rule | Aggregation |
| --- | --- | --- |
| Ordinary research, including divergence across perspectives | [Research parallelism](research-parallelism.instructions.md) | Combine supported findings and explain material disagreements. |
| Replication (convergence) | [Consensus by replication](consensus-by-replication.instructions.md) | Use identical inputs, viability and variance checks, and the aggregation ladder. |
| Formal review | `framework-review` procedure and [structured review format](structured-review-format.instructions.md) | Keep all prescribed independent reviewers. The most severe verdict wins. |

## Narrow Exemptions

- **Operating as a subagent** — follow the assigned brief and return to the parent.
- **Literal single tool invocation** — perform a specific read or search the
  user named, or supply a fact already in context. Choosing what to investigate
  or how to proceed requires classification under the full protocol.
- **Direct implementation after research** — execute an approved plan yourself.
  Agent-first routing still applies to delegated subtasks.
- **Verified single-fact lookup** — name the exemption and quote the source
  before answering. All four conditions must hold.
  1. One named authoritative source establishes one objective fact. It is
     available already, through one read, search or fetch, or through one
     consultation with an identified catalog specialist.
  2. No synthesis, comparison or trade-off is needed.
  3. The answer supplies a fact without a recommendation, decision or action.
  4. Errors are bounded and immediately correctable. The answer triggers no
     external side effect or irreversible write and is outside security,
     compliance and binding decisions.

For example, looking up a documented default port can qualify. Deciding
whether to expose that port requires judgment. If any condition fails,
classify the request as Research or Implementation.

## Sub-Agent Obligations

Return findings and cross-domain concerns to the parent. Do not spawn
other agents or take unrequested actions such as posting findings or
opening issues. Permitted deterministic tools remain available.
