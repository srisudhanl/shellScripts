#!/bin/bash

# Colors for nice output
RED='\033[31m'
GREEN='\033[32m'
YELLOW='\033[33m'
NC='\033[0m' # No Color

check_ag_installed() {
    command -v ag &> /dev/null
}

install_ag() {
    echo -e "${YELLOW} 'ag' (The Silver Searcher) is not installed.${NC}"
    echo "It's much faster than find+grep for code searching."
    echo
    read -p "Install 'ag' using Homebrew? (y/n): " -n 1 -r
    echo

    if [[ $REPLY =~ ^[Yy]$ ]]; then
        if ! command -v brew &> /dev/null; then
            echo -e "${RED}Homebrew not found. Install it first:${NC}"
            echo "   /bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
            return 1
        fi

        echo "Installing The Silver Searcher..."
        brew install the_silver_searcher

        if [ $? -eq 0 ]; then
            echo -e "${GREEN}'ag' installed successfully!${NC}"
            return 0
        else
            echo -e "${RED}Failed to install 'ag'${NC}"
            return 1
        fi
    else
        echo "Skipped 'ag' installation."
        return 1
    fi
}

# Search for the filename (case-insensitive) using ag if available
search_with_ag() {
    ag --hidden --ignore-case -g "onetimeServices\.ts$" --depth -1 .
}

# Fallback: use find (slower but always works)
search_with_fallback() {
    find . -type f \
        \( -iname "onetimeServices.ts" -o -iname "one_time_service.ts" \) \
        -not -path "*/node_modules/*" \
        -not -path "*/.git/*" \
        -not -path "*/build/*" \
        -not -path "*/dist/*" \
        -not -path "*/.dart_tool/*" \
        2>/dev/null
}

if ! check_ag_installed; then
    echo "'ag' not found, trying to install..."
    install_ag
fi

if check_ag_installed; then
    matching_files=$(search_with_ag)
else
    matching_files=$(search_with_fallback)
fi

if [ -n "$matching_files" ]; then
    echo "Found file(s) that look like onetimeServices.ts:"
    echo "$matching_files" | sed 's/^/   /'
    read -p "Did you commentted in onetimeServices.ts? (yes/no): " answer

    if [[ ! "$answer" =~ ^[Yy](es)?$ ]]; then
        echo "Aborted."
        exit 1
    fi
fi

# Final git operations
git add --all
git commit -m "$1"
git pull --rebase
git push
