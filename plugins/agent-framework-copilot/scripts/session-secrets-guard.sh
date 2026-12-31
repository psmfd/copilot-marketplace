#!/usr/bin/env bash
#
# session-secrets-guard.sh — Global PreToolUse hook
#
# In-session interception layer (layer 2) for secrets. Denies tool calls that
# would SURFACE a secret in-session — before it is ever written to disk or
# echoed to a command — complementing the git pre-commit hook of the same name
# (hooks/secrets-guard.sh, layer 1), which only fires at commit time.
#
# Fires on every Bash/Write/Edit/MultiEdit/NotebookEdit tool call across all
# agents and sessions. See ADR-053.
#
# Platforms: Claude Code (Bash/Write/Edit/MultiEdit/NotebookEdit + tool_input),
#   VS Code Copilot + Copilot CLI (execute/create_file/replace_string_in_file +
#   toolInput). VS Code ignores matchers, so the self-filter below is the gate.
# Contract: empty stdout allows; JSON permissionDecision denies. The outer
# supervisor returns either decision with exit 0. See ADR-009.
#
# What it blocks:
#   - Bash:        inline secret literals (PEM/AWS/GitHub-PAT) in the command,
#                  and reads of sensitive credential files (~/.aws/credentials,
#                  ~/.ssh/id_*, ~/.kube/config, ~/.netrc, ~/.pgpass, ...).
#   - Write:       writes to a sensitive path (id_rsa, *.pem, *.key), vault-named
#                  files without the $ANSIBLE_VAULT header, or content matching
#                  a secret pattern.
#   - Edit/MultiEdit/NotebookEdit: NEW content (new_string / new_source) matching
#                  a secret pattern. Old/replaced text is NOT scanned, so edits
#                  that REMOVE a secret are never blocked.
#
# Fail posture: write-capable tools fail CLOSED — if tool_input is parseable as a
#   known write tool but the target path cannot be extracted, the call is denied
#   as a precaution (a secrets guard must not be defeatable by a malformed
#   payload). Bash with an empty command and unrecognized tools fail OPEN (no-op).
#
# Override mechanisms (lowest blast radius first):
#   - SKIP_SECRETS_GUARD=1                  one-shot env-var bypass (announced)
#   - .secrets-guard-allowlist (repo root)  per-path glob allowlist (Write/Edit)
#
# Known gaps (documented, accepted): base64-encoded secrets; secrets injected at
#   runtime via shell variable expansion (e.g. `export T=$X; curl -H "$T"`) where
#   the literal is not in the command string; NUL bytes truncate the scanned
#   sample. The content scan is capped at 512 KB, matching the git hook.
#
# Exit codes:
#   0 — allowed (not a secret-surfacing action, or skipped/allowlisted)
#   0 with JSON — denied (secret literal, sensitive path, or invalid tool input)
#
# Targets: bash 3.2+ (no declare -A, no ${var,,}, no BASH_REMATCH sub-captures).

set -uo pipefail

GUARD_SCRIPT="${BASH_SOURCE[0]}"
[[ "$GUARD_SCRIPT" == */* ]] || GUARD_SCRIPT="./$GUARD_SCRIPT"
GUARD_DIR="${GUARD_SCRIPT%/*}"
if [[ "${1:-}" != "--inspect" ]]; then
  # A missing supervisor must produce a denial before reading hook input.
  if command -v python3 >/dev/null 2>&1 && [[ -r "$GUARD_DIR/pretool-deadline.py" ]]; then
    python3 -I "$GUARD_DIR/pretool-deadline.py" "$GUARD_SCRIPT" "$BASH" && exit 0
  fi
  printf '%s\n' '{"permissionDecision":"deny","permissionDecisionReason":"Framework guard deadline supervisor unavailable."}'
  exit 0
fi

# --- One-shot env-var bypass (announced — never silent, per ADR-053 / ADR-0022 §Q5) ---
if [[ "${SKIP_SECRETS_GUARD:-}" == "1" ]]; then
  echo "WARN  [skip] SKIP_SECRETS_GUARD=1 set — in-session secrets guard bypassed" >&2
  exit 0
fi

deny() {
  # Emit the framework JSON denial with exit 0.
  local reason="session-secrets-guard: denied — $1. Remediation: regenerate the content without the secret literal (use a placeholder or an env-var reference), or for a genuine false positive add the path to .secrets-guard-allowlist. Do not retry a sensitive-path read with a different verb — this rule is path-based."
  if command -v jq >/dev/null 2>&1; then
    jq -nc --arg r "$reason" '{permissionDecision:"deny",permissionDecisionReason:$r}' || exit 1
  else
    printf '%s\n' '{"permissionDecision":"deny","permissionDecisionReason":"session-secrets-guard: jq unavailable; cannot inspect tool input."}'
  fi
  exit 0
}

command -v jq >/dev/null 2>&1 || deny "jq unavailable; cannot inspect tool input"
# shellcheck source=hooks/pretool-input.bash
. "$GUARD_DIR/pretool-input.bash" || deny "tool input helper unavailable"
read_pretool_input
case "$TOOL_NAME" in
  bash|Bash|execute)                             BRANCH="bash" ;;
  create|Write|create_file)                      BRANCH="write" ;;
  edit|str_replace|Edit|replace_string_in_file)  BRANCH="edit" ;;
  MultiEdit)                                     BRANCH="multiedit" ;;
  NotebookEdit)                                  BRANCH="notebook" ;;
  *)                                             exit 0 ;;
esac

# --- Shared pattern set ---
# Keep in lockstep with hooks/secrets-guard.sh SECRET_PATTERNS and the pi
# secrets-guard extension. A change here MUST be mirrored there (no shared
# source by design — see ADR-053 and shell-expert review of #183).
# NOTE: the PEM alternative uses an OPTIONAL group `(...)?` rather than an empty
# alternation `(RSA |...|)`. They are semantically identical, but BSD grep
# (macOS) rejects an empty sub-expression with "empty (sub)expression", which
# would make the content scan silently fail-open. Both bash hooks use this
# portable form (hooks/secrets-guard.sh was aligned in #201).
# GitHub tokens: gh[oprsu]_ covers all five documented prefixes — ghp_ (classic
# PAT), gho_ (OAuth), ghu_ (user-to-server), ghs_ (server-to-server / Actions
# GITHUB_TOKEN), ghr_ (refresh). The body bound is OPEN ({36,}, {82,}) because
# GitHub treats tokens as opaque and is rolling out a longer ghs_ format
# (~520 chars) — a fixed length would silently miss new tokens (#211, ADR-057).
# JWT: signed tokens only (header.payload.signature, both segments base64url
# starting eyJ = '{"'); unsigned/alg:none tokens are out of scope (#64,
# ADR-095). Bearer: a high-entropy literal after "Authorization: Bearer " —
# placeholders (%s, <key>, $VAR) don't match the 20+ token-char requirement.
# shellcheck disable=SC2016  # single quotes intentional — regex literal, not expansion
SECRET_PATTERNS='-----BEGIN (RSA |EC |OPENSSH |DSA |PGP |ENCRYPTED )?PRIVATE KEY|(^|[^A-Z0-9])(AKIA|ASIA|ABIA|ACCA)[A-Z0-9]{16}([^A-Z0-9]|$)|gh[oprsu]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{82,}|eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}|[Aa]uthorization: [Bb]earer [A-Za-z0-9._~+/=-]{20,}'

# Sensitive credential-file reads in bash commands. POSIX ERE (grep -E): \s ->
# [[:space:]]; forward slashes are not special; $ and { are literal here.
# shellcheck disable=SC2016
BASH_SENSITIVE_PATH_RE='(^|[^a-zA-Z0-9_/])(\$HOME|~|\$\{HOME\})?/?(\.?)(aws/credentials|aws/config|ssh/id_(rsa|dsa|ecdsa|ed25519|ecdsa_sk|ed25519_sk)(\.pub)?|kube/config|netrc|pgpass|docker/config\.json|config/expertise-search/config)([[:space:]]|$|;|\||&)'

# shellcheck disable=SC2016
VAULT_HEADER_RE='^\$ANSIBLE_VAULT;[0-9]+\.[0-9]+;[A-Z0-9]+'

# --- Helpers ---

scan_pattern() {
  local -a status
  # Let grep consume the whole input so a match cannot interrupt the producer.
  printf '%s' "$1" | grep -E -- "$2" >/dev/null
  status=("${PIPESTATUS[@]}")
  if (( status[0] != 0 || status[1] > 1 )); then
    deny "could not complete secrets scan"
  fi
  return "${status[1]}"
}

# Apply the 512 KiB cap in bytes, including in a multibyte locale.
contains_secret() {
  local LC_ALL=C
  scan_pattern "${1:0:524288}" "$SECRET_PATTERNS"
}

is_skip_pattern() {
  case "$1" in
    *.example|*.sample|*.template|*.j2) return 0 ;;
    molecule/*|*/molecule/*) return 0 ;;
  esac
  return 1
}

is_sensitive_path() {
  local base="${1##*/}"
  case "$base" in
    id_rsa|id_dsa|id_ecdsa|id_ed25519) return 0 ;;
    id_ecdsa_sk|id_ed25519_sk) return 0 ;;
    id_rsa.pem|id_dsa.pem|id_ecdsa.pem|id_ed25519.pem) return 0 ;;
  esac
  case "$1" in
    *.[pP][eE][mM]|*.[kK][eE][yY]) return 0 ;;
  esac
  return 1
}

is_vault_named() {
  case "$1" in
    *vault.yml|*vault.yaml|*vault*.yml|*vault*.yaml) return 0 ;;
    */host_vars/*/vault*|*/group_vars/*/vault*) return 0 ;;
    host_vars/*/vault*|group_vars/*/vault*) return 0 ;;
  esac
  return 1
}

ALLOWLIST_PATTERNS=()
load_allowlist() {
  local root
  root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
  [[ -z "$root" || ! -f "$root/.secrets-guard-allowlist" ]] && return 0
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" ]] && continue
    case "$line" in \#*|[[:space:]]\#*) continue ;; esac
    ALLOWLIST_PATTERNS+=("$line")
  done < "$root/.secrets-guard-allowlist"
}

is_allowlisted() {
  local pat
  for pat in ${ALLOWLIST_PATTERNS[@]+"${ALLOWLIST_PATTERNS[@]}"}; do
    # shellcheck disable=SC2254  # glob match against user-supplied allowlist is intentional
    case "$1" in $pat) return 0 ;; esac
  done
  return 1
}


read_pretool_args

if [[ "$BRANCH" == "bash" ]]; then
  COMMAND="$(pretool_string '.command | select(test("[^[:space:]]"))')" || deny "missing or invalid shell command"
  if contains_secret "$COMMAND"; then
    deny "bash command contains an inline secret literal"
  fi
  if scan_pattern "$COMMAND" "$BASH_SENSITIVE_PATH_RE"; then
    deny "bash command references a sensitive credential file path"
  fi
  exit 0
fi

FILE_PATH="$(pretool_string '(.path // .file_path // .notebook_path) | select(length > 0)')" ||
  deny "missing or invalid target path"
[[ -n "$FILE_PATH" ]] || deny "missing or invalid target path"

# Validate what we inspect before applying local exceptions.
case "$BRANCH" in
  write) CONTENT="$(pretool_string '.file_text // .content')" || deny "missing or invalid write content" ;;
  edit) CONTENT="$(pretool_string '.new_str // .new_string // .newString')" || deny "missing or invalid edit content" ;;
  multiedit)
    CONTENT="$(pretool_string '
      .edits | if type == "array" and length > 0 then
        map((.new_str // .new_string // .newString) | if type == "string" then . else error("invalid edit") end)
        | join("\n")
      else error("invalid edits") end
    ')" || deny "missing or invalid batch edits"
    ;;
  notebook)
    EDIT_MODE="$(pretool_string '.edit_mode // .editMode // ""')" || deny "invalid notebook edit mode"
    [[ "$EDIT_MODE" == "delete" ]] && exit 0
    CONTENT="$(pretool_string '.new_source // .source // .newSource')" || deny "missing or invalid notebook content"
    ;;
esac

load_allowlist
is_allowlisted "$FILE_PATH" && exit 0
is_skip_pattern "$FILE_PATH" && exit 0

if [[ "$BRANCH" == "write" ]]; then
  if is_sensitive_path "$FILE_PATH"; then
    deny "writing to a sensitive file path: $FILE_PATH"
  fi
  if is_vault_named "$FILE_PATH"; then
    first_line="${CONTENT%%$'\n'*}"
    if [[ ! "$first_line" =~ $VAULT_HEADER_RE ]]; then
      deny "vault-named file written without an Ansible Vault encryption header: $FILE_PATH"
    fi
  fi
fi

if contains_secret "${CONTENT:-}"; then
  deny "${TOOL_NAME} content contains a secret pattern: $FILE_PATH"
fi

exit 0
