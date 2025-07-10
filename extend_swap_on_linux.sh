#!/bin/bash

# Check if script is run as root
if [ "$EUID" -ne 0 ]; then
  echo "This script must be run as root. Use sudo."
  exit 1
fi

# Prompt for swap size
echo "Enter the desired swap size (e.g., 4G for 4GB, 8G for 8GB):"
read swap_size

# Validate input (basic check for format like 4G, 8G, etc.)
if ! [[ $swap_size =~ ^[0-9]+[GM]$ ]]; then
  echo "Invalid size format. Please use a number followed by G (e.g., 4G) or M (e.g., 4096M)."
  exit 1
fi

# Check if fallocate is available
if ! command -v fallocate &> /dev/null; then
  echo "fallocate command not found."
  read -p "Would you like to install the util-linux package to get fallocate? (y/n): " install_choice
  if [[ "$install_choice" =~ ^[Yy]$ ]]; then
    echo "Installing util-linux..."
    apt-get update && apt-get install -y util-linux
    if ! command -v fallocate &> /dev/null; then
      echo "Failed to install fallocate. Please install util-linux manually and try again."
      exit 1
    fi
  else
    echo "fallocate is required to proceed. Exiting."
    exit 1
  fi
fi

# Disable existing swap
echo "Disabling current swap..."
swapoff -a

# Remove existing swap file if it exists
if [ -f /swapfile ]; then
  echo "Removing existing swap file..."
  rm /swapfile
fi

# Create new swap file
echo "Creating new swap file with size $swap_size..."
fallocate -l "$swap_size" /swapfile

# Set permissions
echo "Setting permissions for swap file..."
chmod 600 /swapfile

# Format swap file
echo "Formatting swap file..."
mkswap /swapfile

# Enable swap file
echo "Enabling new swap file..."
swapon /swapfile

# Update /etc/fstab
echo "Updating /etc/fstab..."
# Backup fstab
cp /etc/fstab /etc/fstab.bak
# Remove existing swap entry if present
grep -v '/swapfile' /etc/fstab > /tmp/fstab.new
# Add new swap entry
echo "/swapfile none swap sw 0 0" >> /tmp/fstab.new
mv /tmp/fstab.new /etc/fstab

# Verify swap
echo "Verifying new swap configuration..."
swapon --show
free -h

echo "Swap file created and enabled successfully!"