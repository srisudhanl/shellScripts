#!/bin/bash

# md2pdf.sh - Interactive Markdown to PDF Converter using Node.js
# Supports: macOS and Ubuntu/Debian

set -e

# Color codes for better UI
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Function to print colored messages
print_info() {
    echo -e "${BLUE}ℹ️  $1${NC}"
}

print_success() {
    echo -e "${GREEN}✅ $1${NC}"
}

print_warning() {
    echo -e "${YELLOW}⚠️  $1${NC}"
}

print_error() {
    echo -e "${RED}❌ $1${NC}"
}

# Function to detect OS
detect_os() {
    if [[ "$OSTYPE" == "darwin"* ]]; then
        OS="macos"
        print_info "Detected OS: macOS"
    elif [[ -f /etc/os-release ]]; then
        . /etc/os-release
        case "$ID" in
            ubuntu|debian)
                OS="debian"
                print_info "Detected OS: $PRETTY_NAME"
                ;;
            *)
                print_error "Unsupported OS: $PRETTY_NAME"
                print_info "This script only supports macOS and Ubuntu/Debian"
                exit 1
                ;;
        esac
    else
        print_error "Could not detect OS"
        exit 1
    fi
}

# Function to check if a command exists
command_exists() {
    command -v "$1" &> /dev/null
}

# Function to ask for user confirmation
ask_confirmation() {
    while true; do
        read -p "$(echo -e ${YELLOW}$1${NC}) [y/n]: " yn
        case $yn in
            [Yy]* ) return 0;;
            [Nn]* ) return 1;;
            * ) echo "Please answer yes (y) or no (n).";;
        esac
    done
}

# Function to verify Node.js installation
verify_nodejs() {
    if command_exists node && command_exists npm; then
        NODE_VERSION=$(node --version)
        NPM_VERSION=$(npm --version)
        print_success "Node.js is installed: $NODE_VERSION"
        print_success "npm is installed: $NPM_VERSION"
        return 0
    else
        return 1
    fi
}

# Function to install Node.js
install_nodejs() {
    print_info "Node.js is not installed on your system"

    case "$OS" in
        macos)
            if ! command_exists brew; then
                print_error "Homebrew is not installed"
                print_info "Homebrew is required to install Node.js on macOS"
                if ask_confirmation "Do you want to install Homebrew now?"; then
                    print_info "Installing Homebrew..."
                    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
                    print_success "Homebrew installed successfully"
                else
                    print_error "Installation cancelled"
                    exit 1
                fi
            fi

            if ask_confirmation "Install Node.js via Homebrew?"; then
                print_info "Installing Node.js..."
                brew install node
                print_success "Node.js installed successfully"
            else
                print_error "Installation cancelled"
                exit 1
            fi
            ;;

        debian)
            if ask_confirmation "Install Node.js via apt? (requires sudo)"; then
                print_info "Setting up NodeSource repository..."
                curl -fsSL https://deb.nodesource.com/setup_lts.x | sudo -E bash -

                print_info "Installing Node.js..."
                sudo apt-get install -y nodejs

                print_success "Node.js installed successfully"
            else
                print_error "Installation cancelled"
                exit 1
            fi
            ;;
    esac
}

# Function to check and install md-to-pdf globally
install_md_to_pdf() {
    print_info "Checking for md-to-pdf package..."

    if npm list -g md-to-pdf &> /dev/null; then
        print_success "md-to-pdf is already installed"
        return 0
    fi

    print_info "md-to-pdf is not installed globally"

    if ask_confirmation "Install md-to-pdf globally via npm?"; then
        print_info "Installing md-to-pdf..."
        npm install -g md-to-pdf
        print_success "md-to-pdf installed successfully"
    else
        print_error "Installation cancelled"
        print_info "md-to-pdf is required for PDF conversion"
        exit 1
    fi
}

# Function to convert MD to PDF
convert_md_to_pdf() {
    local input_file="$1"
    local output_file="$2"
    local default_output="${input_file%.md}.pdf"

    print_info "Converting: $input_file → $output_file"
    echo ""

    # Run md-to-pdf (it creates output.pdf by default)
    if md-to-pdf "$input_file"; then

        # If output filename is different from default, rename it
        if [ "$default_output" != "$output_file" ]; then
            mv "$default_output" "$output_file"
        fi

        echo ""
        print_success "PDF created successfully: $output_file"

        # Show file size
        if command_exists du; then
            FILE_SIZE=$(du -h "$output_file" | cut -f1)
            print_info "File size: $FILE_SIZE"
        fi

        return 0
    else
        echo ""
        print_error "Conversion failed"
        return 1
    fi
}

# Function to show usage
show_usage() {
    echo ""
    echo "Usage: $0 <input.md> [output.pdf]"
    echo ""
    echo "Options:"
    echo "  -h, --help     Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0 README.md"
    echo "  $0 document.md output.pdf"
    echo ""
}

# Main script starts here
main() {
    echo ""
    echo "================================================"
    echo "  📄 Markdown to PDF Converter (Node.js)"
    echo "================================================"
    echo ""

    # Check for help
    if [[ "$1" == "-h" ]] || [[ "$1" == "--help" ]]; then
        show_usage
        exit 0
    fi

    # Check if input file is provided
    if [ $# -eq 0 ]; then
        print_error "No input file specified"
        show_usage
        exit 1
    fi

    # Detect OS
    detect_os
    echo ""

    # Check if Node.js is installed
    if ! verify_nodejs; then
        echo ""
        install_nodejs
        echo ""

        # Verify installation was successful
        if ! verify_nodejs; then
            print_error "Node.js installation verification failed"
            exit 1
        fi
    fi

    echo ""

    # Check and install md-to-pdf
    install_md_to_pdf
    echo ""

    INPUT_FILE="$1"
    OUTPUT_FILE="${2:-${INPUT_FILE%.md}.pdf}"

    # Validate input file
    if [ ! -f "$INPUT_FILE" ]; then
        print_error "Input file not found: $INPUT_FILE"
        exit 1
    fi

    # Check if it's a markdown file
    if [[ ! "$INPUT_FILE" =~ \.md$ ]]; then
        print_warning "Input file doesn't have .md extension"
        if ! ask_confirmation "Continue anyway?"; then
            print_info "Operation cancelled"
            exit 0
        fi
        echo ""
    fi

    # Check if output file already exists
    if [ -f "$OUTPUT_FILE" ]; then
        print_warning "Output file already exists: $OUTPUT_FILE"
        if ! ask_confirmation "Overwrite?"; then
            print_info "Operation cancelled"
            exit 0
        fi
        echo ""
    fi

    # Perform conversion
    if convert_md_to_pdf "$INPUT_FILE" "$OUTPUT_FILE"; then
        echo ""
        print_success "All done! 🎉"

        # Offer to open the PDF (macOS only)
        if [[ "$OS" == "macos" ]]; then
            echo ""
            if ask_confirmation "Would you like to open the PDF?"; then
                open "$OUTPUT_FILE"
            fi
        fi
    else
        exit 1
    fi
}

# Run main function
main "$@"
