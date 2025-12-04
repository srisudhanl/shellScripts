#!/bin/bash

set -e

echo "🚀 === Interactive SCP File Copy Tool ==="
echo

# Get user inputs
read -p "👤 Enter server username: " USERNAME
read -p "🌐 Enter server IP or URL: " SERVER_IP
read -p "📁 Enter source path on server: " SOURCE_PATH
read -p "💾 Enter destination path (local): " DEST_PATH

echo
echo "⚙️  === Configuration Summary ==="
echo "🔗 Server: $USERNAME@$SERVER_IP"
echo "📤 Source Path: $SOURCE_PATH"
echo "📥 Destination Path: $DEST_PATH"
echo "🛠️  Command: scp -r $USERNAME@$SERVER_IP:$SOURCE_PATH $DEST_PATH"
echo

# Ask for confirmation
read -p "❓ Do you want to proceed with the copy? (y/n): " CONFIRM

if [[ $CONFIRM =~ ^[Yy]$ ]]; then
    echo
    echo "🚚 Starting file copy..."
    
    if scp -r "$USERNAME@$SERVER_IP:$SOURCE_PATH" "$DEST_PATH"; then
        echo "✅ Files copied successfully! 🎉"
    else
        echo "❌ Error occurred during file copy."
        exit 1
    fi
else
    echo "🚫 Operation cancelled by user."
    echo "💀 FAILED: Copy operation was not executed."
    exit 1
fi