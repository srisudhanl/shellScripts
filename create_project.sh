#!/bin/zsh

# Usage: ./create_project.sh <folder-name>
# Creates folder and copies CLAUDE.md from parent directory
# Intended for use in:
#   /Users/srisudhan/workspace/claude/flutter
#   /Users/srisudhan/workspace/claude/node
#   /Users/srisudhan/workspace/claude/misc

FOLDER_NAME="$1"

if [ -z "$FOLDER_NAME" ]; then
  echo "Usage: $0 <folder-name>"
  exit 1
fi

# Resolve absolute path of new folder (relative to cwd)
TARGET_DIR="$(pwd)/$FOLDER_NAME"
PARENT_DIR="$(pwd)"
CLAUDE_SRC="$PARENT_DIR/CLAUDE.md"

mkdir -p "$TARGET_DIR"

if [ -f "$CLAUDE_SRC" ]; then
  cp "$CLAUDE_SRC" "$TARGET_DIR/CLAUDE.md"
  echo "✓ Created '$TARGET_DIR'"
  echo "✓ Copied CLAUDE.md from '$PARENT_DIR'"
else
  echo "✓ Created '$TARGET_DIR'"
  echo "⚠ No CLAUDE.md found in '$PARENT_DIR' — skipped copy"
fi

cd "$TARGET_DIR" && exec claude
