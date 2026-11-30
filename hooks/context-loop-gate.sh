#!/bin/bash
# context-loop Stop hook gate.
# Reads transcript_path from stdin, hands off to bun worker which decides
# whether to inject an additionalContext payload nudging the agent to
# checkpoint+compact.

set -euo pipefail

INPUT=$(cat)

JQ="${JQ_PATH:-$(command -v jq 2>/dev/null || echo /usr/bin/jq)}"
JSONL_FILE=$(echo "$INPUT" | "$JQ" -r '.transcript_path // empty' 2>/dev/null)
SESSION_ID=$(echo "$INPUT" | "$JQ" -r '.session_id // empty' 2>/dev/null)
CWD=$(echo "$INPUT" | "$JQ" -r '.cwd // empty' 2>/dev/null)
STOP_HOOK_ACTIVE=$(echo "$INPUT" | "$JQ" -r '.stop_hook_active // false' 2>/dev/null)
if [ "$STOP_HOOK_ACTIVE" = "true" ]; then
  export CONTEXT_LOOP_STOP_HOOK_ACTIVE=1
fi

if [ -z "$JSONL_FILE" ] || [ ! -f "$JSONL_FILE" ]; then
  if [ -n "$SESSION_ID" ]; then
    for dir in "$HOME/.claude/projects"/*/; do
      candidate="${dir}${SESSION_ID}.jsonl"
      if [ -f "$candidate" ]; then
        JSONL_FILE="$candidate"
        break
      fi
    done
  fi
fi

if [ -z "$JSONL_FILE" ] || [ ! -f "$JSONL_FILE" ]; then
  echo '{}'
  exit 0
fi

BUN="${BUN_PATH:-$(command -v bun 2>/dev/null || echo "$HOME/.bun/bin/bun")}"
if [ ! -x "$BUN" ]; then
  echo '{}'
  exit 0
fi

HOOK_DIR="$(cd "$(dirname "$0")" && pwd)"
STATE_DIR="${CONTEXT_LOOP_STATE_DIR:-$HOME/.claude/state/context-loop}"
# Threshold and cooldown defaults live in context-loop-window.ts
# (DEFAULT_ADVISORY_AT etc.); empty args here let the worker resolve them,
# so there is a single source that can't drift from the parse fallbacks.
ADVISORY_AT="${CONTEXT_LOOP_ADVISORY_AT:-}"
ESCALATED_AT="${CONTEXT_LOOP_ESCALATED_AT:-${CONTEXT_LOOP_BLOCK_AT:-}}"
COOLDOWN_TURNS="${CONTEXT_LOOP_COOLDOWN_TURNS:-}"
export CONTEXT_LOOP_ESCALATED_SRC="CONTEXT_LOOP_ESCALATED_AT"
if [ -z "${CONTEXT_LOOP_ESCALATED_AT:-}" ] && [ -n "${CONTEXT_LOOP_BLOCK_AT:-}" ]; then
  CONTEXT_LOOP_ESCALATED_SRC="CONTEXT_LOOP_BLOCK_AT"
fi
export CONTEXT_LOOP_WINDOW="${CONTEXT_LOOP_WINDOW:-}"

mkdir -p "$STATE_DIR" 2>/dev/null || true

DB_PATH="${CONTEXT_LOOP_DB_PATH:-$HOME/.claude/context-loop.db}"
ERROR_LOG="${CONTEXT_LOOP_ERROR_LOG:-$HOME/.claude/context-loop-errors.log}"
mkdir -p "$(dirname "$ERROR_LOG")" 2>/dev/null || true

"$BUN" "$HOOK_DIR/context-loop-worker.ts" \
  "$JSONL_FILE" "$STATE_DIR" "$SESSION_ID" \
  "$ADVISORY_AT" "$ESCALATED_AT" "$COOLDOWN_TURNS" \
  "$CWD" "$DB_PATH" 2>>"$ERROR_LOG" || echo '{}'
