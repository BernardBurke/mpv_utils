#!/usr/bin/env bash
# general purpose functions 
logmessage() {
    LOG_FILE="/tmp/mpv_utlities.log"
    echo "$1" >> "$LOG_FILE"
}

message() {
    SCRIPT_NAME="$(basename "$0" .sh)";
    MESSAGE_TEXT="$SCRIPT_NAME "$1" "$2" "$3" "$4" "$5" "$6""
    echo "$MESSAGE_TEXT"
    logmessage "$MESSAGE_TEXT"
}

# function to take an edl file and a total length in seconds.
# It will produce an edl output file with random entries from the edl file
# that add up to the total length (or slightly more) of the total length
# The output file will be in /tmp
# The output file will be named the same as the input file with a random number appended
# The output file will be in the same format as the input file


shuffle_edl() {

    # Skip shuffling entirely if NO_SHUF is set to a non-empty value
    if [[ -n "$NO_SHUF" ]]; then
        echo "NO_SHUF is set, skipping shuffle_edl"
        sed -i "1i# mpv EDL v0" "$1"
        echo "Added header to $1"
        cp -v "$1" "$TMPFILE1"
        return 0
    fi

    if [[ $2 = "" ]]; then
        SHUFN=100
    else
        SHUFN="$2"
    fi
    echo "shuffle_edl called with $1 and $SHUFN"
    if [[ ! -f $1 ]]; then
        echo "$1 does not exist"
        exit 1
    fi

    #message "preshuffle edl file contents are:"
    #cat "$1"

    echo "# mpv EDL v0" > $TMPFILE1
    if [[ -f $1 ]]; then
        cat "$1" | grep -v "^#" | shuf -n $SHUFN >> $TMPFILE1
    else
        return 1
    fi 
    message "shuffle_edl wrote $TMPFILE1 - and SHUFFLE_RESTORE is $SHUFFLE_RESTORE"
    message "Temp file contents are:"
    cat $TMPFILE1

    if [[ $SHUFFLE_RESTORE == "Y" ]]; then
        cp -v $TMPFILE1 "$1"
    fi
}

get__subtitle_related_media() {
    if [[ ! -f "$1" ]]; then
        exit 1
    fi 
    MEDIA_ARRAY=".m4a .mp3 .webm .mpv .mkv .avi .wmv"
    for mtype in $MEDIA_ARRAY
    do
            DIRECTORY_NAME="$(dirname "$1")"
            FNAME="$(basename "$1" .srt)" # ToDo - what about vtt files?
            FNAME="${FNAME}$mtype"
            STUBBY="$DIRECTORY_NAME/$FNAME"
            if [[ -f "$STUBBY" ]]; then
                echo "$STUBBY"
                exit 0
            fi 
    done

    exit 1 # if we got here there's no media file


}

get_random_subtitles() {
    echo "$(find $AUDEY/ \( -iname '*.srt' -o -iname '*.vtt' \) -exec grep -il "$1" {} \; | shuf -n 1)"
}

get_random_edl_content() {
   echo "$(find $EDLROOT  -iname '*.edl' -exec grep -il "$1" "{}" \; | grep -iv windows | shuf -n 1)"
}

get_random_edl_file() {
   RESALT="$(find $EDLROOT  -iname "*$1*.edl"  | grep -iv windows | shuf -n 1)"
   if [[ "$RESALT" == "" ]]; then
        #echo  "file not found in get_random_edl_file"
        exit 1
    fi 
    echo "$RESALT"
}

get_random_video() {
    echo "$(find $GRLSRC -iname '*.mp4' -o -iname '*.avi' -o -iname '*.mkv' -o -iname '*.webm' -o -iname '*.wmv' |   shuf -n 1)"
}


get_length(){
    if [[ ! -f "$1" ]]; then
        echo "0"
        exit 1
    fi
    LNGTH=$(ffprobe -v quiet  -of csv=p=0 -show_entries format=duration "$1")
    LNGTH=${LNGTH%.*}
    echo "$LNGTH"
}

function minimum_length (){
    if [[ "$2" == "" ]]; then
        MINI=300
    else
        MINI=$2
    fi

    LENGTH="$(get_length "$1")"
    if (( LENGTH < MINI)) ; then
            return 1
        else
            return 0
    fi 
}


validate_edl() {
    local EDL_FILE="$1"
    local ANY_PROBLEMS=false
    local EDL_FILE_ONLY
    EDL_FILE_ONLY="$(basename "$EDL_FILE")"
    local TMP_EDL_DIR="/tmp"
    local TMP_EDL_FILE="$TMP_EDL_DIR/$EDL_FILE_ONLY"
    local EDL_DIR
    EDL_DIR="$(cd "$(dirname "$EDL_FILE")" && pwd)"

    _edl_msg() {
        if declare -F message >/dev/null 2>&1; then
            message "$1"
        else
            echo "$1"
        fi
    }

    # Accurate UTF-8 byte counter (LC_ALL=C evaluated inside subshell before ${#1})
    _utf8_byte_len() {
        LC_ALL=C bash -c 'printf "%s" "${#1}"' _ "$1"
    }

    if [[ ! -f "$EDL_FILE" ]]; then
        echo "${EDL_FILE} does not exist"
        return 1
    fi

    _edl_msg "$TMP_EDL_DIR is the correction directory"
    echo "# mpv EDL v0" > "$TMP_EDL_FILE"

    local line_num=0
    local raw_line line filepath start end rest byte_len check_path

    while IFS= read -r raw_line || [[ -n "$raw_line" ]]; do
        ((line_num++))
        line="$raw_line"

        # 1. Strip Windows CRLF (\r)
        if [[ "$line" == *$'\r' ]]; then
            line="${line%$'\r'}"
            ANY_PROBLEMS=true
            _edl_msg "Line $line_num: Stripped trailing CR (\\r)"
        fi

        # 2. Skip existing header or blank/whitespace-only lines
        if [[ "$line" =~ ^#[[:space:]]*mpv[[:space:]]+EDL[[:space:]]+v0[[:space:]]*$ ]]; then
            continue
        fi
        if [[ -z "${line//[[:space:]]/}" ]]; then
            continue
        fi

        # 3. Preserve real comments untouched
        if [[ "${line#"${line%%[![:space:]]*}"}" == \#* ]]; then
            echo "$line" >> "$TMP_EDL_FILE"
            continue
        fi

        # 4. Catch trailing semicolons (causes 'Missing filename in segment.')
        if [[ "$line" =~ \;[[:space:]]*$ ]]; then
            ANY_PROBLEMS=true
            _edl_msg "Line $line_num: Stripped trailing semicolon ';' from record"
            line="${line%;*}"
        fi

        # 5. Parse %length% records vs standard comma-delimited records (allowing spaces after commas)
        filepath=""
        start=""
        end=""
        local had_prefix=false
        local prefix_valid=true

        if [[ "$line" =~ ^%([0-9]+)%(.*)$ ]]; then
            had_prefix=true
            local declared_len="${BASH_REMATCH[1]}"
            local payload="${BASH_REMATCH[2]}"
            local actual_bytes
            actual_bytes=$(_utf8_byte_len "$payload")

            if [[ "$declared_len" -eq 0 || "$declared_len" -gt "$actual_bytes" ]]; then
                ANY_PROBLEMS=true
                _edl_msg "Line $line_num: Invalid %$declared_len% byte prefix"
                echo "# INVALID_PREFIX: $line" >> "$TMP_EDL_FILE"
                continue
            fi

            filepath="$(LC_ALL=C bash -c 'printf "%s" "${1:0:$2}"' _ "$payload" "$declared_len")"
            rest="$(LC_ALL=C bash -c 'printf "%s" "${1:$2}"' _ "$payload" "$declared_len")"

            # Verify %length% landed cleanly on comma or end-of-line
            if [[ -n "$rest" && "$rest" != ,* ]]; then
                ANY_PROBLEMS=true
                prefix_valid=false
                _edl_msg "Line $line_num: %$declared_len% byte count mismatch (likely multi-byte UTF-8); recalculating"
                if [[ "$payload" =~ ^(.+),[[:space:]]*([^,]+),[[:space:]]*([^,]+)$ ]]; then
                    filepath="${BASH_REMATCH[1]}"
                    start="${BASH_REMATCH[2]}"
                    end="${BASH_REMATCH[3]}"
                fi
            else
                rest="${rest#,}"
                IFS=',' read -r start end <<< "$rest"
            fi

        elif [[ "$line" =~ ^(.+),[[:space:]]*([^,]+),[[:space:]]*([^,]+)$ ]]; then
            filepath="${BASH_REMATCH[1]}"
            start="${BASH_REMATCH[2]}"
            end="${BASH_REMATCH[3]}"
            filepath="${filepath%"${filepath##*[![:space:]]}"}"
        else
            filepath="${line%%,*}"
            filepath="${filepath%"${filepath##*[![:space:]]}"}"
            rest="${line#*,}"
            [[ "$rest" == "$line" ]] && rest=""
            IFS=',' read -r start end <<< "$rest"
        fi

        # Trim surrounding whitespace from start and end offsets
        start="${start#"${start%%[![:space:]]*}"}"
        start="${start%"${start##*[![:space:]]}"}"
        end="${end#"${end%%[![:space:]]*}"}"
        end="${end%"${end##*[![:space:]]}"}"

        # 6. Strip accidental surrounding quotes
        if [[ "$filepath" =~ ^\".*\"$ || "$filepath" =~ ^\'.*\'$ ]]; then
            ANY_PROBLEMS=true
            _edl_msg "Line $line_num: Stripped quotes from $filepath"
            filepath="${filepath:1:${#filepath}-2}"
        fi

        # 7. Catch empty filename
        if [[ -z "${filepath//[[:space:]]/}" ]]; then
            ANY_PROBLEMS=true
            _edl_msg "Line $line_num: Missing filename in segment -> '$line'"
            echo "# MISSING_FILENAME: $line" >> "$TMP_EDL_FILE"
            continue
        fi

        # 8. Resolve relative path against EDL directory and verify file exists & is non-empty
        check_path="$filepath"
        [[ "$check_path" != /* ]] && check_path="$EDL_DIR/$check_path"

        if [[ ! -f "$check_path" ]]; then
            ANY_PROBLEMS=true
            _edl_msg "Line $line_num: '$filepath' does not exist"
            echo "# MISSING_FILE: $line" >> "$TMP_EDL_FILE"
            continue
        elif [[ ! -s "$check_path" ]]; then
            ANY_PROBLEMS=true
            _edl_msg "Line $line_num: '$filepath' is 0 bytes"
            echo "# EMPTY_FILE: $line" >> "$TMP_EDL_FILE"
            continue
        fi

        # 9. Validate start and end/length values
        if [[ -z "$start" || ! "$start" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then
            ANY_PROBLEMS=true
            _edl_msg "Line $line_num: invalid start time ('$start') in $EDL_FILE"
            echo "# INVALID_START: $line" >> "$TMP_EDL_FILE"
            continue
        fi

        if [[ -z "$end" || ! "$end" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then
            ANY_PROBLEMS=true
            _edl_msg "Line $line_num: invalid length/end time ('$end') in $EDL_FILE"
            echo "# INVALID_END: $line" >> "$TMP_EDL_FILE"
            continue
        fi

        # 10. Allowlist check: wrap anything outside [A-Za-z0-9_./ -] or multi-byte UTF-8 in %bytes%
        byte_len=$(_utf8_byte_len "$filepath")
        local char_len="${#filepath}"

        if [[ ! "$filepath" =~ ^[A-Za-z0-9_./\ -]+$ || "$byte_len" -ne "$char_len" ]]; then
            if ! $had_prefix || ! $prefix_valid; then
                ANY_PROBLEMS=true
                _edl_msg "Line $line_num: Wrapped special/UTF-8 filename in %${byte_len}% prefix"
            fi
            echo "%${byte_len}%${filepath}, ${start}, ${end}" >> "$TMP_EDL_FILE"
        else
            echo "${filepath}, ${start}, ${end}" >> "$TMP_EDL_FILE"
        fi

    done < "$EDL_FILE"

    _edl_msg "The temp EDL directory is $TMP_EDL_DIR"

    if $ANY_PROBLEMS; then
        _edl_msg "$EDL_FILE had problems. A corrected version written as $TMP_EDL_FILE"
        return 1
    else
        rm -f "$TMP_EDL_FILE"
        echo "No problems in $EDL_FILE"
        return 0
    fi
}

convert_edl_file_content() {
    MAX_SIZE=$(getconf ARG_MAX)
    NOMINAL_MAX=$((MAX_SIZE-100))
    ISIZE=0

    if [[ ! -f "$1" ]]; then
            message "EDL_FILE provided does not exist - $1"    
            exit 1
    else
            message "Processing $EDL_FILE"
    fi 

    if [[ ! -f "$2" ]]; then
            message "PLAYER_FILE provided does not exist - $2"    
            exit 1
    else
            message "Processing $PLAYER_FILE"
    fi 


    while IFS=, read -r file start length; do
        LION="--\{ \"$file\" --start=$start --length=$length --\} \\"    
        strlen=$(echo $LION | wc -c)
        ISIZE=$((ISIZE+strlen))
        if [[ $ISIZE -gt $MAX_SIZE ]]; then
            message "command became too long $ISIZE"
            exit 1
        fi
        echo "$LION" >> $PLAYER_FILE
    done < "$EDL_FILE"
  
    message "$1 became $ISIZE in length vs $MAX_SIZE"
}


convert_edl_file(){
    if [[ ! -f "$1" ]]; then
        message "$1 does not exist"
        exit 1
    else
        message "Processing  $1"
        if [[ "$2" == "" ]];then
            PLAYER_FILE=$(mktemp)
        else
            PLAYER_FILE="$2"
        fi
        EDL_FILE=$(mktemp)
        cat "$1" | grep -v "#" > $EDL_FILE
    fi 

    if [[ $3 == "" ]];then
        SCREEN=0
    else
        SCREEN=$3
    fi

    if [[ $4 == "" ]];then
        echo "nohup mpv --screen=$SCREEN \\" > $PLAYER_FILE
    else
        echo "nohup mpv --screen=$SCREEN --profile=$4 \\" > $PLAYER_FILE
    fi 


    # toDo - validate
    # validate edl "$EDL_FILE"
    convert_edl_file_content "$1" $PLAYER_FILE
    # while IFS=, read -r file start length; do
    #     echo "--\{ \"$file\" --start=$start --length=$length --\} \\" >> $PLAYER_FILE
    # done < "$EDL_FILE"

}




