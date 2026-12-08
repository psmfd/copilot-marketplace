# Artifact Handoff

**Enforcement:** repository-defined artifact checks, where configured

Use this convention in projects that explicitly use `.review/` for hand-off.
Follow the current project’s integration branch and CI policy.

When an agent or the orchestrator produces a large artifact that needs
line-anchored human review — an ADR draft, a synthesized multi-reviewer report,
an evidence payload — write it to the tracked `.review/` directory rather than
dumping it inline in the conversation or to an arbitrary path.

Copilot uses `write` or `edit` for this local filesystem operation.

## Contract

- Write artifacts to `.review/<descriptive-name>` (e.g. `.review/adr-draft.md`).
- Artifacts are **tracked** — they appear in the pull-request diff so reviewers
  can comment line-by-line. Do **not** add a `.gitignore` rule for `.review/`.
- Artifacts are **ephemeral**: they live on the feature branch during review and
  must be deleted before the PR merges. Only `.gitkeep` and `README.md` persist.
- The `.review/` content must **never reach the integration branch**. A squash
  merge preserves the branch tree at merge time.


## When this rule does not apply

- Outside a local repository checkout. In a headless or sandboxed session without a repo checkout
  there is no working tree and no `.review/` directory, so this convention is
  inapplicable; return artifacts inline instead.
- Small results that belong in the conversation or in a normal source path (a
  code change, a one-paragraph finding). Reserve `.review/` for large artifacts
  staged specifically for human review before merge.
