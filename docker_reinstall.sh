#!/bin/bash

# This script safely uninstalls and then installs Docker on an Ubuntu server.

# Stop all running Docker containers
sudo docker stop $(sudo docker ps -aq)

# Check if any containers are still running
if [ $(sudo docker ps -q | wc -l) -gt 0 ]; then
    echo "Error: Some containers are still running."
    exit 1
fi

# Remove Docker packages
sudo apt-get purge -y docker-ce docker-ce-cli containerd.io

# Check if Docker packages are still installed
if dpkg -l | grep -q docker; then
    echo "Error: Docker packages are still installed."
    exit 1
fi

# Remove Docker files and directories
sudo rm -rf /var/lib/docker
sudo rm -rf /var/lib/containerd

# Check if Docker directories still exist
if [ -d /var/lib/docker ] || [ -d /var/lib/containerd ]; then
    echo "Error: Docker directories still exist."
    exit 1
fi

# Update package index
sudo apt-get update

# Install dependencies
sudo apt-get install -y apt-transport-https ca-certificates curl gnupg lsb-release

# Add Docker's official GPG key
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor -o /usr/share/keyrings/docker-archive-keyring.gpg

# Add Docker repository
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/docker-archive-keyring.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

# Install Docker engine
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io

# Start Docker service
sudo systemctl start docker

# Check if Docker is running
if ! sudo systemctl is-active --quiet docker; then
    echo "Error: Docker service is not running."
    exit 1
fi

echo "Docker has been successfully uninstalled and reinstalled."