#!/usr/bin/env bash
# Interleave any number of mpv EDL files, limited by the file with the fewest records.

if (( $# < 2 )); then
    echo "Usage: $(basename "$0") <file1.edl> <file2.edl> [file3.edl ...]"
    exit 1
fi

INPUT_FILES=()
TMP_FILES=()

# Automatically clean up all temporary files when the script exits
cleanup() {
    if (( ${#TMP_FILES[@]} > 0 )); then
        rm -f "${TMP_FILES[@]}"
    fi
}
trap cleanup EXIT

MIN_LEN=""
MIN_FILE=""
NAME_PARTS=()

# 1. Validate inputs, strip headers/comments, and find the shortest file
for file in "$@"; do
    if [[ ! -f "$file" ]]; then
        echo "Error: file not found: $file"
        exit 1
    fi

    tmp=$(mktemp)
    # Strip mpv EDL header/comment lines (#) and empty lines before counting
    grep -vE '^(#|$)' "$file" > "$tmp"

    count=$(wc -l < "$tmp")

    INPUT_FILES+=("$file")
    TMP_FILES+=("$tmp")
    NAME_PARTS+=("$(basename "$file" .edl)")

    if [[ -z "$MIN_LEN" ]] || (( count < MIN_LEN )); then
        MIN_LEN="$count"
        MIN_FILE="$file"
    fi
done

if (( MIN_LEN == 0 )); then
    echo "Error: '$MIN_FILE' has 0 valid records. Nothing to output."
    exit 1
fi

# 2. Truncate all cleaned temp files to the minimum record count
TRIMMED_FILES=()
for tmp in "${TMP_FILES[@]}"; do
    trimmed=$(mktemp)
    head -n "$MIN_LEN" "$tmp" > "$trimmed"
    TRIMMED_FILES+=("$trimmed")
    TMP_FILES+=("$trimmed") # Register for cleanup
done

# 3. Build a readable output filename safely capped under MAX_TOTAL characters
OUTPUT_DIR="${HI:-.}"
PREFIX="shuffled_"
SUFFIX="_$$.edl"

MAX_TOTAL=80
NUM_FILES=${#NAME_PARTS[@]}
SEPARATORS=$(( NUM_FILES - 1 ))
BUDGET=$(( MAX_TOTAL - ${#PREFIX} - ${#SUFFIX} - SEPARATORS ))

# Characters allowed per input filename (minimum of 3 chars so it stays recognizable)
PER_NAME=$(( BUDGET / NUM_FILES ))
if (( PER_NAME < 3 )); then
    PER_NAME=3
fi

SHORT_PARTS=()
for name in "${NAME_PARTS[@]}"; do
    SHORT_PARTS+=("${name:0:$PER_NAME}")
done

JOINED_NAMES=$(IFS=_; echo "${SHORT_PARTS[*]}")

# Final safety net in case of many files pushing the total over MAX_TOTAL
MAX_JOINED=$(( MAX_TOTAL - ${#PREFIX} - ${#SUFFIX} ))
if (( ${#JOINED_NAMES} > MAX_JOINED )); then
    JOINED_NAMES="${JOINED_NAMES:0:$MAX_JOINED}"
fi

SHUFFLED_OUTPUT="${OUTPUT_DIR}/${PREFIX}${JOINED_NAMES}${SUFFIX}"

# 4. Write mpv header + full input list as comments, then interleave records
{
    echo "# mpv EDL v0"
    echo "# multi_shuffler inputs (${#INPUT_FILES[@]} files, $MIN_LEN records each):"
    for f in "${INPUT_FILES[@]}"; do
        echo "#   - $f"
    done
    paste -d '\n' "${TRIMMED_FILES[@]}"
} > "$SHUFFLED_OUTPUT"

# 5. Summary output
TOTAL_RECORDS=$(( MIN_LEN * ${#INPUT_FILES[@]} ))
echo "Limiting file: $MIN_FILE ($MIN_LEN records)"
echo "Output file:   $SHUFFLED_OUTPUT"
echo "Total records: $TOTAL_RECORDS"