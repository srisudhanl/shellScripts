#!/bin/bash

hosts=$(grep -i "^Host " ~/.ssh/config | grep -v "*" | awk '{print $2}')

if [ -z "$hosts" ]; then
  echo "😕 No hosts found in ~/.ssh/config"
  exit 1
fi

echo "📡 Available SSH Hosts:"
select host in $hosts; do
  if [ -n "$host" ]; then
    echo "🚀 Connecting to $host..."
    ssh "$host"
    break
  else
    echo "❌ Invalid selection. Try again!"
  fi
done
