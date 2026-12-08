#!/usr/bin/env bash
#
# bash-destructive-guard.sh — Global PreToolUse hook
#
# Denies rm and mv commands targeting paths outside a configurable safe list.
# Fires on every Bash/execute tool call across all agents and sessions.
#
# Detection (per command segment — the command is split on &&, ||, |, ;, and
# newline so a destructive op cannot hide on a later line/segment):
#   - A "canonical verb" is resolved past leading wrapper commands
#     (env/sudo/xargs/time/nice/nohup/command/builtin) and their flags, so
#     `env rm ...` / `sudo rm ...` / `xargs rm` are caught. `git rm`,
#     `grep rm`, etc. are NOT flagged because the canonical verb is git/grep.
#     Resolution is depth-capped at 8 wrappers; a chain still unresolved at
#     the cap is denied outright (fail closed, #20).
#   - Shell-interpreter `-c` invocations (bash/sh/dash/zsh/ksh/busybox) are
#     denied.
#   - `find ... -delete` / `-exec rm` / `-execdir rm` are denied.
#   - For `rm`/`mv`: in a compound command any rm/mv segment is denied; a
#     single rm/mv is denied when a path is a safe root or outside the safe list.
#
# Known accepted gaps (defense-in-depth, not a sandbox): non-shell interpreter
#   payloads (`perl -e 'unlink'`, `python -c '...os.remove...'`), content
#   destructors that are not path-removal (`truncate`, `dd of=`, `>` redirect,
#   `shred`), `rsync --remove-source-files`, a wrapper flag that takes a value
#   before the verb (`sudo -u root rm`), and quoted separators/paths
#   (`read -ra` does not honor shell quoting). The pattern set is best-effort.
#
# Platforms: Claude Code (Bash tool), VS Code Copilot (execute tool),
#   Copilot CLI (execute tool — only deny is processed)
# Contract: empty stdout allows; JSON permissionDecision denies. The outer
# supervisor returns either decision with exit 0. See ADR-009.
#
# Safe paths: /tmp (built-in) + lines in the active Copilot home's bash-guard-safe-paths.conf
#
# Usage:
#   Exit codes:
#     0 — command allowed (not destructive, or targets safe paths)
#     0 with JSON — command denied (destructive command targeting unsafe path)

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

deny() {
  # Copilot preToolUse deny: emit JSON permissionDecision on stdout, exit 0.
  if command -v jq >/dev/null 2>&1; then
    jq -nc --arg r "bash-destructive-guard: denied — $1" \
      '{permissionDecision:"deny",permissionDecisionReason:$r}' || exit 1
  else
    printf '{"permissionDecision":"deny","permissionDecisionReason":"bash-destructive-guard: denied — %s"}\n' "$1"
  fi
  exit 0
}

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

WRAPPER_VERBS="env sudo nice nohup time command builtin xargs"
INTERPRETERS="bash sh dash zsh ksh busybox"

# --- Load safe-path list ---
SAFE_PATHS=("/tmp")
CONFIG="${COPILOT_HOME:-$HOME/.copilot}/bash-guard-safe-paths.conf"
if [[ -f "$CONFIG" ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    [[ -z "${line// }" ]] && continue
    line="${line#"${line%%[! ]*}"}"
    line="${line%"${line##*[! ]}"}"
    SAFE_PATHS+=("$line")
  done < "$CONFIG"
fi

# --- Path-safety check for a single rm/mv invocation ---
# Args: the canonical verb followed by its arguments. Denies via JSON if any
# path token is outside the safe list, contains shell metacharacters, or has a
# `..` traversal. Allows relative paths within the project.
check_path_safety() {
  local verb="$1"; shift
  local paths=() operands=() past_dashdash=0 tok
  for tok in "$@"; do
    if [[ "$tok" == "--" ]]; then
      past_dashdash=1
    elif (( past_dashdash )) || [[ "$tok" != -* ]]; then
      paths+=("$tok")
    fi
  done
  (( ${#paths[@]} == 0 )) && return 0
  local p shell_cwd problem
  shell_cwd="$(pretool_shell_cwd)" || deny "missing or invalid shell working directory"
  for p in "${paths[@]}"; do
    case "$p" in
      \~*) deny "'$verb' — use an explicit path instead of tilde expansion" ;;
    esac
    # The segment scanner handles simple outer quotes; ambiguous path tokens
    # must be rejected instead of being mistaken for permitted relative paths.
    case "$p" in
      \"*\") p="${p:1:${#p}-2}" ;;
      \'*\') p="${p:1:${#p}-2}" ;;
    esac
    case "$p" in
      *\'*|*\"*|*\\*|'') deny "'$verb' — cannot resolve a quoted or escaped path" ;;
    esac
    if [[ "$p" =~ [\$\`\|\;\&\(\)\{\}] ]]; then
      deny "'$verb' — path '$p' contains shell metacharacters"
    fi
    case "$p" in
      *\**|*\?*|*\[*) deny "'$verb' — path '$p' contains a glob pattern" ;;
    esac
    if [[ "$p" == *".."* ]]; then
      deny "'$verb' — path '$p' contains '..' traversal"
    fi
    operands+=("$p")
  done
  # Resolve both sides, including symlinks in parent paths and absent leaves.
  # Pass checked operands as data and use path components for the comparisons.
  problem="$(python3 -I -c '
from functools import lru_cache
from pathlib import Path
from sys import argv

@lru_cache(maxsize=None)
def identity(path):
    try:
        stat = path.stat()
    except (FileNotFoundError, NotADirectoryError):
        return None
    return stat.st_dev, stat.st_ino

def same_path(left, right):
    if left == right:
        return True
    left_identity = identity(left)
    return left_identity is not None and left_identity == identity(right)

def contains(parent, child):
    return any(same_path(parent, ancestor) for ancestor in child.parents)


cwd = Path(argv[1]).resolve()
root_end = 3 + int(argv[2])
roots = [(cwd / value).resolve() for value in argv[3:root_end]]
for value in argv[root_end:]:
    operand = Path(value)
    location = (cwd / operand).resolve()
    if any(same_path(location, root) or contains(location, root) for root in roots):
        print(f"path {value!r} matches or contains a protected safe root")
        break
    if any(contains(root, location) for root in roots):
        continue
    if not operand.is_absolute() and (same_path(location, cwd) or contains(cwd, location)):
        continue
    print(f"path {value!r} is outside the safe paths")
    break
' "$shell_cwd" "${#SAFE_PATHS[@]}" "${SAFE_PATHS[@]}" "${operands[@]}")" ||
    deny "'$verb' — could not resolve paths"
  [[ -z "$problem" ]] || deny "'$verb' — $problem"
}

# --- Split COMMAND into segments on && || | ; and newline ---
# Order matters: collapse two-char operators before the single pipe.
segs="$COMMAND"
segs="${segs//&&/$'\n'}"
segs="${segs//||/$'\n'}"
segs="${segs//|/$'\n'}"
segs="${segs//;/$'\n'}"

# Count non-blank segments (a compound command has more than one).
seg_count=0
while IFS= read -r seg; do
  [[ -z "${seg//[[:space:]]/}" ]] && continue
  seg_count=$((seg_count + 1))
done <<< "$segs"

# --- Evaluate each segment ---
while IFS= read -r seg; do
  [[ -z "${seg//[[:space:]]/}" ]] && continue
  read -ra toks <<< "$seg"
  (( ${#toks[@]} == 0 )) && continue

  # Resolve canonical verb: skip leading wrapper verbs and their flags /
  # (for env) VAR=val assignments. Depth-capped against adversarial stacking.
  idx=0; guard=0
  while (( guard < 8 )); do
    guard=$((guard + 1))
    cur="${toks[$idx]:-}"
    is_wrap=0
    for w in $WRAPPER_VERBS; do
      [[ "$cur" == "$w" ]] && { is_wrap=1; break; }
    done
    (( is_wrap == 0 )) && break
    idx=$((idx + 1))
    while [[ "${toks[$idx]:-}" == -* || "${toks[$idx]:-}" == *=* ]]; do
      idx=$((idx + 1))
    done
  done
  cverb="${toks[$idx]:-}"

  # Fail closed at the wrapper depth cap (#20): the loop's only exit path that
  # leaves cverb equal to a wrapper verb is exhausting all 8 iterations with
  # wrappers still unconsumed — a legitimate resolution always breaks on a
  # non-wrapper token. Deny rather than let the unresolved tail (e.g. 9
  # stacked `env`s before `rm`) pass unclassified; an adversarially stacked
  # command is exactly the case where the cap triggers.
  for w in $WRAPPER_VERBS; do
    if [[ "$cverb" == "$w" ]]; then
      deny "wrapper chain too deep — cannot resolve the canonical command past the depth cap"
    fi
  done

  # Shell interpreter with -c
  for it in $INTERPRETERS; do
    if [[ "$cverb" == "$it" ]]; then
      for ((j = idx + 1; j < ${#toks[@]}; j++)); do
        if [[ "${toks[$j]}" == "-c" || "${toks[$j]}" == -[^-]*c* ]]; then
          deny "shell interpreter with -c is not permitted"
        fi
      done
    fi
  done

  # find with a destructive action
  if [[ "$cverb" == "find" ]]; then
    fe=0
    for ((j = idx; j < ${#toks[@]}; j++)); do
      case "${toks[$j]}" in
        -delete) deny "find -delete is not permitted" ;;
        -exec|-execdir) fe=1 ;;
        rm|mv) (( fe )) && deny "find -exec ${toks[$j]} is not permitted" ;;
      esac
    done
  fi

  # rm / mv
  if [[ "$cverb" == "rm" || "$cverb" == "mv" ]]; then
    if (( seg_count > 1 )); then
      deny "compound command contains '$cverb'"
    else
      check_path_safety "${toks[@]:idx}"
    fi
  fi
done <<< "$segs"

exit 0
