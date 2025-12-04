#!/bin/bash
echo "🛠️ Initializing Git..."

git init
git add .
read -p "💬 Initial commit message: " MSG
git commit -m "$MSG"

read -p "🌐 Remote repo URL: " REMOTE
git remote add origin $REMOTE
git branch -M main
git push -u origin main

echo "✅ Project pushed to $REMOTE"
