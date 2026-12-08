#!/usr/bin/env bash
# Shared input handling for the three Bash preToolUse guards.
# The calling guard provides deny() and selects which tools it protects.
read_pretool_input() {
  INPUT="$(jq -cse '
    def name:
      if has("toolName") then .toolName else .tool_name end
      | if type == "string" and length > 0 and (explode | index(0) == null)
        then . else error("invalid tool name") end;
    if length != 1 or (.[0] | type != "object") then error("invalid envelope")
    else .[0] | {tool: name, payload: .} end
  ' 2>/dev/null)" || deny "invalid tool input envelope"
  # shellcheck disable=SC2034  # consumed by the calling guard
  TOOL_NAME="$(printf '%s' "$INPUT" | jq -er '.tool')" || deny "cannot read tool name"
}

read_pretool_args() {
  ARGS="$(printf '%s' "$INPUT" | jq -ce '
    .payload | if has("toolArgs") then
      .toolArgs | if type == "string" then fromjson else . end
    elif has("tool_input") then .tool_input
    else .toolInput end
    | if type == "object" then . else error("invalid arguments") end
  ' 2>/dev/null)" || deny "invalid arguments for protected tool"
}

# Require strings and reject NUL before Bash command substitution. Use code
# points since jq 1.6's string contains() treats NUL as a terminator.
pretool_string() {
  printf '%s' "$ARGS" | jq -er "($1) | select(type == \"string\" and (explode | index(0) == null))" 2>/dev/null
}

# The payload records the session working directory. Legacy callers may omit it.
pretool_shell_cwd() {
  printf '%s' "$INPUT" | jq -er --arg fallback "$PWD" '
    .payload | if has("cwd") then .cwd else $fallback end
    | select(type == "string" and startswith("/") and (explode | index(0) == null))
    | . + "/."
  ' 2>/dev/null
}
