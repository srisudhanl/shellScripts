#!/bin/bash
# Generate Conversation Summary Script
# Simple wrapper for prepare_summary_md.py
# 
# Usage: ./generate_summary.sh [folder_path]
# Output: conversation_summary.md in target folder
#
# If no folder_path provided, uses current directory

# Get the directory where this script is located
SCRIPT_DIR="$(dirname "$0")"

# Call the Python script with all arguments passed to this script
python3 "$SCRIPT_DIR/prepare_summary_md.py" "$@"