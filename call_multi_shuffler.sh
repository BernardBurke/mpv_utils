#!/usr/bin/env bash
# Interactively select .edl files in the current directory and pass them to multi_shuffler.sh.
# Usage:
#   call_multi_shuffler.sh           # List newest to oldest
#   call_multi_shuffler.sh -r        # List in random order (also accepts --random)

RANDOM_MODE=0
case "${1:-}" in
    -r|--random)
        RANDOM_MODE=1
        ;;
    -h|--help)
        echo "Usage: $(basename "$0") [-r|--random]"
        exit 0
        ;;
    "")
        ;;
    *)
        echo "Unknown option: $1"
        echo "Usage: $(basename "$0") [-r|--random]"
        exit 1
        ;;
esac

# Build the ordered list of .edl files in the current directory (null-delimited for safety)
FILES=()
if (( RANDOM_MODE )); then
    mapfile -d '' -t FILES < <(find . -maxdepth 1 -type f -name '*.edl' -printf '%f\0' | shuf -z)
    echo "Listing .edl files in RANDOM order."
else
    # %T@ gives modification time as epoch float; sort newest first
    mapfile -d '' -t FILES < <(find . -maxdepth 1 -type f -name '*.edl' -printf '%T@ %f\0' | sort -z -rn | cut -z -d' ' -f2-)
    echo "Listing .edl files from NEWEST to OLDEST."
fi

if (( ${#FILES[@]} == 0 )); then
    echo "No .edl files found in $(pwd)."
    exit 1
fi

echo "Enter: [y/Y] include | [d/D] done | [Enter/anything else] skip"
echo

SELECTED=()
for file in "${FILES[@]}"; do
    read -r -p "Include '$file'? (y/d/Enter): " choice
    case "$choice" in
        y|Y)
            SELECTED+=("$file")
            echo "  -> Added ($(( ${#SELECTED[@]} )) selected)"
            ;;
        d|D)
            echo "  -> Done selecting."
            break
            ;;
        *)
            ;;
    esac
done

echo
if (( ${#SELECTED[@]} < 2 )); then
    echo "Need at least 2 files to run multi_shuffler.sh (selected ${#SELECTED[@]}). Exiting."
    exit 1
fi

echo "Calling multi_shuffler.sh with ${#SELECTED[@]} file(s):"
printf '  - %s\n' "${SELECTED[@]}"
echo

# Locate multi_shuffler.sh (same directory as this script, or in PATH)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -x "${SCRIPT_DIR}/multi_shuffler.sh" ]]; then
    "${SCRIPT_DIR}/multi_shuffler.sh" "${SELECTED[@]}"
else
    multi_shuffler.sh "${SELECTED[@]}"
fi