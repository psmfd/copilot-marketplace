#!/usr/bin/env bash
#
# subagent-verdict-guard.sh — Copilot CLI subagentStop hook
#
# Blocks a framework custom agent from returning without its machine-parseable
# verdict line, delivering the block reason as the subagent's next instruction
# so it can correct the response once. The parent validates the final review
# evidence against the dispatch and captured inputs.
#
# The stop payload carries the final response for this invocation. The CLI's
# stop_hook_active flag bounds correction to one retry. See docs/copilot-contracts.md.
# Only configured framework agents are in scope. The generated plugin invokes
# this script with --plugin to distinguish its agents from same-name local
# profiles. Missing evidence leaves the parent responsible for the verdict.

# Override: SKIP_SUBAGENT_VERDICT_GUARD=1 (env) — announced, never silent.
# Targets bash 3.2+.

set -uo pipefail

allow() { exit 0; }

block() {
  # Copilot subagentStop block-and-retry: JSON decision on stdout, exit 0.
  if command -v jq >/dev/null 2>&1; then
    jq -nc --arg r "$1" '{decision:"block",reason:$r}'
  else
    printf '{"decision":"block","reason":"%s"}\n' "$1"
  fi
  exit 0
}

# --- Session bypass (announced — never silent) -------------------------------
if [ "${SKIP_SUBAGENT_VERDICT_GUARD:-}" = "1" ]; then
  printf 'WARN  [skip] SKIP_SUBAGENT_VERDICT_GUARD=1 set — subagent verdict guard bypassed\n' >&2
  allow
fi

skip_evidence() {
  printf 'WARN  [verdict] %s; parent must apply missing-verdict policy\n' "$1" >&2
  allow
}

command -v jq >/dev/null 2>&1 || skip_evidence "jq unavailable"
INPUT="$(jq -cse '
  if length == 1 and (.[0] | type == "object") then .[0]
  else error("invalid stop payload") end
' 2>/dev/null)" || skip_evidence "invalid stop payload"

if [ "$#" -eq 1 ] && [ "$1" = "--plugin" ]; then
  agent_name="$(printf '%s' "$INPUT" | jq -er '
    [.agentName, .agent_name, .agentType, .agent_type]
    | map(select(. != null)) | unique | select(length == 1) | .[0]
    | select(type == "string" and test("\\Aagent-framework-copilot:[a-z0-9-]+\\z"))')" || allow
  agents_dir="$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")/../com.github.copilot/agents" && pwd -P)" ||
    skip_evidence "packaged agent catalog unavailable"
  profile="$agents_dir/${agent_name#*:}.agent.md"
  if [ ! -f "$profile" ] || [ -L "$profile" ]; then
    allow
  fi
elif [ "$#" -eq 0 ]; then
  agent_name="$(printf '%s' "$INPUT" | jq -er '
    (.agentName // .agent_name // .agentType // .agent_type)
    | select(type == "string" and test("^[A-Za-z0-9_-][A-Za-z0-9_.-]*$"))')" ||
      skip_evidence "agent name unavailable"
  AGENTS_DIR="${COPILOT_HOME:-$HOME/.copilot}/agents"
  [ -f "$AGENTS_DIR/$agent_name.agent.md" ] || allow
else
  skip_evidence "unrecognized guard invocation"
fi

msg="$(printf '%s' "$INPUT" | jq -er '
  (if has("response") then .response else .last_assistant_message end)
  | select(type == "string" and (explode | index(0) == null))')" ||
  skip_evidence "final response unavailable"

retry="$(printf '%s' "$INPUT" | jq -r '
  if ((.agentId // .agent_id) | type == "string" and length > 0)
     and (.stop_hook_active | type == "boolean")
  then .stop_hook_active else "unknown" end')" || skip_evidence "cannot read retry state"
[ "$retry" != unknown ] || skip_evidence "invocation or retry evidence unavailable"
[ "$retry" != true ] || allow

helper_dir="$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)" ||
  skip_evidence "verdict checker directory unavailable"
command -v python3 >/dev/null 2>&1 || skip_evidence "python3 unavailable"
[ -r "$helper_dir/review-verdict.py" ] || skip_evidence "verdict checker unavailable"
printf '%s\n' "$msg" | python3 -I "$helper_dir/review-verdict.py" check
case $? in
  0) allow ;;
  1) ;;
  *) skip_evidence "verdict checker failed" ;;
esac

# --- Block: deliver the fix as the subagent's next instruction ---------------
block "subagent-verdict-guard: correct the missing or malformed verdict (agent: $agent_name). Use exactly one verdict that matches your findings. End a research response with 'AGENT-VERDICT: COMPLETE' (or PARTIAL or BLOCKED). End an artifact review with '**Verdict:** PASS' (or PASS_WITH_WARNINGS, NEEDS_CHANGES, UNABLE_TO_REVIEW). For UNABLE_TO_REVIEW, put the one-line reason immediately after the verdict. Then stop."
