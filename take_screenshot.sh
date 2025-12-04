#!/bin/bash
# Generic screenshot capture script for Android and iOS devices
# Works for all team members - auto-detects paths and devices

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Create screenshots directory if it doesn't exist
mkdir -p screenshots

# Detect ADB path
detect_adb() {
    if [ -n "$ANDROID_HOME" ] && [ -f "$ANDROID_HOME/platform-tools/adb" ]; then
        echo "$ANDROID_HOME/platform-tools/adb"
    elif command -v adb &> /dev/null; then
        echo "adb"
    else
        echo ""
    fi
}

# Get connected Android devices
get_android_devices() {
    local adb_path=$1
    $adb_path devices | grep -v "List of devices" | grep "device$" | awk '{print $1}'
}

# Get iOS simulators
get_ios_simulators() {
    if command -v xcrun &> /dev/null; then
        xcrun simctl list devices | grep "Booted" | sed 's/.*(\(.*\)) (Booted)/\1/'
    fi
}

# Get iOS real devices
get_ios_devices() {
    if command -v idevice_id &> /dev/null; then
        idevice_id -l
    fi
}

# Take Android screenshot
take_android_screenshot() {
    local adb_path=$1
    local device=$2
    local timestamp=$(date +%Y%m%d_%H%M%S)
    local filename="screenshots/screenshot_android_${timestamp}.png"

    echo -e "${YELLOW}Taking screenshot from Android device: $device${NC}"
    $adb_path -s $device exec-out screencap -p > "$filename"
    echo -e "${GREEN}✓ Screenshot saved: $filename${NC}"
}

# Take iOS screenshot
take_ios_screenshot() {
    local device=$1
    local timestamp=$(date +%Y%m%d_%H%M%S)
    local filename="screenshots/screenshot_ios_${timestamp}.png"

    echo -e "${YELLOW}Taking screenshot from iOS simulator: $device${NC}"
    xcrun simctl io $device screenshot "$filename"
    echo -e "${GREEN}✓ Screenshot saved: $filename${NC}"
}

# Take iOS real device screenshot
take_ios_device_screenshot() {
    local device=$1
    local timestamp=$(date +%Y%m%d_%H%M%S)
    local filename="screenshots/screenshot_ios_device_${timestamp}.png"

    echo -e "${YELLOW}Taking screenshot from iOS device: $device${NC}"
    idevicescreenshot -u $device "$filename"
    echo -e "${GREEN}✓ Screenshot saved: $filename${NC}"
}

# Main menu
main() {
    echo "=================================="
    echo "  Generic Screenshot Tool"
    echo "=================================="
    echo ""

    # Detect ADB
    ADB=$(detect_adb)

    # Collect available devices
    declare -a android_devices=()
    declare -a ios_simulators=()
    declare -a ios_devices=()

    if [ -n "$ADB" ]; then
        while IFS= read -r device; do
            [ -n "$device" ] && android_devices+=("$device")
        done < <(get_android_devices "$ADB")
    fi

    if command -v xcrun &> /dev/null; then
        while IFS= read -r sim; do
            [ -n "$sim" ] && ios_simulators+=("$sim")
        done < <(get_ios_simulators)
    fi

    if command -v idevice_id &> /dev/null; then
        while IFS= read -r device; do
            [ -n "$device" ] && ios_devices+=("$device")
        done < <(get_ios_devices)
    fi

    # Show available devices
    echo "Available Devices:"
    echo ""

    local counter=1
    declare -a all_devices=()
    declare -a all_types=()

    # List Android devices
    if [ ${#android_devices[@]} -gt 0 ]; then
        echo "Android Devices:"
        for device in "${android_devices[@]}"; do
            echo "  [$counter] $device"
            all_devices+=("$device")
            all_types+=("android")
            ((counter++))
        done
        echo ""
    fi

    # List iOS simulators
    if [ ${#ios_simulators[@]} -gt 0 ]; then
        echo "iOS Simulators:"
        for sim in "${ios_simulators[@]}"; do
            echo "  [$counter] $sim"
            all_devices+=("$sim")
            all_types+=("ios_sim")
            ((counter++))
        done
        echo ""
    fi

    # List iOS devices
    if [ ${#ios_devices[@]} -gt 0 ]; then
        echo "iOS Devices:"
        for device in "${ios_devices[@]}"; do
            echo "  [$counter] $device"
            all_devices+=("$device")
            all_types+=("ios_device")
            ((counter++))
        done
        echo ""
    fi

    # Check if any devices found
    if [ ${#all_devices[@]} -eq 0 ]; then
        echo -e "${RED}✗ No devices found!${NC}"
        echo ""
        echo "Troubleshooting:"
        [ -z "$ADB" ] && echo "  - Android: Install Android SDK or set ANDROID_HOME"
        [ ${#android_devices[@]} -eq 0 ] && [ -n "$ADB" ] && echo "  - Android: Connect device or start emulator"
        ! command -v xcrun &> /dev/null && echo "  - iOS: Install Xcode"
        [ ${#ios_simulators[@]} -eq 0 ] && command -v xcrun &> /dev/null && echo "  - iOS: Start iOS simulator"
        exit 1
    fi

    # Get user choice
    echo -n "Select device [1-$((counter-1))]: "
    read choice

    # Validate choice
    if ! [[ "$choice" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt ${#all_devices[@]} ]; then
        echo -e "${RED}✗ Invalid selection!${NC}"
        exit 1
    fi

    # Take screenshot
    local index=$((choice-1))
    local selected_device="${all_devices[$index]}"
    local device_type="${all_types[$index]}"

    echo ""

    case $device_type in
        android)
            take_android_screenshot "$ADB" "$selected_device"
            ;;
        ios_sim)
            take_ios_screenshot "$selected_device"
            ;;
        ios_device)
            take_ios_device_screenshot "$selected_device"
            ;;
    esac
}

# Run main
main
