#!/usr/bin/env bash
#
# session-gh-identity-guard.sh — Global PreToolUse hook (layer 1 of the
# gh-identity guard)
#
# Denies Bash/execute tool calls that perform a MUTATING gh/git operation
# (gh <noun> <verb>, gh api with a mutating method, git push) while the active
# gh identity is wrong for the target github.com repo. Closes the in-session
# (agent Bash) vector; the companion git pre-push hook (gh-identity-guard.sh)
# closes the raw-shell vector. See ADR-054.
#
# Platforms: Claude Code (Bash + tool_input), Copilot (execute + toolInput).
#   VS Code ignores matchers, so the self-filter below is the gate.
# Contract: empty stdout allows; JSON permissionDecision denies. The outer
# supervisor returns either decision with exit 0. See ADR-009.
#
# Classify literal commands before probing the network. Read-only git and gh
# commands pass through without an identity lookup.
#
# Signal model (hybrid — ADR-054): if <repo>/.gh-expected-identity exists, the
# active login must be one of its entries; otherwise fall back to accessibility
# of `origin`. Fail CLOSED on indeterminate identity (only affects the detected
# mutating op). Overrides: SKIP_GH_IDENTITY_GUARD=1 (env), .gh-identity-allowlist
# (command-substring allow), GH_IDENTITY_OVERRIDE=<login> (env only — the
# command-string prefix form is deliberately not honored; ADR-070).
#
# In-session scope note: checks against `origin`, and only when `origin` is a
# github.com remote (exact host match via extract_host, in lockstep with the
# pre-push hook — #17); GitLab / Azure DevOps / self-hosted origins pass
# through silently. The pre-push hook checks the actual push remote.
# Documented gaps (accepted): shell aliases, env-var-
# constructed commands, `curl` with a `gh auth token`, and an agent with
# Write/Edit tool access pre-writing a .gh-identity-allowlist entry (the write
# is visible in the activity stream; this guard gates Bash/execute only).
# Targets Bash 3.2+.
#
# NOTE: identity helpers are duplicated from hooks/gh-identity-guard.sh by
# design (no shared sourced lib) — keep the two in lockstep. See ADR-054.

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

sanitize() { printf '%s' "$1" | tr -d '\000-\037\177'; }

# Extract the host from a remote URL and lowercase it. Splits host from path
# before handling userinfo so an '@' in the path or a double-'@' in userinfo
# cannot misdirect the split; strips a trailing dot (absolute-DNS form).
extract_host() {
  local url="$1" host host_part
  case "$url" in *://*) url="${url#*://}" ;; esac
  host_part="${url%%/*}"
  case "$host_part" in *@*) host_part="${host_part##*@}" ;; esac
  host="${host_part%%[:]*}"
  host="${host%.}"
  printf '%s' "$host" | tr '[:upper:]' '[:lower:]'
}

deny() {
  # Emit the framework JSON denial with exit 0.
  local reason="session-gh-identity-guard: denied — $1. ${2:-Remediation: run 'gh auth switch' to the correct account, then retry. For a deliberate override, ask the user to add the command to .gh-identity-allowlist or to launch with GH_IDENTITY_OVERRIDE=<login> or SKIP_GH_IDENTITY_GUARD=1 — user decisions; do not set them yourself.}"
  if command -v jq >/dev/null 2>&1; then
    jq -nc --arg r "$reason" '{permissionDecision:"deny",permissionDecisionReason:$r}' || exit 1
  else
    printf '{"permissionDecision":"deny","permissionDecisionReason":"session-gh-identity-guard: denied (jq unavailable)"}\n'
  fi
  exit 0
}

# --- Session bypass (announced — never silent) -------------------------------
if [ "${SKIP_GH_IDENTITY_GUARD:-}" = "1" ]; then
  printf 'WARN  [skip] SKIP_GH_IDENTITY_GUARD=1 set — in-session gh-identity guard bypassed\n' >&2
  exit 0
fi

command -v jq >/dev/null 2>&1 || deny "jq unavailable; cannot inspect tool input"
# shellcheck source=hooks/pretool-input.bash
. "$GUARD_DIR/pretool-input.bash" || deny "tool input helper unavailable"
read_pretool_input
case "$TOOL_NAME" in
  bash|Bash|execute) ;;
  *) exit 0 ;;
esac
read_pretool_args
COMMAND="$(pretool_string '.command | select(test("[^[:space:]]"))')" || deny "missing or invalid shell command"

# Run the classifier inside the supervised inspection and pass input as data.
[[ -r "$GUARD_DIR/gh-command-classifier.py" ]] || deny "command classifier unavailable"
shell_cwd="$(pretool_shell_cwd)" || deny "missing or invalid shell working directory"
classification=0
target="$(printf '%s' "$COMMAND" |
  python3 -I "$GUARD_DIR/gh-command-classifier.py" "$shell_cwd")" || classification=$?
case "$classification" in
  0) ;;
  10) exit 0 ;;
  3)
    deny "session environment redirects repository resolution ($target)" \
      "Clear the named variable before starting Copilot CLI, then retry from the target repository."
    ;;
  *)
    deny "could not classify shell command or resolve a single working directory" \
      "Retry with a literal command from its target repository. Only the user-controlled session skip can bypass this inspection."
    ;;
esac
target_kind="${target%%$'\n'*}"
target="${target#*$'\n'}"
target_repo="${target%%$'\n'*}"
target="${target#*$'\n'}"
needs_default="${target%%$'\n'*}"
target_dir="${target#*$'\n'}"

parse_owner_repo() {
  local url="$1" path
  case "$url" in
    *://*) path="${url#*://}"; path="${path#*/}" ;;   # strip scheme + host[:port]/
    *:*)   path="${url#*:}" ;;                          # scp-style host:owner/repo
    *)     return 1 ;;
  esac
  path="${path%/}"; path="${path%.git}"
  case "$path" in */*) printf '%s' "$path" ;; *) return 1 ;; esac
}

# --- Scope: github.com origins only (#17) -------------------------------------
# Git pushes to known non-GitHub origins pass through. The git-native
# pre-push guard independently checks the actual push remote.
repo_root="$(git -C "$target_dir" rev-parse --show-toplevel 2>/dev/null && printf '.')" || repo_root=""
repo_root="${repo_root%$'\n.'}"
origin_url="$(git -C "$target_dir" remote get-url origin 2>/dev/null || true)"
case "$(extract_host "$origin_url")" in
  github.com)
    if [[ -z "$repo_root" ]] || ! owner_repo="$(parse_owner_repo "$origin_url")"; then
      deny "could not resolve a GitHub repository" "Retry from a checkout with a github.com origin."
    fi
    ;;
  "")
    deny "could not resolve an origin repository" "Retry from a checkout with a configured origin."
    ;;
  *)
    [[ "$target_kind" == git ]] && exit 0
    deny "could not resolve a GitHub repository" "Retry from a checkout with a github.com origin."
    ;;
esac

origin_repo="$(printf '%s' "$owner_repo" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
if [[ -n "$target_repo" && "$target_repo" != "$origin_repo" ]]; then
  deny "explicit GitHub repository does not match the checkout origin" \
    "Run the write from a checkout of the selected repository."
fi
if [[ "$needs_default" == 1 ]]; then
  # Resolve the repository through gh's own selection logic, from the
  # command's directory, with prompts disabled.
  if ! default_url="$(cd "$target_dir" &&
    GH_PROMPT_DISABLED=1 gh repo view --json url --jq .url 2>/dev/null)" ||
    [[ "$default_url" != https://github.com/* ]]; then
    deny "could not resolve the GitHub CLI default repository" \
      "Select the checkout origin with --repo and retry."
  fi
  default_repo="$(printf '%s' "${default_url#https://github.com/}" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
  if [[ "$default_repo" != "$origin_repo" ]]; then
    deny "GitHub CLI default repository does not match the checkout origin" \
      "Select the checkout origin with --repo or run the write from the selected checkout."
  fi
fi

# --- .gh-identity-allowlist (command-substring allow) ------------------------
if [ -n "$repo_root" ] && [ -f "$repo_root/.gh-identity-allowlist" ]; then
  while IFS= read -r pat || [ -n "$pat" ]; do
    [ -z "$pat" ] && continue
    case "$pat" in \#*) continue ;; esac
    case "$COMMAND" in *"$pat"*) exit 0 ;; esac
  done < "$repo_root/.gh-identity-allowlist"
fi

# --- gh availability (fail closed for the mutating op) -----------------------
command -v gh >/dev/null 2>&1 || deny "gh not on PATH — cannot verify identity for a mutating gh/git operation"

GH_LOGIN_RE='^[a-zA-Z0-9]([a-zA-Z0-9]|-[a-zA-Z0-9]){0,38}(_[a-zA-Z0-9]{3,8})?$'
is_valid_login() { [ "${#1}" -le 39 ] && [[ "$1" =~ $GH_LOGIN_RE ]]; }



# --- Per-invocation override: GH_IDENTITY_OVERRIDE env var ONLY --------------
# The command-string prefix form (`GH_IDENTITY_OVERRIDE=x gh ...`) is
# deliberately NOT parsed: the command string is agent-controlled, so honoring
# it would let an injected command self-certify the active login and defeat
# the .gh-expected-identity pin (ADR-070). The env var is read from the hook
# process environment, which only the user (at session launch) controls.
override="${GH_IDENTITY_OVERRIDE:-}"
# INVARIANT: every code path that expands ALLOWED_LOGINS later must first
# guarantee it is non-empty — bash 3.2 + set -u aborts on expanding an empty
# array. Today the pin-file/override/fallback resolution below ensures this.
ALLOWED_LOGINS=()
if [ -n "$override" ]; then
  case "$override" in \"*\") override="${override#\"}"; override="${override%\"}" ;; \'*\') override="${override#\'}"; override="${override%\'}" ;; esac
  is_valid_login "$override" || deny "GH_IDENTITY_OVERRIDE='$(sanitize "$override")' is not a valid GitHub username"
  ALLOWED_LOGINS=("$override")
fi

# --- Probe active login (authoritative) --------------------------------------
active_login="$(gh api user --hostname github.com --jq .login 2>/dev/null || true)"
[ -z "$active_login" ] && deny "could not determine active gh identity (unauthenticated, network, or API error)"

# --- GH_TOKEN/GITHUB_TOKEN (CI/bot): accessibility under the token -----------
# An explicit GH_IDENTITY_OVERRIDE is deliberate intent and wins over the token
# carve-out, so this only runs when no override populated ALLOWED_LOGINS.
if [ "${#ALLOWED_LOGINS[@]}" -eq 0 ] && [ -n "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]; then
  gh api "repos/${owner_repo}" --hostname github.com --silent >/dev/null 2>&1 && exit 0
  deny "token identity cannot access ${owner_repo}"
fi

# --- Resolve expected identity: pin file, else accessibility -----------------
if [ "${#ALLOWED_LOGINS[@]}" -eq 0 ]; then
  if [ -n "$repo_root" ] && [ -f "$repo_root/.gh-expected-identity" ]; then
    # Pin file present → strict login compare. Fail CLOSED if it yields no
    # valid login (matches the pre-push hook; a corrupt/empty pin must not
    # silently downgrade to the weaker accessibility signal).
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"; line="${line%%#*}"
      line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
      [ -z "$line" ] && continue
      is_valid_login "$line" && ALLOWED_LOGINS+=("$line")
    done < "$repo_root/.gh-expected-identity"
    if [ "${#ALLOWED_LOGINS[@]}" -eq 0 ]; then
      deny ".gh-expected-identity exists but contains no valid GitHub login"
    fi
  else
    # No pin file → hybrid accessibility fallback against origin.
    gh api "repos/${owner_repo}" --hostname github.com --silent >/dev/null 2>&1 && exit 0
    deny "active gh user '$(sanitize "$active_login")' cannot access ${owner_repo}"
  fi
fi

# --- Strict compare ----------------------------------------------------------
for candidate in "${ALLOWED_LOGINS[@]}"; do
  [ "$active_login" = "$candidate" ] && exit 0
done
deny "identity drift: active gh user is '$(sanitize "$active_login")', expected one of: ${ALLOWED_LOGINS[*]}"
