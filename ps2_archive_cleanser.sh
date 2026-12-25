#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later

# ps2_archive_cleanser.sh (v2.7.2-2026-12-25 Copyright (c) 2026 zencatalyst) - Automates extracting, cleaning, recompressing, and multi-format timestamp alignment.

set -euo pipefail
avail_locales=$(locale -a 2>/dev/null || true)
case $'\n'"${avail_locales,,}"$'\n' in
    *$'\nc.utf8\n'*|*$'\nc.utf-8\n'*)
        export LC_ALL=C.UTF-8
        ;;
    *)
        export LC_ALL=C
        ;;
esac
unset avail_locales
unset CDPATH

# ==============================================================================
# Signal Trap & Background Process Cleanup
# ==============================================================================
active_pid=""
active_ext_dir=""
active_new_archive=""
GAMES_DIR=""
EXTRACTED_ROOT_DIR=""
PROCESSED_ROOT_DIR=""
LOG_TMP_DIR=""
created_games_dir=0
created_extracted_root=0
created_processed_root=0

validate_tmp_dir() {
    local tmp_base="${TMPDIR:-/tmp}"
    if [[ ! -e "$tmp_base" ]]; then
        echo "Error: Temporary directory \"$tmp_base\" does not exist (it must exist and be a writable directory)."
        exit 1
    fi
    if [[ ! -d "$tmp_base" ]]; then
        echo "Error: Temporary path \"$tmp_base\" is not a directory (it must exist and be a writable directory)."
        exit 1
    fi
    if [[ ! -w "$tmp_base" || ! -x "$tmp_base" ]]; then
        echo "Error: Temporary directory \"$tmp_base\" is not writable or accessible (permission denied)."
        exit 1
    fi
}

ensure_log_tmp_dir() {
    local tmp_base="${TMPDIR:-/tmp}"
    local tmp_base_cd="$tmp_base"
    local tmp_base_abs=""
    if [[ "$tmp_base_cd" == "-" ]]; then
        tmp_base_cd="./-"
    fi
    if [[ -z "$LOG_TMP_DIR" || ! -d "$LOG_TMP_DIR" ]]; then
        if ! tmp_base_abs=$(cd -P -- "$tmp_base_cd" >/dev/null 2>&1 && pwd) || \
           ! LOG_TMP_DIR=$(mktemp -d "${tmp_base_abs%/}/ps2_archive_cleanser.XXXXXX" 2>/dev/null); then
            LOG_TMP_DIR=""
            fail_game "Error: Failed to create temporary log directory in \"$tmp_base\" (check permissions and available space)."
        fi
    fi
}

cleanup_log_tmp_dir() {
    if [[ -n "$LOG_TMP_DIR" && -d "$LOG_TMP_DIR" ]]; then
        rm -rf "$LOG_TMP_DIR"
    fi
    LOG_TMP_DIR=""
}

cleanup_staging_roots() {
    if [[ "$created_processed_root" -eq 1 && -n "$PROCESSED_ROOT_DIR" && -d "$PROCESSED_ROOT_DIR" ]]; then
        rmdir "$PROCESSED_ROOT_DIR" 2>/dev/null || true
    fi
    if [[ "$created_extracted_root" -eq 1 && -n "$EXTRACTED_ROOT_DIR" && -d "$EXTRACTED_ROOT_DIR" ]]; then
        rmdir "$EXTRACTED_ROOT_DIR" 2>/dev/null || true
    fi
    if [[ "$created_games_dir" -eq 1 && -n "$GAMES_DIR" && -d "$GAMES_DIR" ]]; then
        rmdir "$GAMES_DIR" 2>/dev/null || true
    fi
}

cleanup_on_exit() {
    local exit_code=$?
    if [[ -n "$active_pid" ]] && kill -0 "$active_pid" 2>/dev/null; then
        kill -TERM "$active_pid" 2>/dev/null || true
        wait "$active_pid" 2>/dev/null || true
    fi
    active_pid=""
    if [[ -n "$active_ext_dir" && -d "$active_ext_dir" ]]; then
        rm -rf "$active_ext_dir"
    fi
    active_ext_dir=""
    if [[ -n "$active_new_archive" ]]; then
        rm -f "$active_new_archive" "${active_new_archive}".tmp* 2>/dev/null || true
    fi
    active_new_archive=""
    cleanup_log_tmp_dir
    cleanup_staging_roots
    exit "$exit_code"
}

cleanup_on_signal() {
    printf "\r\033[K\n"
    echo "-> Interrupt received! Terminating active background tasks..."
    if [[ -n "$active_pid" ]] && kill -0 "$active_pid" 2>/dev/null; then
        kill -TERM "$active_pid" 2>/dev/null || true
        wait "$active_pid" 2>/dev/null || true
    fi
    active_pid=""
    if [[ -n "$active_ext_dir" && -d "$active_ext_dir" ]]; then
        rm -rf "$active_ext_dir"
        echo "-> Removed incomplete staging directory: \"$active_ext_dir\""
    fi
    active_ext_dir=""
    if [[ -n "$active_new_archive" ]]; then
        rm -f "$active_new_archive" "${active_new_archive}".tmp* 2>/dev/null || true
    fi
    active_new_archive=""
    cleanup_log_tmp_dir
    cleanup_staging_roots
    echo "Operation aborted."
    exit 130
}

fail_game() {
    local msg
    if [[ -n "$active_pid" ]]; then
        if kill -0 "$active_pid" 2>/dev/null; then
            kill -TERM "$active_pid" 2>/dev/null || true
            wait "$active_pid" 2>/dev/null || true
        fi
        active_pid=""
        printf "\r\033[K"
    fi
    for msg in "$@"; do
        echo "$msg"
    done
    if [[ -n "$active_ext_dir" && -d "$active_ext_dir" ]]; then
        rm -rf "$active_ext_dir"
    fi
    active_ext_dir=""
    if [[ -n "$active_new_archive" ]]; then
        rm -f "$active_new_archive" "${active_new_archive}".tmp* 2>/dev/null || true
    fi
    active_new_archive=""
    cleanup_log_tmp_dir
    cleanup_staging_roots
    exit 1
}

abort_on_eof() {
    echo ""
    echo "Operation aborted (EOF)."
    exit 1
}

# Helper function to prompt for a validated yes/no answer (re-prompts on invalid input)
# Usage: ask_yn "<prompt>" <y|n>
# Returns: 0 for yes, 1 for no (exits 1 on EOF via abort_on_eof)
ask_yn() {
    local prompt="$1"
    local default_ans="$2"
    local reply

    while true; do
        read -r -p "$prompt" reply || abort_on_eof
        case "${reply,,}" in
            y|yes)
                return 0
                ;;
            n|no)
                return 1
                ;;
            "")
                if [[ "${default_ans,,}" == "y" ]]; then
                    return 0
                else
                    return 1
                fi
                ;;
            *)
                echo "Invalid response. Please enter 'y' or 'n' (or press Enter for default)."
                ;;
        esac
    done
}

trap cleanup_on_exit EXIT
trap cleanup_on_signal INT TERM HUP

# ==============================================================================
# CLI Argument Handling & Timestamp Validation Helper
# ==============================================================================
# 2014-01-01T00:00:00Z (1388534400) ensures base archive timestamps are never older than any official PS2 game release
MIN_BASE_EPOCH=1388534400
VALIDATED_EPOCH=0
VALIDATED_TZ=""

# Helper function to validate an ISO 8601 timestamp string (YYYY-MM-DDTHH:mm:ssZ or ±hh:mm)
# Returns: 0 = valid, 1 = invalid syntax/calendar date, 2 = older than 2014-01-01T00:00:00Z
validate_iso_timestamp() {
    local input_ts="$1"
    local iso_regex='^([0-9]{4}-[0-9]{2}-[0-9]{2})T([0-9]{2}:[0-9]{2}:[0-9]{2})(Z|([+-])([0-9]{2}:[0-9]{2}))$'
    local tz_token iso_sign iso_offset posix_sign candidate_tz parsed_epoch roundtrip_iso

    if [[ ! "$input_ts" =~ $iso_regex ]]; then
        return 1
    fi

    tz_token="${BASH_REMATCH[3]}"
    if [[ "$tz_token" == "Z" ]]; then
        candidate_tz="UTC+00:00"
    else
        iso_sign="${BASH_REMATCH[4]}"
        iso_offset="${BASH_REMATCH[5]}"
        posix_sign="+"
        if [[ "$iso_sign" == "+" ]]; then
            posix_sign="-"
        fi
        candidate_tz="UTC${posix_sign}${iso_offset}"
    fi

    if ! parsed_epoch=$(date -d "$input_ts" +%s 2>/dev/null); then
        return 1
    fi

    if [[ "$tz_token" == "Z" ]]; then
        roundtrip_iso=$(TZ="$candidate_tz" date -d "@$parsed_epoch" +'%Y-%m-%dT%H:%M:%SZ')
    else
        roundtrip_iso=$(TZ="$candidate_tz" date -d "@$parsed_epoch" +'%Y-%m-%dT%H:%M:%S%:z')
    fi
    if [[ "$roundtrip_iso" != "$input_ts" ]]; then
        return 1
    fi

    if [[ "$parsed_epoch" -lt "$MIN_BASE_EPOCH" ]]; then
        return 2
    fi

    VALIDATED_EPOCH="$parsed_epoch"
    VALIDATED_TZ="$candidate_tz"
    return 0
}

print_help() {
    echo ""
    echo "ps2_archive_cleanser.sh for GNU/Linux - Automates extracting, cleaning,"
    echo "recompressing, and multi-format timestamp alignment."
    echo ""
    echo "- This script recompresses game files (i.e. ISO, BIN, CUE) aggressively and"
    echo "  efficiently with LZMA2 using 4 compression threads by default (configurable"
    echo "  via '--compression-threads' from 4 to 32 in even steps). The target"
    echo "  dictionary size is 512 MiB (512 MiB parallel chunks), and all valid even"
    echo "  thread counts produce bit-identical archives. Every resulting archive has 2"
    echo "  or 3 internal blocks (depending on the existence of jxl and/or pdf files in"
    echo "  the original archive). These blocks are independent and can be extracted"
    echo "  separately without needing to extract the whole archive first."
    echo ""
    echo "- The resulting archives have an internal structure that allows them to be"
    echo "  extracted rapidly since extraction software (e.g. 7-Zip, PeaZip, etc.) can"
    echo "  use multiple threads (up to 9 on DVD-5 and 16 on DVD-9) to decompress them"
    echo "  in parallel with a large speedup over single-threaded LZMA archives."
    echo ""
    echo "- Only single-volume, unencrypted .7z input archives are accepted (other archive"
    echo "  formats such as .zip, .rar, .wim, .tar/.gz/.bz2/.xz/.zst, and split volumes"
    echo "  are ignored; convert them to .7z first, e.g. with PeaZip Store mode, see"
    echo "  README.md). Every input archive is validated to ensure a flat root directory"
    echo "  structure, matching base filenames (including multi-track \"Name (Track n).bin\""
    echo "  layouts), valid CUE sheet FILE references, exact sector alignment (2048-byte"
    echo "  ISO or 2352-byte raw BIN sectors), and PS2 limits (max 200 input files,"
    echo "  max 99 BIN tracks, max 99 combined JXL/PDF extras, 8,152 MiB ISO, 808 MiB"
    echo "  combined BIN tracks, 39.50 MiB extras, and 8,192 MiB total uncompressed size;"
    echo "  generated Verification.txt is capped at 512 KiB). The script also inspects"
    echo "  the disc filesystem to verify a valid root SYSTEM.CNF, a \"BOOT2 = cdrom0:\""
    echo "  entry, and the existence of the target boot executable inside the disc image."
    echo ""
    echo "- If a Redump PlayStation 2 \".dat\" XML file is present in the target"
    echo "  directory, the script automatically detects it and offers two-stage"
    echo "  verification: a fast pre-flight check (filename, size, and CRC32) before"
    echo "  extraction, followed by a full cryptographic check (filename, size, and"
    echo "  SHA-1) of the extracted disc images. A newly generated Verification.txt"
    echo "  manifest recording an optional Creator's Note, the BOOT2 executable, Redump"
    echo "  verification status, and CRC32, SHA-1, SHA-512, and SHA3-512 checksums is"
    echo "  embedded into each archive."
    echo ""
    echo "- Internal disc files (.iso, .bin) are stamped in UTC to their original"
    echo "  ISO-9660 mastering timestamp (with .cue sheets staggered +1 second later)."
    echo "  Outer archives and internal auxiliary files (Verification.txt, .jxl, .pdf)"
    echo "  are regularized sequentially (+1 minute per archive; +1 second per category:"
    echo "  Verification.txt, .jxl, .pdf, then outer archive) using either the first"
    echo "  archive's timestamp or a user-specified ISO 8601 timestamp"
    echo "  (YYYY-MM-DDTHH:mm:ssZ or ±hh:mm, minimum 2014-01-01T00:00:00Z), while"
    echo "  preserving the chosen timezone offset in Verification.txt."
    echo ""
    echo "Options:"
    echo "  -h, --help"
    echo "      Display this help message and exit."
    echo "  -v, --version"
    echo "      Display version and license information and exit."
    echo "  --ram-usage-guide"
    echo "      Display the per-thread RAM usage and requirement table (in GiB) for all"
    echo "      valid '--compression-threads' values (4 to 32) and exit. May be"
    echo "      combined with '--env-ram-usage <VAL>' to render a custom table."
    echo "  -y, --yes"
    echo "      Run in non-interactive mode. Automatically answers 'yes' to workflow"
    echo "      confirmation prompts (scanning, validation, creating PS2-Games/, and"
    echo "      launching) and applies safe defaults unless overridden by option flags."
    echo "      Requires '-t' / '--timestamp'. All option flags below (except '-d' /"
    echo "      '--target-dir', '--ramdisk-dir', '--compression-threads', and"
    echo "      '--env-ram-usage') require '-y'."
    echo "  -t, --timestamp <ISO8601|first>"
    echo "      Required with '-y'. Set the base archive timestamp to a custom ISO 8601"
    echo "      date/time (YYYY-MM-DDTHH:mm:ssZ or ±hh:mm, min 2014-01-01T00:00:00Z) or"
    echo "      'first' to keep the first archive's modification timestamp."
    echo "  --redump-verification, --no-redump-verification"
    echo "      Enable or disable Redump .dat verification in non-interactive mode"
    echo "      (default with -y: '--redump-verification'; aborts if no .dat is found)."
    echo "  --skip-existing, --overwrite-existing"
    echo "      Skip duplicate archives that already exist in PS2-Games/ and move them"
    echo "      to Skipped-PS2-Game-Archives/, or reprocess and overwrite them"
    echo "      (default with -y: '--skip-existing')."
    echo "  --output-archives-test, --no-output-archives-test"
    echo "      Enable or disable the '7z t' test on newly created (output) archives"
    echo "      in Step 9 (default with -y: '--output-archives-test')."
    echo "  --input-archives-test, --no-input-archives-test"
    echo "      Enable or disable a read-only '7z t' test on the remaining input"
    echo "      archives during setup before launch (default with -y:"
    echo "      '--no-input-archives-test'). Tests every remaining archive and lists"
    echo "      all failures before exiting."
    echo "  --validate-only"
    echo "      Run setup and validation in non-interactive mode, print the summary,"
    echo "      and exit without modifying any files (default with -y: off)."
    echo "      Fail-fast like a real run; does not check disc contents"
    echo "      (SYSTEM.CNF/BOOT2) and cannot guarantee later runtime conditions"
    echo "      (RAM, free space, or file changes). Combine with"
    echo "      '--input-archives-test' to also test input archive integrity."
    echo "  --display-hash <SHA-1|SHA-512|SHA3-512>"
    echo "      Select the hash algorithm displayed for extracted files in Step 3"
    echo "      (default with -y: 'SHA-1')."
    echo "  --creator-note <TEXT>"
    echo "      Add a line to the Creator's Note box in Verification.txt (repeatable up"
    echo "      to 15 times; each line max 90 printable ASCII characters after expanding"
    echo "      tabs to 4 spaces; pass '' for a blank line; leading/trailing blank lines"
    echo "      are trimmed). Mutually exclusive with '--creator-note-file'."
    echo "  --creator-note-file <FILE>"
    echo "      Read the Creator's Note for Verification.txt from a plain-text file"
    echo "      (max 15 lines, max 90 printable ASCII characters per line after tab"
    echo "      expansion, max 4 KiB). Mutually exclusive with '--creator-note'."
    echo "  -d, --target-dir <DIR>"
    echo "      Specify the directory containing your .7z game archives (defaults to the"
    echo "      current working directory). Can be used in both interactive and"
    echo "      non-interactive ('-y') modes."
    echo "  --ramdisk-dir <DIR>"
    echo "      Extract game archives into '<DIR>/temporary-extracted-archives' on a"
    echo "      ramdisk (tmpfs/ramfs) to reduce SSD/HDD wear and speed up processing."
    echo "      Can be used in both interactive and non-interactive ('-y') modes."
    echo "      Recommended for systems with at least 24 GiB of RAM (18.51 GiB free at"
    echo "      4 threads) and at least 8.50 GiB of free space in '<DIR>'."
    echo "  --compression-threads <N>"
    echo "      Set the LZMA2 compression thread count ('-mmt') to an even integer from"
    echo "      4 to 32 (default: 4). Can be used in both interactive and '-y' modes."
    echo "      All valid values produce bit-identical archives; higher values require"
    echo "      more RAM (~11.51 GiB at 4 threads up to ~89.60 GiB at 32 threads) and"
    echo "      also scale the extraction/testing ('-mmemuse') memory budget."
    echo "  --env-ram-usage <VAL>"
    echo "      Override the assumed usable OS/environment RAM usage (default: '3g')."
    echo "      Accepts an integer with 'm' (MiB) or 'g' (GiB) suffix from '128m' to"
    echo "      '1024g' (e.g. '512m', '1g', '8g'). Can be used in interactive, '-y',"
    echo "      and '--ram-usage-guide' modes. Rejected during execution if >= the"
    echo "      system's detected usable RAM ('MemTotal')."
    echo "  --force-with-risks"
    echo "      Proceed in non-interactive mode even if CPU threads are under 4,"
    echo "      usable system RAM ('MemTotal') is below the required threshold"
    echo "      (14.51 GiB disk / 22.51 GiB '--ramdisk-dir' / 38.51 GiB ramdisk"
    echo "      target at 4 threads and default '3g' env RAM; scales with"
    echo "      '--compression-threads' and '--env-ram-usage'), free target space is"
    echo "      under 24.00 GiB, or free ramdisk space is under 8.50 GiB."
    echo ""
    echo "Warning: At the default 4 threads ('-md=512m'), this script uses up to ~11.51"
    echo "GiB of RAM during compression (step 8), scaling up to ~89.60 GiB at 32 threads."
    echo "Using '--ramdisk-dir' requires up to an additional ~8.00 GiB of RAM to stage"
    echo "extracted DVD-9 disc files in memory (uncompressed size is capped at 8,192"
    echo "MiB). Running with a ramdisk-backed target directory (tmpfs/ramfs) can use up"
    echo "to ~35.51 GiB at 4 threads for a single 8 GiB archive (at least 40 GiB RAM +"
    echo "8 GiB swap recommended, scaling with '--compression-threads'). Running without"
    echo "enough free memory may cause a system freeze or heavy swapping."
    echo ""
    echo "System requirements (for default 4 compression threads; higher CPU thread"
    echo "counts speed up parallel extraction/testing and higher '--compression-threads'):"
    echo ""
    echo "- Minimum system specs (tolerable performance):"
    echo "  RAM: 16 GiB + 4 GiB swap"
    echo "  CPU: 2 cores (min. 4 threads)"
    echo "  Storage: 2.5\" HDD (min. 24 GiB free space)"
    echo ""
    echo "- Budget system specs (moderate performance):"
    echo "  RAM: 16 GiB + 8 GiB swap"
    echo "  CPU: 4 cores (min. 8 threads)"
    echo "  Storage: 3.5\" HDD (min. 24 GiB free space)"
    echo ""
    echo "- Medium system specs (good performance):"
    echo "  RAM: 24 GiB + 8 GiB swap (required for --ramdisk-dir)"
    echo "  CPU: 6 cores (min. 12 threads)"
    echo "  Storage: 2.5\" SSD (min. 24 GiB free space)"
    echo ""
    echo "- High-end system specs (high performance):"
    echo "  RAM: 40 GiB + 8 GiB swap (required for ramdisk-based --target-dir)"
    echo "  CPU: 8 cores (min. 16 threads)"
    echo "  Storage: NVMe SSD (min. 24 GiB free space)"
    echo ""
    echo "System requirements (for 32 compression threads with a ramdisk-based target):"
    echo ""
    echo "- Ultimate system specs (maximum performance):"
    echo "  RAM: 128+ GiB"
    echo "  CPU: 24 cores (min. 48 threads)"
    echo "  Storage: NVMe SSD (min. 24 GiB free space)"
    echo ""
    echo "Documentation (README):"
    echo "  https://github.com/zencatalyst/ps2-archive-cleanser/blob/main/README.md"
    echo ""
    echo "Released under the GNU GPL, version 2 or later (at your option)."
    echo "Copyright (c) 2026 zencatalyst."
    echo ""
}

print_version() {
    echo ""
    echo "ps2_archive_cleanser.sh v2.7.2-2026-12-25"
    echo "Copyright (c) 2026, zencatalyst."
    echo "Repository: https://github.com/zencatalyst/ps2-archive-cleanser"
    echo ""
    echo "This program is free software; you can redistribute it and/or modify"
    echo "it under the terms of the GNU General Public License as published by"
    echo "the Free Software Foundation; either version 2 of the License, or"
    echo "(at your option) any later version."
    echo ""
    echo "This program is distributed in the hope that it will be useful,"
    echo "but WITHOUT ANY WARRANTY; without even the implied warranty of"
    echo "MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the"
    echo "GNU General Public License for more details."
    echo ""
    echo "You should have received a copy of the GNU General Public License"
    echo "along with this program. If not, see http://www.gnu.org/licenses/."
    echo ""
}

USE_ENV_RAM_USAGE=0
ENV_RAM_KB=$(( 3 * 1048576 ))

parse_env_ram_usage_arg() {
    local val="$1"
    local num
    if [[ "$val" =~ ^([1-9][0-9]{0,6})[mM]$ ]]; then
        num="${BASH_REMATCH[1]}"
        if (( num >= 128 && num <= 1048576 )); then
            ENV_RAM_KB=$(( num * 1024 ))
            return 0
        fi
    elif [[ "$val" =~ ^([1-9][0-9]{0,3})[gG]$ ]]; then
        num="${BASH_REMATCH[1]}"
        if (( num >= 1 && num <= 1024 )); then
            ENV_RAM_KB=$(( num * 1048576 ))
            return 0
        fi
    fi
    echo "Error: Invalid value '$val' for '--env-ram-usage'. Expected an integer with 'm' (MiB) or 'g' (GiB) suffix between 128m and 1024g (e.g. 512m, 1g, 3g)."
    echo "Use --help for usage information."
    exit 1
}

print_ram_usage_guide() {
    local border t t2 out_bufs z_kb z_h z_gib
    local fd_kb fd_h fd_gib fr_kb fr_h fr_gib ff_kb ff_h ff_gib
    local ud_kb ud_h ud_gib ur_kb ur_h ur_gib uf_kb uf_h uf_gib
    local env_h env_gib t_lbl

    env_h=$(( (ENV_RAM_KB * 100 + 524288) / 1048576 ))
    printf -v env_gib "%d.%02d" $(( env_h / 100 )) $(( env_h % 100 ))
    border="+---------+---------+------------------------+-----------------------------+"

    echo ""
    echo "ps2_archive_cleanser.sh - RAM Usage & Requirements Guide"
    echo ""
    echo "All memory values below are in binary GiB for worst-case 8.00 GiB DVD-9"
    echo "processing with LZMA2 (-md=512m, -mx9, bt4)."
    if [[ "$USE_ENV_RAM_USAGE" -eq 1 ]]; then
        echo "Environment RAM usage: ${env_gib} GiB (custom; default is 3.00 GiB)."
    else
        echo "Environment RAM usage: ${env_gib} GiB (default; override with '--env-ram-usage')."
    fi
    echo ""
    echo "Storage modes:"
    echo "  - Disk:    Target and staging directories on SSD/HDD (+0.00 GiB staging)."
    echo "  - +Ram:    Disk target with '--ramdisk-dir' (+8.00 GiB extracted files)."
    echo "  - Full:    Target directory itself on tmpfs/ramfs (+16.00 GiB free RAM for"
    echo "             extracted + new archive; +24.00 GiB total incl. 8.00 GiB input)."
    echo ""
    echo "$border"
    echo "| Threads | 7z Peak |   Min Free RAM (GiB)   |     Min Usable RAM (GiB)    |"
    echo "|  (-mmt) |  (GiB)  |  Disk / +Ram  /  Full  |  Disk   /  +Ram   /  Full   |"
    echo "$border"

    for (( t=4; t<=32; t+=2 )); do
        t2=$(( t / 2 ))
        out_bufs=$(( t2 + (t2 / 8) + 1 ))
        z_kb=$(( t2 * 5248512 + out_bufs * 524800 ))

        z_h=$(( (z_kb * 100 + 524288) / 1048576 ))
        printf -v z_gib "%d.%02d" $(( z_h / 100 )) $(( z_h % 100 ))

        fd_kb=$(( z_kb - 1048576 ))
        fd_h=$(( (fd_kb * 100 + 524288) / 1048576 ))
        printf -v fd_gib "%d.%02d" $(( fd_h / 100 )) $(( fd_h % 100 ))

        fr_kb=$(( z_kb + 7 * 1048576 ))
        fr_h=$(( (fr_kb * 100 + 524288) / 1048576 ))
        printf -v fr_gib "%d.%02d" $(( fr_h / 100 )) $(( fr_h % 100 ))

        ff_kb=$(( z_kb + 15 * 1048576 ))
        ff_h=$(( (ff_kb * 100 + 524288) / 1048576 ))
        printf -v ff_gib "%d.%02d" $(( ff_h / 100 )) $(( ff_h % 100 ))

        ud_kb=$(( z_kb + ENV_RAM_KB ))
        ud_h=$(( (ud_kb * 100 + 524288) / 1048576 ))
        printf -v ud_gib "%d.%02d" $(( ud_h / 100 )) $(( ud_h % 100 ))

        ur_kb=$(( z_kb + 8 * 1048576 + ENV_RAM_KB ))
        ur_h=$(( (ur_kb * 100 + 524288) / 1048576 ))
        printf -v ur_gib "%d.%02d" $(( ur_h / 100 )) $(( ur_h % 100 ))

        uf_kb=$(( z_kb + 24 * 1048576 + ENV_RAM_KB ))
        uf_h=$(( (uf_kb * 100 + 524288) / 1048576 ))
        printf -v uf_gib "%d.%02d" $(( uf_h / 100 )) $(( uf_h % 100 ))

        if [[ "$t" -eq 4 ]]; then
            t_lbl="4 (def)"
        else
            printf -v t_lbl "  %2d   " "$t"
        fi

        printf "| %-7s | %7s | %5s / %5s / %6s | %7s / %7s / %7s |\n" \
            "$t_lbl" "$z_gib" "$fd_gib" "$fr_gib" "$ff_gib" "$ud_gib" "$ur_gib" "$uf_gib"
    done

    echo "$border"
    echo ""
    echo "Notes:"
    echo "  - 7z Peak:    Worst-case LZMA2 encoder RAM ceiling. The same budget is"
    echo "                passed to '7z x' and '7z t' via '-mmemuse' so peak RAM"
    echo "                stays deterministic across extraction, compression, and"
    echo "                testing."
    echo "  - Min Free:   Available RAM ('MemAvailable') required to launch when"
    echo "                usable RAM meets the required threshold (7z Peak + staging"
    echo "                RAM minus 1.00 GiB)."
    echo "  - Min Usable: Kernel-reported usable system RAM ('MemTotal', excluding"
    echo "                firmware/iGPU hardware reservation) required without"
    echo "                warning: 7z Peak + staging RAM + ${env_gib} GiB env RAM."
    echo "                Full ramdisk mode also recommends at least 8.00 GiB of"
    echo "                swap. All valid even thread counts (4-32) produce"
    echo "                bit-identical archives."
    echo ""
}

print_complete_flags() {
    printf '%s\n' \
        -h --help \
        -v --version \
        --ram-usage-guide \
        -y --yes \
        -t --timestamp \
        --redump-verification --no-redump-verification \
        --skip-existing --overwrite-existing \
        --output-archives-test --no-output-archives-test \
        --input-archives-test --no-input-archives-test \
        --validate-only \
        --display-hash \
        --creator-note --creator-note-file \
        -d --target-dir \
        --ramdisk-dir \
        --compression-threads \
        --env-ram-usage \
        --force-with-risks
}

# Pre-scan for --_complete-flags, --help/-h, --version/-v, or --ram-usage-guide
show_ram_guide=0
for arg in "$@"; do
    case "$arg" in
        --_complete-flags)
            print_complete_flags
            exit 0
            ;;
        --help|-h)
            print_help
            exit 0
            ;;
        --version|-v)
            print_version
            exit 0
            ;;
        --ram-usage-guide)
            show_ram_guide=1
            ;;
    esac
done

if [[ "$show_ram_guide" -eq 1 ]]; then
    prescan_args=("$@")
    for (( idx=0; idx<${#prescan_args[@]}; idx++ )); do
        case "${prescan_args[idx]}" in
            --env-ram-usage)
                if (( idx + 1 >= ${#prescan_args[@]} )) || [[ -z "${prescan_args[idx+1]}" || "${prescan_args[idx+1]}" == -* ]]; then
                    echo "Error: Option '--env-ram-usage' requires an argument (<128m..1024g>)."
                    echo "Use --help for usage information."
                    exit 1
                fi
                USE_ENV_RAM_USAGE=1
                parse_env_ram_usage_arg "${prescan_args[idx+1]}"
                idx=$((idx + 1))
                ;;
            --env-ram-usage=*)
                USE_ENV_RAM_USAGE=1
                parse_env_ram_usage_arg "${prescan_args[idx]#*=}"
                ;;
        esac
    done
    print_ram_usage_guide
    exit 0
fi

NON_INTERACTIVE=0
CLI_FORCE_WITH_RISKS=0
CLI_TIMESTAMP_MODE=""
CLI_TIMESTAMP_RAW=""
CLI_PARSED_EPOCH=0
CLI_CUSTOM_TZ=""
CLI_REDUMP_MODE=""
CLI_OVERWRITE_MODE=""
CLI_OUTPUT_TEST_MODE=""
CLI_INPUT_TEST_MODE=""
VALIDATE_ONLY=0
CLI_DISPLAY_HASH="SHA-1"
CLI_DISPLAY_HASH_SET=0
CLI_CREATOR_NOTE_SET=0
CLI_CREATOR_NOTE_RAW=()
CLI_CREATOR_NOTE_FILE=""
CLI_CREATOR_NOTE_FILE_SET=0
CREATOR_NOTE_LINES=()
VALIDATED_NOTE_LINE=""
VALIDATED_NOTE_LEN=0
USE_TARGET_DIR=0
CLI_TARGET_DIR=""
TARGET_DIR=""
target_dev_id=""
TARGET_ON_RAMDISK=0
TARGET_IS_RAMFS=0
USE_RAMDISK=0
RAMDISK_DIR=""
ramdisk_dev_id=""
RAMDISK_IS_RAMFS=0
SAME_RAMDISK_MOUNT=0
USE_COMPRESSION_THREADS=0
COMPRESSION_THREADS=4
used_option_flags=()

parse_display_hash_arg() {
    local val="$1"
    case "${val,,}" in
        1|sha-1|sha1)
            CLI_DISPLAY_HASH="SHA-1"
            ;;
        2|sha-512|sha512)
            CLI_DISPLAY_HASH="SHA-512"
            ;;
        3|sha3-512|sha3_512|sha3512)
            CLI_DISPLAY_HASH="SHA3-512"
            ;;
        *)
            echo "Error: Invalid value '$val' for '--display-hash'. Expected 'SHA-1', 'SHA-512', or 'SHA3-512'."
            echo "Use --help for usage information."
            exit 1
            ;;
    esac
}

parse_compression_threads_arg() {
    local val="$1"
    if [[ ! "$val" =~ ^[1-9][0-9]?$ ]] || (( val < 4 || val > 32 || val % 2 != 0 )); then
        echo "Error: Invalid value '$val' for '--compression-threads'. Expected an even integer between 4 and 32 (e.g. 4, 6, 8, ..., 32)."
        echo "Use --help for usage information."
        exit 1
    fi
    COMPRESSION_THREADS="$val"
}

# Validate and normalize a single Creator's Note line:
#   - strips a single trailing CR, trims trailing spaces/tabs under C locale, expands remaining tabs to 4 spaces
#   - enforces printable ASCII (0x20-0x7E) strictly under C locale
#   - enforces max 90 columns after tab expansion
# Returns: 0 = valid (sets VALIDATED_NOTE_LINE & VALIDATED_NOTE_LEN), 1 = invalid chars, 2 = > 90 columns
validate_creator_note_line() {
    local line="${1%$'\r'}"
    local old_lc="${LC_ALL:-}"
    local trim_regex=$'^(.*[^ \t])'

    LC_ALL=C
    if [[ "$line" =~ $trim_regex ]]; then
        line="${BASH_REMATCH[1]}"
    else
        line=""
    fi
    line="${line//$'\t'/    }"

    if [[ ! "$line" =~ ^[[:print:]]*$ ]]; then
        LC_ALL="$old_lc"
        return 1
    fi
    LC_ALL="$old_lc"

    VALIDATED_NOTE_LEN="${#line}"
    if [[ "$VALIDATED_NOTE_LEN" -gt 90 ]]; then
        return 2
    fi

    VALIDATED_NOTE_LINE="$line"
    return 0
}

# Trim leading and trailing blank lines from CREATOR_NOTE_LINES
finalize_creator_note_lines() {
    local total="${#CREATOR_NOTE_LINES[@]}"
    local first=0 last=$((total - 1)) i
    local -a trimmed=()

    if [[ "$total" -eq 0 ]]; then
        return 0
    fi

    while [[ "$first" -le "$last" && -z "${CREATOR_NOTE_LINES[first]}" ]]; do
        first=$((first + 1))
    done
    while [[ "$last" -ge "$first" && -z "${CREATOR_NOTE_LINES[last]}" ]]; do
        last=$((last - 1))
    done

    if [[ "$first" -gt "$last" ]]; then
        CREATOR_NOTE_LINES=()
        return 0
    fi

    for (( i=first; i<=last; i++ )); do
        trimmed+=("${CREATOR_NOTE_LINES[i]}")
    done
    CREATOR_NOTE_LINES=("${trimmed[@]}")
}

# Print the 100-column Creator's Note ASCII box (3 lines with '-' when empty; max 20 lines with bottom blank line)
print_creator_note_box() {
    local border note_line
    border=$(printf '%.0s*' {1..100})
    echo "$border"
    if [[ "${#CREATOR_NOTE_LINES[@]}" -eq 0 ]]; then
        printf "| %-96s |\n" "Creator's Note: -"
    else
        printf "| %-96s |\n" "Creator's Note:"
        printf "| %-96s |\n" ""
        for note_line in "${CREATOR_NOTE_LINES[@]}"; do
            printf "|    %-90s    |\n" "$note_line"
        done
        printf "| %-96s |\n" ""
    fi
    echo "$border"
}

is_known_cli_flag() {
    case "$1" in
        -h|--help|-v|--version|--ram-usage-guide|--_complete-flags|\
        -y|--yes|-t|--timestamp|--timestamp=*|\
        --redump-verification|--no-redump-verification|\
        --skip-existing|--overwrite-existing|\
        --output-archives-test|--no-output-archives-test|\
        --input-archives-test|--no-input-archives-test|\
        --validate-only|\
        --display-hash|--display-hash=*|\
        --creator-note|--creator-note=*|\
        --creator-note-file|--creator-note-file=*|\
        -d|--target-dir|--target-dir=*|\
        --ramdisk-dir|--ramdisk-dir=*|\
        --compression-threads|--compression-threads=*|\
        --env-ram-usage|--env-ram-usage=*|\
        --force-with-risks)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

add_cli_creator_note_line() {
    local raw_val="$1"
    local note_rc=0

    if [[ "${#CREATOR_NOTE_LINES[@]}" -ge 15 ]]; then
        echo "Error: Option '--creator-note' can be specified at most 15 times (max 15 lines)."
        echo "Use --help for usage information."
        exit 1
    fi
    validate_creator_note_line "$raw_val" || note_rc=$?
    if [[ "$note_rc" -eq 1 ]]; then
        echo "Error: Invalid characters in '--creator-note' line $(( ${#CREATOR_NOTE_LINES[@]} + 1 )). Only printable ASCII characters (0x20-0x7E) and tabs are allowed (pass one line per '--creator-note')."
        exit 1
    elif [[ "$note_rc" -eq 2 ]]; then
        echo "Error: '--creator-note' line $(( ${#CREATOR_NOTE_LINES[@]} + 1 )) is ${VALIDATED_NOTE_LEN} columns wide after tab expansion (maximum allowed is 90 columns)."
        exit 1
    fi
    CREATOR_NOTE_LINES+=("$VALIDATED_NOTE_LINE")
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -y|--yes)
            NON_INTERACTIVE=1
            shift
            ;;
        --force-with-risks)
            CLI_FORCE_WITH_RISKS=1
            used_option_flags+=("$1")
            shift
            ;;
        -t|--timestamp)
            if [[ $# -lt 2 || "$2" == -* ]]; then
                echo "Error: Option '$1' requires an argument (<ISO8601|first>)."
                echo "Use --help for usage information."
                exit 1
            fi
            used_option_flags+=("$1")
            CLI_TIMESTAMP_RAW="$2"
            if [[ "${2,,}" == "first" ]]; then
                CLI_TIMESTAMP_MODE="first"
            else
                CLI_TIMESTAMP_MODE="custom"
            fi
            shift 2
            ;;
        --timestamp=*)
            used_option_flags+=("--timestamp")
            CLI_TIMESTAMP_RAW="${1#*=}"
            if [[ -z "$CLI_TIMESTAMP_RAW" ]]; then
                echo "Error: Option '--timestamp' requires a non-empty argument (<ISO8601|first>)."
                echo "Use --help for usage information."
                exit 1
            fi
            if [[ "${CLI_TIMESTAMP_RAW,,}" == "first" ]]; then
                CLI_TIMESTAMP_MODE="first"
            else
                CLI_TIMESTAMP_MODE="custom"
            fi
            shift
            ;;
        --redump-verification)
            if [[ "$CLI_REDUMP_MODE" == "disable" ]]; then
                echo "Error: Cannot specify both '--redump-verification' and '--no-redump-verification'."
                exit 1
            fi
            CLI_REDUMP_MODE="enable"
            used_option_flags+=("$1")
            shift
            ;;
        --no-redump-verification)
            if [[ "$CLI_REDUMP_MODE" == "enable" ]]; then
                echo "Error: Cannot specify both '--redump-verification' and '--no-redump-verification'."
                exit 1
            fi
            CLI_REDUMP_MODE="disable"
            used_option_flags+=("$1")
            shift
            ;;
        --overwrite-existing)
            if [[ "$CLI_OVERWRITE_MODE" == "skip" ]]; then
                echo "Error: Cannot specify both '--overwrite-existing' and '--skip-existing'."
                exit 1
            fi
            CLI_OVERWRITE_MODE="overwrite"
            used_option_flags+=("$1")
            shift
            ;;
        --skip-existing)
            if [[ "$CLI_OVERWRITE_MODE" == "overwrite" ]]; then
                echo "Error: Cannot specify both '--overwrite-existing' and '--skip-existing'."
                exit 1
            fi
            CLI_OVERWRITE_MODE="skip"
            used_option_flags+=("$1")
            shift
            ;;
        --output-archives-test)
            if [[ "$CLI_OUTPUT_TEST_MODE" == "disable" ]]; then
                echo "Error: Cannot specify both '--output-archives-test' and '--no-output-archives-test'."
                exit 1
            fi
            CLI_OUTPUT_TEST_MODE="enable"
            used_option_flags+=("$1")
            shift
            ;;
        --no-output-archives-test)
            if [[ "$CLI_OUTPUT_TEST_MODE" == "enable" ]]; then
                echo "Error: Cannot specify both '--output-archives-test' and '--no-output-archives-test'."
                exit 1
            fi
            CLI_OUTPUT_TEST_MODE="disable"
            used_option_flags+=("$1")
            shift
            ;;
        --input-archives-test)
            if [[ "$CLI_INPUT_TEST_MODE" == "disable" ]]; then
                echo "Error: Cannot specify both '--input-archives-test' and '--no-input-archives-test'."
                exit 1
            fi
            CLI_INPUT_TEST_MODE="enable"
            used_option_flags+=("$1")
            shift
            ;;
        --no-input-archives-test)
            if [[ "$CLI_INPUT_TEST_MODE" == "enable" ]]; then
                echo "Error: Cannot specify both '--input-archives-test' and '--no-input-archives-test'."
                exit 1
            fi
            CLI_INPUT_TEST_MODE="disable"
            used_option_flags+=("$1")
            shift
            ;;
        --validate-only)
            VALIDATE_ONLY=1
            used_option_flags+=("$1")
            shift
            ;;
        --display-hash)
            if [[ $# -lt 2 || "$2" == -* ]]; then
                echo "Error: Option '--display-hash' requires an argument (<SHA-1|SHA-512|SHA3-512>)."
                echo "Use --help for usage information."
                exit 1
            fi
            used_option_flags+=("--display-hash")
            CLI_DISPLAY_HASH_SET=1
            parse_display_hash_arg "$2"
            shift 2
            ;;
        --display-hash=*)
            used_option_flags+=("--display-hash")
            CLI_DISPLAY_HASH_SET=1
            parse_display_hash_arg "${1#*=}"
            shift
            ;;
        --creator-note)
            if [[ "$CLI_CREATOR_NOTE_FILE_SET" -eq 1 ]]; then
                echo "Error: Cannot specify both '--creator-note' and '--creator-note-file'."
                exit 1
            fi
            if [[ $# -lt 2 ]]; then
                echo "Error: Option '--creator-note' requires an argument (<TEXT>)."
                echo "Use --help for usage information."
                exit 1
            fi
            if is_known_cli_flag "$2"; then
                echo "Error: Option '--creator-note' requires an argument (<TEXT>); got option '$2'. Pass '--creator-note=$2' if you literally want that text."
                echo "Use --help for usage information."
                exit 1
            fi
            used_option_flags+=("--creator-note")
            CLI_CREATOR_NOTE_SET=1
            CLI_CREATOR_NOTE_RAW+=("$2")
            shift 2
            ;;
        --creator-note=*)
            if [[ "$CLI_CREATOR_NOTE_FILE_SET" -eq 1 ]]; then
                echo "Error: Cannot specify both '--creator-note' and '--creator-note-file'."
                exit 1
            fi
            used_option_flags+=("--creator-note")
            CLI_CREATOR_NOTE_SET=1
            CLI_CREATOR_NOTE_RAW+=("${1#*=}")
            shift
            ;;
        --creator-note-file)
            if [[ "$CLI_CREATOR_NOTE_SET" -eq 1 ]]; then
                echo "Error: Cannot specify both '--creator-note' and '--creator-note-file'."
                exit 1
            fi
            if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
                echo "Error: Option '--creator-note-file' requires an argument (<FILE>)."
                echo "Use --help for usage information."
                exit 1
            fi
            used_option_flags+=("--creator-note-file")
            CLI_CREATOR_NOTE_FILE_SET=1
            CLI_CREATOR_NOTE_FILE="$2"
            shift 2
            ;;
        --creator-note-file=*)
            if [[ "$CLI_CREATOR_NOTE_SET" -eq 1 ]]; then
                echo "Error: Cannot specify both '--creator-note' and '--creator-note-file'."
                exit 1
            fi
            CLI_CREATOR_NOTE_FILE="${1#*=}"
            if [[ -z "$CLI_CREATOR_NOTE_FILE" ]]; then
                echo "Error: Option '--creator-note-file' requires a non-empty argument (<FILE>)."
                echo "Use --help for usage information."
                exit 1
            fi
            used_option_flags+=("--creator-note-file")
            CLI_CREATOR_NOTE_FILE_SET=1
            shift
            ;;
        -d|--target-dir)
            if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
                echo "Error: Option '$1' requires an argument (<DIR>)."
                echo "Use --help for usage information."
                exit 1
            fi
            USE_TARGET_DIR=1
            CLI_TARGET_DIR="$2"
            shift 2
            ;;
        --target-dir=*)
            CLI_TARGET_DIR="${1#*=}"
            if [[ -z "$CLI_TARGET_DIR" ]]; then
                echo "Error: Option '--target-dir' requires a non-empty argument (<DIR>)."
                echo "Use --help for usage information."
                exit 1
            fi
            USE_TARGET_DIR=1
            shift
            ;;
        --ramdisk-dir)
            if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
                echo "Error: Option '--ramdisk-dir' requires an argument (<DIR>)."
                echo "Use --help for usage information."
                exit 1
            fi
            USE_RAMDISK=1
            RAMDISK_DIR="$2"
            shift 2
            ;;
        --ramdisk-dir=*)
            RAMDISK_DIR="${1#*=}"
            if [[ -z "$RAMDISK_DIR" ]]; then
                echo "Error: Option '--ramdisk-dir' requires a non-empty argument (<DIR>)."
                echo "Use --help for usage information."
                exit 1
            fi
            USE_RAMDISK=1
            shift
            ;;
        --compression-threads)
            if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
                echo "Error: Option '--compression-threads' requires an argument (<4..32, even>)."
                echo "Use --help for usage information."
                exit 1
            fi
            USE_COMPRESSION_THREADS=1
            parse_compression_threads_arg "$2"
            shift 2
            ;;
        --compression-threads=*)
            USE_COMPRESSION_THREADS=1
            parse_compression_threads_arg "${1#*=}"
            shift
            ;;
        --env-ram-usage)
            if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
                echo "Error: Option '--env-ram-usage' requires an argument (<128m..1024g>)."
                echo "Use --help for usage information."
                exit 1
            fi
            USE_ENV_RAM_USAGE=1
            parse_env_ram_usage_arg "$2"
            shift 2
            ;;
        --env-ram-usage=*)
            USE_ENV_RAM_USAGE=1
            parse_env_ram_usage_arg "${1#*=}"
            shift
            ;;
        *)
            echo "Error: Unknown argument '$1'."
            echo "Use --help for usage information."
            exit 1
            ;;
    esac
done

# Strict mode validation: option flags require -y / --yes
if [[ "$NON_INTERACTIVE" -eq 0 && "${#used_option_flags[@]}" -gt 0 ]]; then
    echo "Error: Option '${used_option_flags[0]}' requires non-interactive mode ('-y' or '--yes')."
    echo "Use --help for usage information."
    exit 1
fi

# Non-interactive mode requires -t / --timestamp <ISO8601|first>
if [[ "$NON_INTERACTIVE" -eq 1 && -z "$CLI_TIMESTAMP_MODE" ]]; then
    echo "Error: Non-interactive mode ('-y' / '--yes') requires '--timestamp <ISO8601|first>' (or '-t <ISO8601|first>')."
    echo "Use --help for usage information."
    exit 1
fi

# ==============================================================================
# Required Dependencies & Version Check
# ==============================================================================
dep_errors=()
if (( BASH_VERSINFO[0] < 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] < 2) )); then
    dep_errors+=("Bash ${BASH_VERSION:-unknown} detected; Bash 5.2 or newer is required.")
fi

missing_deps=()
for cmd in 7z bchunk rhash awk date stat sort find xargs df touch mktemp dd grep tr tail cut mv rm rmdir mkdir basename sync sleep; do
    if ! command -v "$cmd" &> /dev/null; then
        missing_deps+=("$cmd")
    fi
done

if command -v 7z &> /dev/null; then
    sevenz_banner=$(7z 2>&1 || true)
    sevenz_ver_regex='7-[Zz]ip[[:space:]]+(\([^)]*\)[[:space:]]+|\[[^]]*\][[:space:]]+)*([0-9]+)\.([0-9]+)'
    if [[ "$sevenz_banner" =~ $sevenz_ver_regex ]]; then
        sevenz_maj=$(( 10#${BASH_REMATCH[2]} ))
        sevenz_min=$(( 10#${BASH_REMATCH[3]} ))
        if (( sevenz_maj < 23 || (sevenz_maj == 23 && sevenz_min < 1) )); then
            dep_errors+=("7z version ${BASH_REMATCH[2]}.${BASH_REMATCH[3]} detected; 7zip 23.01 or newer is required.")
        fi
    else
        dep_errors+=("Could not determine 7z version; 7zip 23.01 or newer is required.")
    fi
fi

if [[ "${#missing_deps[@]}" -gt 0 || "${#dep_errors[@]}" -gt 0 ]]; then
    if [[ "${#missing_deps[@]}" -gt 0 ]]; then
        if [[ "${#missing_deps[@]}" -eq 1 ]]; then
            echo "Error: The following required command was not found:"
        else
            echo "Error: The following required commands were not found:"
        fi
        for cmd in "${missing_deps[@]}"; do
            case "$cmd" in
                7z)  echo "  - 7z (package: 7zip)" ;;
                awk) echo "  - awk (package: gawk or mawk)" ;;
                *)   echo "  - $cmd" ;;
            esac
        done
    fi
    for dep_err in "${dep_errors[@]}"; do
        echo "Error: $dep_err"
    done
    echo "Please install or upgrade the required dependencies before launching the ps2_archive_cleanser.sh script."
    exit 1
fi

# Validate Creator's Note CLI input up front before touching the target directory
if [[ "$CLI_CREATOR_NOTE_SET" -eq 1 ]]; then
    for raw_note_arg in "${CLI_CREATOR_NOTE_RAW[@]}"; do
        add_cli_creator_note_line "$raw_note_arg"
    done
    finalize_creator_note_lines
elif [[ "$CLI_CREATOR_NOTE_FILE_SET" -eq 1 ]]; then
    if [[ ! -e "$CLI_CREATOR_NOTE_FILE" ]]; then
        echo "Error: Creator's Note file \"$CLI_CREATOR_NOTE_FILE\" does not exist."
        exit 1
    fi
    if [[ ! -f "$CLI_CREATOR_NOTE_FILE" ]]; then
        echo "Error: Creator's Note path \"$CLI_CREATOR_NOTE_FILE\" is not a regular file."
        exit 1
    fi
    if [[ ! -r "$CLI_CREATOR_NOTE_FILE" ]]; then
        echo "Error: Creator's Note file \"$CLI_CREATOR_NOTE_FILE\" is not readable (permission denied)."
        exit 1
    fi
    note_file_bytes=$(stat -L -c %s -- "$CLI_CREATOR_NOTE_FILE" 2>/dev/null || echo -1)
    if [[ ! "$note_file_bytes" =~ ^[0-9]+$ || "$note_file_bytes" -gt 4096 ]]; then
        echo "Error: Creator's Note file \"$CLI_CREATOR_NOTE_FILE\" exceeds the 4 KiB (4,096 bytes) size limit."
        exit 1
    fi
    note_file_line_num=0
    while IFS= read -r raw_note_line || [[ -n "$raw_note_line" ]]; do
        note_file_line_num=$((note_file_line_num + 1))
        if [[ "$note_file_line_num" -gt 15 ]]; then
            echo "Error: Creator's Note file \"$CLI_CREATOR_NOTE_FILE\" has more than 15 lines (maximum allowed is 15 lines)."
            exit 1
        fi
        note_rc=0
        validate_creator_note_line "$raw_note_line" || note_rc=$?
        if [[ "$note_rc" -eq 1 ]]; then
            echo "Error: Invalid characters in Creator's Note file \"$CLI_CREATOR_NOTE_FILE\" on line ${note_file_line_num}. Only printable ASCII characters (0x20-0x7E) and tabs are allowed."
            exit 1
        elif [[ "$note_rc" -eq 2 ]]; then
            echo "Error: Line ${note_file_line_num} of Creator's Note file \"$CLI_CREATOR_NOTE_FILE\" is ${VALIDATED_NOTE_LEN} columns wide after tab expansion (maximum allowed is 90 columns)."
            exit 1
        fi
        CREATOR_NOTE_LINES+=("$VALIDATED_NOTE_LINE")
    done < <(tr '\0' '\001' < "$CLI_CREATOR_NOTE_FILE")
    finalize_creator_note_lines
fi

# Validate custom CLI ISO 8601 timestamp up front before touching the filesystem
if [[ "$CLI_TIMESTAMP_MODE" == "custom" ]]; then
    ts_rc=0
    validate_iso_timestamp "$CLI_TIMESTAMP_RAW" || ts_rc=$?
    if [[ "$ts_rc" -eq 2 ]]; then
        echo "Error: Base timestamp cannot be older than 2014-01-01T00:00:00Z (2014-01-01 00:00:00 UTC)."
        exit 1
    elif [[ "$ts_rc" -ne 0 ]]; then
        echo "Error: Invalid ISO 8601 date/time or calendar value '$CLI_TIMESTAMP_RAW'. Please follow YYYY-MM-DDTHH:mm:ssZ or YYYY-MM-DDTHH:mm:ss±hh:mm (e.g. 2020-03-04T00:00:00Z or 2020-03-04T00:00:00+09:00) or 'first'."
        exit 1
    fi
    CLI_PARSED_EPOCH="$VALIDATED_EPOCH"
    CLI_CUSTOM_TZ="$VALIDATED_TZ"
fi

# Validate target directory path, resolve symlinks, reject '/', and check permissions
if [[ "$USE_TARGET_DIR" -eq 1 ]]; then
    if [[ ! -e "$CLI_TARGET_DIR" ]]; then
        echo "Error: Target directory \"$CLI_TARGET_DIR\" does not exist."
        exit 1
    fi
    if [[ ! -d "$CLI_TARGET_DIR" ]]; then
        echo "Error: Target path \"$CLI_TARGET_DIR\" is not a directory."
        exit 1
    fi
    if [[ ! -x "$CLI_TARGET_DIR" ]]; then
        echo "Error: Target directory \"$CLI_TARGET_DIR\" is not accessible (permission denied)."
        exit 1
    fi
    if [[ "$CLI_TARGET_DIR" == "-" ]]; then
        CLI_TARGET_DIR="./-"
    fi
    TARGET_DIR=$(cd -P -- "$CLI_TARGET_DIR" >/dev/null && pwd)
else
    TARGET_DIR=$(pwd -P)
fi

if [[ "$TARGET_DIR" == "/" ]]; then
    echo "Error: Refusing to use the filesystem root directory (\"/\") as the target directory."
    exit 1
fi

if [[ ! -r "$TARGET_DIR" || ! -w "$TARGET_DIR" || ! -x "$TARGET_DIR" ]]; then
    echo "Error: Target directory \"$TARGET_DIR\" is not readable and writable (permission denied)."
    exit 1
fi

target_fstype=$(stat -f -c %T -- "$TARGET_DIR" 2>/dev/null || true)
target_df_type=$({ df -P -T -- "$TARGET_DIR" | awk 'NR==2 {print $2}'; } 2>/dev/null || true)
if [[ "${target_fstype,,}" == "ramfs" || "${target_df_type,,}" == "ramfs" ]]; then
    TARGET_IS_RAMFS=1
fi
if [[ "${target_fstype,,}" == "tmpfs" || "${target_fstype,,}" == "ramfs" || \
      "${target_df_type,,}" == "tmpfs" || "${target_df_type,,}" == "ramfs" ]]; then
    TARGET_ON_RAMDISK=1
fi
target_dev_id=$(stat -L -c %d -- "$TARGET_DIR" 2>/dev/null || true)

# Validate --ramdisk-dir path, permissions, and tmpfs/ramfs filesystem backing up front
if [[ "$USE_RAMDISK" -eq 1 ]]; then
    if [[ ! -e "$RAMDISK_DIR" ]]; then
        echo "Error: Ramdisk directory \"$RAMDISK_DIR\" does not exist."
        exit 1
    fi
    if [[ ! -d "$RAMDISK_DIR" ]]; then
        echo "Error: Ramdisk path \"$RAMDISK_DIR\" is not a directory."
        exit 1
    fi
    if [[ ! -w "$RAMDISK_DIR" || ! -x "$RAMDISK_DIR" ]]; then
        echo "Error: Ramdisk directory \"$RAMDISK_DIR\" is not writable (permission denied)."
        exit 1
    fi
    if [[ "$RAMDISK_DIR" == "-" ]]; then
        RAMDISK_DIR="./-"
    fi
    RAMDISK_DIR=$(cd -P -- "$RAMDISK_DIR" >/dev/null && pwd)
    ramdisk_fstype=$(stat -f -c %T -- "$RAMDISK_DIR" 2>/dev/null || true)
    ramdisk_df_type=$({ df -P -T -- "$RAMDISK_DIR" | awk 'NR==2 {print $2}'; } 2>/dev/null || true)
    if [[ "${ramdisk_fstype,,}" == "ramfs" || "${ramdisk_df_type,,}" == "ramfs" ]]; then
        RAMDISK_IS_RAMFS=1
    fi
    if [[ "${ramdisk_fstype,,}" != "tmpfs" && "${ramdisk_fstype,,}" != "ramfs" && \
          "${ramdisk_df_type,,}" != "tmpfs" && "${ramdisk_df_type,,}" != "ramfs" ]]; then
        echo "Error: Directory \"$RAMDISK_DIR\" is not backed by a ramdisk (tmpfs or ramfs) filesystem (detected: ${ramdisk_fstype:-unknown})."
        exit 1
    fi
    ramdisk_dev_id=$(stat -L -c %d -- "$RAMDISK_DIR" 2>/dev/null || true)

    if [[ "$TARGET_ON_RAMDISK" -eq 1 ]]; then
        if [[ ( -n "$target_dev_id" && -n "$ramdisk_dev_id" && "$target_dev_id" == "$ramdisk_dev_id" ) || \
              "$TARGET_DIR" == "$RAMDISK_DIR" ]]; then
            SAME_RAMDISK_MOUNT=1
        fi
    fi
fi

echo ""
echo "ps2_archive_cleanser.sh (v2.7.2-2026-12-25 Copyright (c) 2026 zencatalyst) - Automates extracting, cleaning, recompressing, and multi-format timestamp alignment."
echo ""

# ==============================================================================
# Environment Configuration, Memory Budget & Early Notices
# ==============================================================================
GAMES_DIR="$TARGET_DIR/PS2-Games"
SKIPPED_DIR="$TARGET_DIR/Skipped-PS2-Game-Archives"
if [[ "$USE_RAMDISK" -eq 1 ]]; then
    EXTRACTED_ROOT_DIR="$RAMDISK_DIR/temporary-extracted-archives"
else
    EXTRACTED_ROOT_DIR="$TARGET_DIR/temporary-extracted-archives"
fi
PROCESSED_ROOT_DIR="$TARGET_DIR/temporary-processed-archives"

# Compute exact worst-case 7-Zip LZMA2 (-md=512m, -mx9, bt4) memory ceiling in KiB:
#   t2 = threads / 2 block coders; out_bufs = t2 + floor(t2 / 8) + 1
#   Fixed per coder = 5,125.5 MiB (5,248,512 KiB); per outBuf = 512.5 MiB (524,800 KiB)
lzma2_coders=$(( COMPRESSION_THREADS / 2 ))
lzma2_out_bufs=$(( lzma2_coders + (lzma2_coders / 8) + 1 ))
SEVENZ_RAM_KB=$(( lzma2_coders * 5248512 + lzma2_out_bufs * 524800 ))
# Static decompression memory budget passed to 7z x / 7z t (matches 7z a worst-case budget)
SEVENZ_MEMUSE_MIB=$(( SEVENZ_RAM_KB / 1024 ))

sevenz_ram_hundredths=$(( (SEVENZ_RAM_KB * 100 + 524288) / 1048576 ))
printf -v sevenz_ram_gib "%d.%02d" $(( sevenz_ram_hundredths / 100 )) $(( sevenz_ram_hundredths % 100 ))

# Extra RAM required by staging mode:
#   Disk target:         0 GiB extra free /  0 GiB extra total
#   Disk + --ramdisk:    8 GiB extra free /  8 GiB extra total (extracted files)
#   Ramdisk target:     16 GiB extra free / 24 GiB extra total (+8 GiB input already on tmpfs)
if [[ "$TARGET_ON_RAMDISK" -eq 1 ]]; then
    extra_free_kb=$(( 16 * 1048576 ))
    extra_total_kb=$(( 24 * 1048576 ))
    ram_mode_desc="with a ramdisk-backed target directory"
    ram_mode_short="for a ramdisk-backed target directory"
    ram_mode_free_desc="when the target directory is on a ramdisk"
elif [[ "$USE_RAMDISK" -eq 1 ]]; then
    extra_free_kb=$(( 8 * 1048576 ))
    extra_total_kb=$(( 8 * 1048576 ))
    ram_mode_desc="with --ramdisk-dir"
    ram_mode_short="for --ramdisk-dir"
    ram_mode_free_desc="with '--ramdisk-dir'"
else
    extra_free_kb=0
    extra_total_kb=0
    ram_mode_desc=""
    ram_mode_short=""
    ram_mode_free_desc=""
fi

# Read /proc/meminfo directly using pure Bash
mem_total_kb=0
mem_avail_kb=0
if [[ -f /proc/meminfo ]]; then
    while read -r key val _; do
        case "$key" in
            MemTotal:) mem_total_kb="$val" ;;
            MemAvailable:) mem_avail_kb="$val" ;;
        esac
        if [[ "$mem_total_kb" -gt 0 && "$mem_avail_kb" -gt 0 ]]; then
            break
        fi
    done < /proc/meminfo
fi

total_hundredths=$(( (mem_total_kb * 100 + 524288) / 1048576 ))
printf -v total_gib "%d.%02d" $(( total_hundredths / 100 )) $(( total_hundredths % 100 ))

gib_int=$(( mem_avail_kb / 1048576 ))
gib_dec=$(( (mem_avail_kb % 1048576) * 100 / 1048576 ))
printf -v avail_gib "%d.%02d" "$gib_int" "$gib_dec"

env_ram_hundredths=$(( (ENV_RAM_KB * 100 + 524288) / 1048576 ))
printf -v env_ram_gib "%d.%02d" $(( env_ram_hundredths / 100 )) $(( env_ram_hundredths % 100 ))

# Hard reject if user explicitly specifies --env-ram-usage >= detected usable RAM (MemTotal)
if [[ "$USE_ENV_RAM_USAGE" -eq 1 && "$mem_total_kb" -gt 0 && "$ENV_RAM_KB" -ge "$mem_total_kb" ]]; then
    echo "Error: Specified --env-ram-usage (${env_ram_gib} GiB) must be less than detected usable system RAM (${total_gib} GiB)."
    echo "Please specify an environment RAM usage below ${total_gib} GiB."
    exit 1
fi

# Free RAM floor = (7z worst-case RAM + extra staging RAM) - 1.00 GiB
MIN_FREE_RAM_KB=$(( SEVENZ_RAM_KB + extra_free_kb - 1048576 ))
min_free_hundredths=$(( (MIN_FREE_RAM_KB * 100 + 524288) / 1048576 ))
printf -v min_free_gib "%d.%02d" $(( min_free_hundredths / 100 )) $(( min_free_hundredths % 100 ))

# Minimum usable system RAM (MemTotal) = peak workload RAM + environment RAM (default: 3.00 GiB)
peak_total_ram_kb=$(( SEVENZ_RAM_KB + extra_total_kb ))
peak_total_hundredths=$(( (peak_total_ram_kb * 100 + 524288) / 1048576 ))
printf -v peak_total_gib "%d.%02d" $(( peak_total_hundredths / 100 )) $(( peak_total_hundredths % 100 ))

MIN_USABLE_RAM_KB=$(( peak_total_ram_kb + ENV_RAM_KB ))
min_usable_hundredths=$(( (MIN_USABLE_RAM_KB * 100 + 524288) / 1048576 ))
printf -v min_usable_gib "%d.%02d" $(( min_usable_hundredths / 100 )) $(( min_usable_hundredths % 100 ))

if [[ "$USE_TARGET_DIR" -eq 1 ]]; then
    echo "-> Target directory: \"$TARGET_DIR\""
fi
if [[ "$USE_RAMDISK" -eq 1 ]]; then
    echo "-> Ramdisk extraction staging enabled: \"$EXTRACTED_ROOT_DIR\""
fi
if [[ "$USE_COMPRESSION_THREADS" -eq 1 ]]; then
    echo "-> Compression threads: $COMPRESSION_THREADS (worst-case 7z RAM: ~${sevenz_ram_gib} GiB; decompression memory limit: ${SEVENZ_MEMUSE_MIB} MiB)"
fi
if [[ "$USE_ENV_RAM_USAGE" -eq 1 ]]; then
    echo "-> Environment RAM usage: ${env_ram_gib} GiB (required usable RAM: ${min_usable_gib} GiB)"
fi
if [[ "$COMPRESSION_THREADS" -gt 4 ]]; then
    echo "⚠️  WARNING: Using $COMPRESSION_THREADS compression threads increases worst-case 7z RAM usage to ~${sevenz_ram_gib} GiB (compared to ~11.51 GiB at the default 4 threads)."
fi

cpu_threads=$( (unset OMP_NUM_THREADS OMP_THREAD_LIMIT; nproc) 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || true )
if [[ "$COMPRESSION_THREADS" -gt 4 && "$cpu_threads" =~ ^[1-9][0-9]*$ && "$COMPRESSION_THREADS" -gt "$cpu_threads" ]]; then
    echo "⚠️  WARNING: Requested --compression-threads ($COMPRESSION_THREADS) exceeds detected CPU threads ($cpu_threads)."
    echo "Using more compression threads than available CPU threads allocates extra RAM (~${sevenz_ram_gib} GiB) without speeding up compression."
fi

if [[ "$TARGET_ON_RAMDISK" -eq 1 ]]; then
    if [[ "$USE_RAMDISK" -eq 1 ]]; then
        if [[ "$SAME_RAMDISK_MOUNT" -eq 1 ]]; then
            echo "⚠️  WARNING: Target directory (\"$TARGET_DIR\") and ramdisk directory (\"$RAMDISK_DIR\") are on the same ramdisk mount (tmpfs/ramfs)."
            echo "Using --ramdisk-dir when the target directory is already on the same tmpfs/ramfs provides no storage benefit."
        else
            echo "⚠️  WARNING: Target directory (\"$TARGET_DIR\") is already on a ramdisk (tmpfs/ramfs) while --ramdisk-dir is also enabled."
        fi
    else
        echo "⚠️  WARNING: Target directory (\"$TARGET_DIR\") is backed by a ramdisk (tmpfs/ramfs)."
    fi
    echo "Input, extracted, and newly created archives will all reside in RAM simultaneously (worst-case ~${peak_total_gib} GiB workload RAM for a single 8 GiB archive at $COMPRESSION_THREADS threads; at least ${min_usable_gib} GiB usable RAM + 8 GiB swap recommended with ${env_ram_gib} GiB env RAM)."
fi

# ==============================================================================
# Pre-flight System CPU, RAM & Disk Space Checks
# ==============================================================================
if [[ "$cpu_threads" =~ ^[1-9][0-9]*$ && "$cpu_threads" -lt 4 ]]; then
    echo "⚠️  WARNING: Detected CPU thread count is ${cpu_threads} (less than the recommended minimum of 4 threads)."
    echo "Running ps2_archive_cleanser.sh on a CPU with fewer than 4 threads causes LZMA2 compression threads to compete for CPU time and reduces performance."
    if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
        if [[ "$CLI_FORCE_WITH_RISKS" -eq 1 ]]; then
            echo "-> Non-interactive mode (--force-with-risks): Proceeding at user's risk..."
        else
            echo "Error: Non-interactive mode aborted due to low CPU thread count (< 4 threads). Pass '--force-with-risks' with '-y' to override."
            exit 1
        fi
    else
        if ask_yn "Do you want to proceed anyway? (y/N) [default: N]: " n; then
            echo "-> Proceeding at user's risk..."
        else
            echo "Operation aborted by user."
            exit 0
        fi
    fi
fi

if [[ "$mem_total_kb" -lt "$MIN_USABLE_RAM_KB" ]]; then
    echo "⚠️  WARNING: Usable system RAM detected (${total_gib} GiB) is less than the required ${min_usable_gib} GiB (current available RAM: ${avail_gib} GiB)."
    if [[ "$TARGET_ON_RAMDISK" -eq 1 ]]; then
        echo "Running ps2_archive_cleanser.sh ${ram_mode_desc} with ${COMPRESSION_THREADS} compression threads and ${env_ram_gib} GiB environment RAM on systems with less than ${min_usable_gib} GiB of usable RAM (+ 8 GiB swap) can lead to out-of-memory errors and system crashes."
    elif [[ -n "$ram_mode_desc" ]]; then
        echo "Running ps2_archive_cleanser.sh ${ram_mode_desc} with ${COMPRESSION_THREADS} compression threads and ${env_ram_gib} GiB environment RAM on systems with less than ${min_usable_gib} GiB of usable RAM can lead to out-of-memory errors and system crashes."
    else
        echo "Running ps2_archive_cleanser.sh with ${COMPRESSION_THREADS} compression threads and ${env_ram_gib} GiB environment RAM on systems with less than ${min_usable_gib} GiB of usable RAM can lead to out-of-memory errors and system crashes."
    fi
    if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
        if [[ "$CLI_FORCE_WITH_RISKS" -eq 1 ]]; then
            echo "-> Non-interactive mode (--force-with-risks): Proceeding at user's risk..."
        else
            if [[ -n "$ram_mode_short" ]]; then
                echo "Error: Non-interactive mode aborted due to low usable system RAM (< ${min_usable_gib} GiB ${ram_mode_short} at ${COMPRESSION_THREADS} threads with ${env_ram_gib} GiB env RAM). Pass '--force-with-risks' with '-y' to override."
            else
                echo "Error: Non-interactive mode aborted due to low usable system RAM (< ${min_usable_gib} GiB at ${COMPRESSION_THREADS} threads with ${env_ram_gib} GiB env RAM). Pass '--force-with-risks' with '-y' to override."
            fi
            exit 1
        fi
    else
        if ask_yn "Do you want to proceed anyway? (y/N) [default: N]: " n; then
            echo "-> Proceeding at user's risk..."
        else
            echo "Operation aborted by user."
            exit 0
        fi
    fi
else
    # Sufficient usable RAM: Ensure at least MIN_FREE_RAM_KB of available RAM
    if [[ "$mem_avail_kb" -lt "$MIN_FREE_RAM_KB" ]]; then
        if [[ -n "$ram_mode_free_desc" ]]; then
            echo "Error: At least ${min_free_gib} GiB of free RAM must be available to launch this script ${ram_mode_free_desc} with ${COMPRESSION_THREADS} compression threads."
        else
            echo "Error: At least ${min_free_gib} GiB of free RAM must be available to launch this script with ${COMPRESSION_THREADS} compression threads."
        fi
        echo "Current available RAM: ${avail_gib} GiB."
        echo "Please free up memory by closing apps."
        exit 1
    fi
fi

# Ensure at least 24 GiB (25,165,824 KiB) of free space in TARGET_DIR
THRESHOLD_24GIB_KB=25165824
disk_total_kb=""
disk_avail_kb=""
read -r disk_total_kb disk_avail_kb < <(df -P -k "$TARGET_DIR" 2>/dev/null | awk 'NR==2 {print $2, $4}' || true) || true
if [[ "$TARGET_IS_RAMFS" -eq 1 && "$disk_total_kb" == "0" && "$disk_avail_kb" == "0" && "$mem_avail_kb" -gt 0 ]]; then
    disk_avail_kb="$mem_avail_kb"
fi

if [[ "$disk_avail_kb" =~ ^[0-9]+$ && "$disk_avail_kb" -lt "$THRESHOLD_24GIB_KB" ]]; then
    disk_gib_int=$(( disk_avail_kb / 1048576 ))
    disk_gib_dec=$(( (disk_avail_kb % 1048576) * 100 / 1048576 ))
    printf -v avail_disk_gib "%d.%02d" "$disk_gib_int" "$disk_gib_dec"

    if [[ "$TARGET_ON_RAMDISK" -eq 1 ]]; then
        echo "⚠️  WARNING: Free ramdisk space in target directory \"$TARGET_DIR\" is ${avail_disk_gib} GiB (less than the recommended 24.00 GiB)."
    else
        echo "⚠️  WARNING: Free disk space in \"$TARGET_DIR\" is ${avail_disk_gib} GiB (less than the recommended 24.00 GiB)."
    fi
    echo "Extracting and recompressing large DVD-9 ISOs may fail if storage runs out."
    if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
        if [[ "$CLI_FORCE_WITH_RISKS" -eq 1 ]]; then
            echo "-> Non-interactive mode (--force-with-risks): Proceeding at user's risk..."
        else
            if [[ "$TARGET_ON_RAMDISK" -eq 1 ]]; then
                echo "Error: Non-interactive mode aborted due to low free ramdisk space in target directory (< 24.00 GiB). Pass '--force-with-risks' with '-y' to override."
            else
                echo "Error: Non-interactive mode aborted due to low free disk space (< 24.00 GiB). Pass '--force-with-risks' with '-y' to override."
            fi
            exit 1
        fi
    else
        if ask_yn "Do you want to proceed anyway? (y/N) [default: N]: " n; then
            echo "-> Proceeding at user's risk..."
        else
            echo "Operation aborted by user."
            exit 0
        fi
    fi
fi

# When --ramdisk-dir is active on a separate mount, ensure at least 8.50 GiB (8,912,896 KiB) of free space in RAMDISK_DIR
THRESHOLD_8_5GIB_KB=8912896
if [[ "$USE_RAMDISK" -eq 1 && "$SAME_RAMDISK_MOUNT" -eq 0 ]]; then
    ramdisk_total_kb=""
    ramdisk_avail_kb=""
    read -r ramdisk_total_kb ramdisk_avail_kb < <(df -P -k "$RAMDISK_DIR" 2>/dev/null | awk 'NR==2 {print $2, $4}' || true) || true
    if [[ "$RAMDISK_IS_RAMFS" -eq 1 && "$ramdisk_total_kb" == "0" && "$ramdisk_avail_kb" == "0" && "$mem_avail_kb" -gt 0 ]]; then
        ramdisk_avail_kb="$mem_avail_kb"
    fi
    if [[ "$ramdisk_avail_kb" =~ ^[0-9]+$ && "$ramdisk_avail_kb" -lt "$THRESHOLD_8_5GIB_KB" ]]; then
        ramdisk_gib_int=$(( ramdisk_avail_kb / 1048576 ))
        ramdisk_gib_dec=$(( (ramdisk_avail_kb % 1048576) * 100 / 1048576 ))
        printf -v avail_ramdisk_gib "%d.%02d" "$ramdisk_gib_int" "$ramdisk_gib_dec"

        echo "⚠️  WARNING: Free ramdisk space in \"$RAMDISK_DIR\" is ${avail_ramdisk_gib} GiB (less than the recommended 8.50 GiB)."
        echo "Extracting and recompressing large DVD-9 ISOs may fail if ramdisk runs out."
        if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
            if [[ "$CLI_FORCE_WITH_RISKS" -eq 1 ]]; then
                echo "-> Non-interactive mode (--force-with-risks): Proceeding at user's risk..."
            else
                echo "Error: Non-interactive mode aborted due to low free ramdisk space (< 8.50 GiB). Pass '--force-with-risks' with '-y' to override."
                exit 1
            fi
        else
            if ask_yn "Do you want to proceed anyway? (y/N) [default: N]: " n; then
                echo "-> Proceeding at user's risk..."
            else
                echo "Operation aborted by user."
                exit 0
            fi
        fi
    fi
fi

# ==============================================================================
# Helper Functions
# ==============================================================================
# Helper function to validate a Redump PlayStation 2 DAT header and print its version
get_redump_dat_version() {
    local dat_file="$1"
    awk '
        function get_tag(line, tag,    open_t, close_t, s, r, e) {
            open_t = "<" tag ">";
            close_t = "</" tag ">";
            s = index(line, open_t);
            if (s == 0) return "";
            r = substr(line, s + length(open_t));
            e = index(r, close_t);
            if (e == 0) return "";
            return substr(r, 1, e - 1);
        }
        BEGIN { in_hdr = 0; name = ""; ver = ""; }
        NR > 50 && !in_hdr { exit; }
        /<header>/ { in_hdr = 1; next; }
        /<\/header>/ {
            if (tolower(name) == "sony - playstation 2" && ver != "") {
                print ver;
            }
            exit;
        }
        in_hdr {
            sub(/\r$/, "");
            t = get_tag($0, "name");
            if (t != "") name = t;
            v = get_tag($0, "version");
            if (v != "") ver = v;
        }
    ' "$dat_file"
}

# Helper function to extract all <rom> entries for a given game name from the Redump DAT file
# Output format per line: rom_name \t size \t crc32_lower \t sha1_lower
get_redump_game_roms() {
    local dat_file="$1"
    local game_name="$2"

    TARGET_GAME="$game_name" awk '
        function unescape_xml(s) {
            gsub(/&quot;/, "\"", s);
            gsub(/&apos;/, "\x27", s);
            gsub(/&lt;/, "<", s);
            gsub(/&gt;/, ">", s);
            gsub(/&amp;/, "\\&", s);
            return s;
        }
        function get_attr(line, attr,    pat, start, rest, end_q, val) {
            pat = attr "=\"";
            start = index(line, pat);
            if (start == 0) return "";
            rest = substr(line, start + length(pat));
            end_q = index(rest, "\"");
            if (end_q == 0) return "";
            val = substr(rest, 1, end_q - 1);
            return unescape_xml(val);
        }
        BEGIN {
            target_game = ENVIRON["TARGET_GAME"];
            in_game = 0;
        }
        /<game[[:space:]]+/ {
            sub(/\r$/, "");
            if (get_attr($0, "name") == target_game) {
                in_game = 1;
            }
            next;
        }
        in_game && /<\/game>/ {
            exit;
        }
        in_game && /<rom[[:space:]]+/ {
            sub(/\r$/, "");
            rname = get_attr($0, "name");
            rsize = get_attr($0, "size");
            rcrc  = tolower(get_attr($0, "crc"));
            rsha1 = tolower(get_attr($0, "sha1"));
            if (rname != "") {
                printf "%s\t%s\t%s\t%s\n", rname, rsize, rcrc, rsha1;
            }
        }
    ' "$dat_file"
}

# Helper function to verify 7z -slt core game files against extracted Redump DAT <rom> lines (Filename + Size + CRC32)
verify_slt_against_dat_roms() {
    local slt_text="$1"
    local dat_roms="$2"

    DAT_ROMS="$dat_roms" awk '
        BEGIN {
            n_dat = split(ENVIRON["DAT_ROMS"], lines, "\n");
            dat_count = 0;
            for (i = 1; i <= n_dat; i++) {
                if (lines[i] == "") continue;
                split(lines[i], f, "\t");
                rname = f[1];
                dat_size[rname] = f[2];
                dat_crc[rname]  = tolower(f[3]);
                dat_valid[rname] = 1;
                dat_count++;
            }
            header_done = 0;
            curr_path = "";
            curr_size = "";
            curr_crc = "";
            curr_folder = 0;
            core_count = 0;
            mismatch = 0;
        }
        { sub(/\r$/, ""); }
        /^----------/ {
            header_done = 1;
            next;
        }
        header_done && /^Path = / {
            if (curr_path != "") {
                check_item(curr_path, curr_folder, curr_size, curr_crc);
            }
            curr_path = $0;
            sub(/^Path = /, "", curr_path);
            curr_size = "";
            curr_crc = "";
            curr_folder = 0;
        }
        header_done && /^Folder = / {
            val = $0;
            sub(/^Folder = /, "", val);
            if (val == "+") curr_folder = 1;
        }
        header_done && /^Size = / {
            curr_size = $0;
            sub(/^Size = /, "", curr_size);
        }
        header_done && /^CRC = / {
            val = $0;
            sub(/^CRC = /, "", val);
            curr_crc = tolower(val);
        }
        END {
            if (curr_path != "") {
                check_item(curr_path, curr_folder, curr_size, curr_crc);
            }
            if (mismatch > 0 || core_count != dat_count) {
                print "MISMATCH";
            } else {
                print "OK";
            }
        }
        function check_item(p, fold, sz, crc,    n, parts, ext) {
            if (fold == 1) return;
            ext = "";
            if (p ~ /\./) {
                n = split(p, parts, ".");
                ext = tolower(parts[n]);
            }
            if (ext == "iso" || ext == "bin" || ext == "cue") {
                core_count++;
                if (!(p in dat_valid)) {
                    mismatch++;
                    return;
                }
                if (sz != dat_size[p] || crc != dat_crc[p]) {
                    mismatch++;
                    return;
                }
                seen[p]++;
                if (seen[p] > 1) {
                    mismatch++;
                }
            }
        }
    ' <<< "$slt_text"
}

# Helper function to format an epoch timestamp using CUSTOM_TZ when active, or system local time otherwise
format_tz_date() {
    local epoch="$1"
    local fmt="$2"
    if [[ -n "$CUSTOM_TZ" ]]; then
        TZ="$CUSTOM_TZ" date -d "@$epoch" +"$fmt"
    else
        date -d "@$epoch" +"$fmt"
    fi
}

# Helper function to check memory usage using pure Bash and trigger guard if >= 99%
check_memory_safety() {
    local key val m_total=0 m_avail=0 seen_total=0 seen_avail=0
    if [[ -f /proc/meminfo ]]; then
        while read -r key val _; do
            case "$key" in
                MemTotal:)
                    m_total="$val"
                    seen_total=1
                    ;;
                MemAvailable:)
                    m_avail="$val"
                    seen_avail=1
                    ;;
            esac
            if [[ "$seen_total" -eq 1 && "$seen_avail" -eq 1 ]]; then
                break
            fi
        done < /proc/meminfo
    fi

    if [[ "$seen_total" -eq 1 && "$seen_avail" -eq 1 && "$m_total" -gt 0 ]]; then
        if (( m_avail * 100 <= m_total )); then
            return 1 # Memory limit exceeded (>= 99% used)
        fi
    fi
    return 0
}

# Helper function to flush pending writes and evict a file from the Linux page cache without root
drop_file_cache() {
    local target_file="$1"
    if [[ -f "$target_file" ]]; then
        sync -- "$target_file" 2>/dev/null || true
        dd if="$target_file" iflag=nocache count=0 status=none 2>/dev/null || true
    fi
}

# Helper function to compute a single selected file checksum via rhash (used for redundant .txt files in Step 3)
compute_file_hash() {
    local algo="$1"
    local file="$2"

    case "$algo" in
        "SHA-1")
            (rhash --sha1 --simple "$file" 2>/dev/null || true) | awk '{print $1}'
            ;;
        "SHA-512")
            (rhash --sha512 --simple "$file" 2>/dev/null || true) | awk '{print $1}'
            ;;
        "SHA3-512")
            (rhash --sha3-512 --simple "$file" 2>/dev/null || true) | awk '{print $1}'
            ;;
        *)
            echo ""
            ;;
    esac
}

# Helper function to compute all four checksums (CRC32, SHA-1, SHA-512, SHA3-512) in a single rhash pass
compute_all_hashes() {
    local file="$1"
    (rhash --crc32 --sha1 --sha512 --sha3-512 --bsd "$file" 2>/dev/null || true) | awk '
        {
            sub(/\r$/, "");
            lab = toupper($1);
            gsub(/-/, "", lab);
            if      (lab == "CRC32")   crc32 = $NF;
            else if (lab == "SHA1")    sha1 = $NF;
            else if (lab == "SHA512")  sha512 = $NF;
            else if (lab == "SHA3512") sha3_512 = $NF;
        }
        END {
            if (crc32 != "" && sha1 != "" && sha512 != "" && sha3_512 != "") {
                printf "%s\t%s\t%s\t%s\n", crc32, sha1, sha512, sha3_512;
            }
        }
    '
}

# Helper function to verify that an ISO image contains a root PlayStation 2 SYSTEM.CNF,
# a valid BOOT2 = cdrom0: entry, and that the target executable file actually exists inside the ISO
verify_ps2_iso() {
    local iso_path="$1"
    local iso_slt sys_cnf_path boot2_info boot2_raw boot2_norm matched_exec

    iso_slt=$(7z l -slt -spd -sccUTF-8 -- "$iso_path" 2>/dev/null || true)
    if [[ -z "$iso_slt" ]]; then
        return 1
    fi

    sys_cnf_path=$(awk '
        BEGIN { header_done = 0; }
        { sub(/\r$/, ""); }
        /^----------/ { header_done = 1; next; }
        header_done && /^Path = / {
            p = $0;
            sub(/^Path = /, "", p);
            lp = tolower(p);
            if (lp == "system.cnf" || lp == "system.cnf;1") {
                print p;
                exit;
            }
        }
    ' <<< "$iso_slt")

    if [[ -z "$sys_cnf_path" ]]; then
        return 1
    fi

    boot2_info=$( (7z e -so -r- -spd -- "$iso_path" "$sys_cnf_path" 2>/dev/null || true) | awk '
        {
            sub(/\r$/, "");
            if (match(tolower($0), /^[[:space:]]*boot2[[:space:]]*=[[:space:]]*cdrom0:/)) {
                eq_pos = index($0, "=");
                raw_val = substr($0, eq_pos + 1);
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", raw_val);

                norm = raw_val;
                sub(/^[Cc][Dd][Rr][Oo][Mm]0:[\/\\]*/, "", norm);
                sub(/[[:space:]].*$/, "", norm);
                sub(/;[0-9]+$/, "", norm);
                gsub(/\\/, "/", norm);
                gsub(/^\/+|\/+$/, "", norm);

                if (raw_val != "" && norm != "") {
                    print raw_val "\t" norm;
                    exit;
                }
            }
        }
    ')

    if [[ -z "$boot2_info" ]]; then
        return 1
    fi

    IFS=$'\t' read -r boot2_raw boot2_norm <<< "$boot2_info"

    # Verify that the executable referenced by BOOT2 actually exists as a non-empty file inside the ISO
    matched_exec=$(TARGET_EXEC="$boot2_norm" awk '
        BEGIN {
            target = tolower(ENVIRON["TARGET_EXEC"]);
            header_done = 0;
            found = 0;
            curr_path = "";
            curr_folder = 0;
            curr_size = 0;
        }
        { sub(/\r$/, ""); }
        /^----------/ {
            header_done = 1;
            next;
        }
        header_done && /^Path = / {
            if (curr_path != "") {
                check_item(curr_path, curr_folder, curr_size);
                if (found) exit;
            }
            curr_path = $0;
            sub(/^Path = /, "", curr_path);
            curr_folder = 0;
            curr_size = 0;
        }
        header_done && /^Folder = / {
            val = $0;
            sub(/^Folder = /, "", val);
            if (val == "+") curr_folder = 1;
        }
        header_done && /^Size = / {
            val = $0;
            sub(/^Size = /, "", val);
            curr_size = val + 0;
        }
        END {
            if (!found && curr_path != "") {
                check_item(curr_path, curr_folder, curr_size);
            }
        }
        function check_item(p, f, s,    np, clean_p) {
            if (f == 1 || s <= 0) return;
            clean_p = p;
            gsub(/\\/, "/", clean_p);
            gsub(/^\/+|\/+$/, "", clean_p);
            sub(/;[0-9]+$/, "", clean_p);
            np = tolower(clean_p);
            if (np == target) {
                print clean_p;
                found = 1;
            }
        }
    ' <<< "$iso_slt")

    if [[ -z "$matched_exec" ]]; then
        return 1
    fi

    printf '%s\t%s\n' "$matched_exec" "$boot2_raw"
    return 0
}

# Helper function to extract CRCs of non-txt files inside the archive, sorted by type priority (.iso/.bin, .cue, .jxl, .pdf) and natural track order
get_game_crcs() {
    local archive="$1"
    7z l -t7z -slt -p -spd -sccUTF-8 -- "$archive" | awk '
        BEGIN { header_done = 0; path = ""; }
        { sub(/\r$/, ""); }
        /^----------/ { header_done = 1; next; }
        header_done && /^Path = / {
            path = $0;
            sub(/^Path = /, "", path);
        }
        header_done && /^CRC = / {
            crc = $0;
            sub(/^CRC = /, "", crc);
            lp = tolower(path);
            if (lp !~ /\.txt$/ && crc != "") {
                if (lp ~ /\.(iso|bin)$/) prio = 1;
                else if (lp ~ /\.cue$/) prio = 2;
                else if (lp ~ /\.jxl$/) prio = 3;
                else if (lp ~ /\.pdf$/) prio = 4;
                else prio = 5;
                printf "%d\t%s\t%s \"%s\"\n", prio, path, crc, path;
            }
        }
    ' | sort -t$'\t' -k1,1n -k2,2V | cut -f3-
}

# Helper to format and print the Dolphin-style size comparison
report_savings() {
    local orig_bytes="$1"
    local new_bytes="$2"

    awk -v orig="$orig_bytes" -v new="$new_bytes" '
    function format_diff_size(b,    mib, unit) {
        if (b < 0) b = -b;
        mib = b / 1048576;
        if (mib >= 0.001) {
            return sprintf("%.3f MiB", mib);
        }
        unit = (b == 1) ? "Byte" : "Bytes";
        return sprintf("%d %s", b, unit);
    }
    function format_diff_pct(p,    d, s) {
        if (p < 0) p = -p;
        if (p == 0) return "0.000";
        d = 3;
        while (d < 15 && (p * (10 ^ d)) < 1) {
            d++;
        }
        s = sprintf("%." d "f", p);
        if (d > 3 && s ~ /^0\.0*10$/) {
            s = substr(s, 1, length(s) - 1);
        }
        return s;
    }
    BEGIN {
        diff = orig - new;
        abs_diff = (diff < 0) ? -diff : diff;
        pct = (orig > 0) ? (abs_diff / orig) * 100 : 0;

        printf "\n================== SIZE COMPARISON ==================\n"
        printf "Original Archive: %.2f MiB\n", orig / 1048576
        printf "Optimized Archive: %.2f MiB\n", new / 1048576
        if (diff > 0) {
            printf "Compression Result: Saved %s (%s%% smaller) ★\n", format_diff_size(abs_diff), format_diff_pct(pct)
        } else if (diff == 0) {
            printf "Compression Result: Identical size (0.000%% change)\n"
        } else {
            printf "Compression Result: Grew by %s (%s%% larger) ⚠\n", format_diff_size(abs_diff), format_diff_pct(pct)
        }
        printf "=====================================================\n\n"
    }'
}

# Helper to print a numbered, dynamically aligned multi-line archive listing
# (size indented +2 spaces beyond the filename start) and compute total size in bytes
ARCHIVE_LIST_TOTAL_BYTES=0
print_archive_list() {
    local count="$#"
    local num_width="${#count}"
    local size_indent=""
    local idx=0 f size_bytes
    local -a raw_sizes=() formatted_sizes=()

    ARCHIVE_LIST_TOTAL_BYTES=0
    if [[ "$count" -eq 0 ]]; then
        return 0
    fi

    printf -v size_indent '%*s' $((num_width + 6)) ""

    mapfile -t raw_sizes < <(printf '%s\0' "$@" | xargs -0 stat -c '%s' --)
    if [[ "${#raw_sizes[@]}" -ne "$count" ]]; then
        echo "Error: Failed to read file sizes for archive listing."
        exit 1
    fi

    # Same awk "%.2f" rounding as every other size in the script (totals, summaries), so the numbers agree on exact halves
    mapfile -t formatted_sizes < <(
        printf '%s\n' "${raw_sizes[@]}" | awk '{
            printf "%.2f MiB / %.2f GiB\n", $1 / 1048576, $1 / 1073741824
        }'
    )
    if [[ "${#formatted_sizes[@]}" -ne "$count" ]]; then
        echo "Error: Failed to format file sizes for archive listing."
        exit 1
    fi

    for f in "$@"; do
        size_bytes="${raw_sizes[idx]}"
        ARCHIVE_LIST_TOTAL_BYTES=$((ARCHIVE_LIST_TOTAL_BYTES + size_bytes))
        printf '  %*d. %s\n%s(%s)\n' \
            "$num_width" "$((idx + 1))" "${f##*/}" "$size_indent" "${formatted_sizes[idx]}"
        idx=$((idx + 1))
    done
}

# Helper to print the structured multi-line --validate-only closing report
# Mode: "normal" (post-summary) or "all-duplicates" (early exit when all archives are skipped)
print_validate_only_report() {
    local mode="${1:-normal}"
    local val_checked="archive layout, size/count caps"
    local val_not_checked=""
    local dup_count dup_lbl

    if [[ "$USE_REDUMP_DAT" -eq 1 ]]; then
        val_checked+=", Redump DAT verification"
    else
        val_not_checked="Redump DAT verification"
    fi

    if [[ "$mode" == "all-duplicates" ]]; then
        val_checked+=", environment guards and duplicate handling"
        if [[ -n "$val_not_checked" ]]; then
            val_not_checked+=", "
        fi
        val_not_checked+="base timestamp (no remaining archives), input archive integrity (all archives skipped)"
    elif [[ "$RUN_INPUT_TEST" -eq 1 ]]; then
        val_checked+=", environment guards, duplicate handling and input archive integrity (7z t)"
    else
        val_checked+=", environment guards and duplicate handling"
        if [[ -n "$val_not_checked" ]]; then
            val_not_checked+=", "
        fi
        val_not_checked+="input archive integrity (use --input-archives-test)"
    fi

    if [[ -n "$val_not_checked" ]]; then
        val_not_checked+=", "
    fi
    val_not_checked+="disc contents (SYSTEM.CNF/BOOT2), extraction and compression"

    if [[ "$mode" == "all-duplicates" ]]; then
        dup_count="${#skipped_duplicates[@]}"
        if [[ "$dup_count" -eq 1 ]]; then
            dup_lbl="archive"
        else
            dup_lbl="archives"
        fi
        echo "-> Validation only (--validate-only): ${dup_count} duplicate ${dup_lbl} would be moved to \"$SKIPPED_DIR\"."
        echo "   No remaining archives to process in \"$TARGET_DIR\"."
    else
        echo "-> Validation only (--validate-only):"
    fi
    echo "   Passed:      ${val_checked}."
    echo "   Not checked: ${val_not_checked}."
    echo "   No files were modified."
}

# Helper to parse the latest 7z -bsp1 progress percentage (0..100) from a log file
parse_7z_percent() {
    local log_file="$1"
    local pct=0 parsed_pct=""

    if [[ -f "$log_file" ]]; then
        parsed_pct=$(tail -c 1024 "$log_file" 2>/dev/null | tr '\b\r' '\n' | grep -oE '^ *[0-9]{1,3}%($| )' | tail -n 1 | tr -d ' %' || true)
        if [[ -n "$parsed_pct" ]]; then
            pct="$(( 10#$parsed_pct ))"
            if [[ "$pct" -gt 100 ]]; then
                pct=100
            fi
        fi
    fi

    printf '%d\n' "$pct"
}

# Helper to execute one 7z compression pass in the background with unified
# byte-weighted progress, unified elapsed timer, and 99% memory safety checks
run_compress_pass() {
    local pass_num="$1"
    local pass_total="$2"
    local pass_label="$3"
    local pass_bytes="$4"
    local err_msg="$5"
    shift 5

    local compress_pid pct overall_pct now elapsed

    : > "$compress_log"

    (
        cd -- "$ext_dir" && exec 7z a "$@" > "$compress_log" 2>&1
    ) &
    compress_pid=$!
    active_pid="$compress_pid"

    while kill -0 "$compress_pid" 2>/dev/null; do
        if ! check_memory_safety; then
            printf "\r\033[K"
            echo "-> CRITICAL ERROR: System memory reached 99% capacity!"
            echo "   Killing compression process to protect system stability."
            kill -9 "$compress_pid" 2>/dev/null || true
            wait "$compress_pid" 2>/dev/null || true
            active_pid=""
            fail_game
        fi
        pct=$(parse_7z_percent "$compress_log")
        if [[ "$total_compress_bytes" -gt 0 ]]; then
            overall_pct=$(( (completed_compress_bytes * 100 + pass_bytes * pct) / total_compress_bytes ))
        else
            overall_pct=0
        fi
        if [[ "$overall_pct" -gt 100 ]]; then
            overall_pct=100
        fi
        if [[ "$overall_pct" -lt "$last_overall_pct" ]]; then
            overall_pct="$last_overall_pct"
        else
            last_overall_pct="$overall_pct"
        fi
        now=$(date +%s)
        elapsed=$((now - compress_start))
        printf "\r   Progress: %3d%% | Elapsed time: %02dm %02ds  [Pass %d/%d: %s]\033[K" \
            "$overall_pct" $((elapsed / 60)) $((elapsed % 60)) "$pass_num" "$pass_total" "$pass_label"
        sleep 1
    done

    if ! wait "$compress_pid" 2>/dev/null; then
        active_pid=""
        local compress_err
        compress_err=$(extract_7z_error "$compress_log")
        rm -f "$compress_log"
        printf "\r\033[K"
        if [[ -n "$compress_err" ]]; then
            fail_game "${err_msg%.} ($compress_err)."
        else
            fail_game "$err_msg"
        fi
    fi
    active_pid=""

    completed_compress_bytes=$(( completed_compress_bytes + pass_bytes ))
    if [[ "$total_compress_bytes" -gt 0 ]]; then
        overall_pct=$(( (completed_compress_bytes * 100) / total_compress_bytes ))
        if [[ "$overall_pct" -gt 100 ]]; then
            overall_pct=100
        fi
        if [[ "$overall_pct" -gt "$last_overall_pct" ]]; then
            last_overall_pct="$overall_pct"
        fi
    fi
    now=$(date +%s)
    elapsed=$((now - compress_start))
    printf "\r   Progress: %3d%% | Elapsed time: %02dm %02ds  [Pass %d/%d: %s]\033[K" \
        "$last_overall_pct" $((elapsed / 60)) $((elapsed % 60)) "$pass_num" "$pass_total" "$pass_label"
}

# Helper to extract the first concise error reason from a 7z log file
extract_7z_error() {
    local log_file="$1"
    if [[ ! -f "$log_file" ]]; then
        return 0
    fi
    tr '\b\r' '\n' < "$log_file" 2>/dev/null | awk '
        BEGIN { err = ""; fallback = ""; sub_err = ""; }
        {
            line = $0;
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", line);
            gsub(/[[:space:]]+/, " ", line);
            if (line == "") next;
            if (err == "" && line ~ /^ERROR:[[:space:]]*/) {
                sub(/^ERROR:[[:space:]]*/, "", line);
                if (line != "") {
                    err = line;
                    exit;
                }
            }
            if (fallback == "" && tolower(line) ~ /(crc failed|data error|headers error|wrong password|unexpected end|cannot allocate|can\x27t allocate|unsupported method|can not open|unavailable data|corrupt)/) {
                fallback = line;
            }
            if (sub_err == "" && line ~ /^(Sub items )?Errors:[[:space:]]*[1-9]/) {
                sub_err = line;
            }
        }
        END {
            out = (err != "") ? err : ((fallback != "") ? fallback : sub_err);
            if (length(out) > 160) {
                out = substr(out, 1, 157) "...";
            }
            if (out != "") {
                print out;
            }
        }
    ' || true
}

# Helper to run '7z t' on a single archive in the background with live progress,
# elapsed timer, 99% memory safety checks, signal-safe active_pid tracking, and
# error reason extraction via a private temporary log directory in ${TMPDIR:-/tmp}
# Sets LAST_7Z_TEST_RC, LAST_7Z_TEST_DURATION, and LAST_7Z_TEST_ERR
LAST_7Z_TEST_RC=0
LAST_7Z_TEST_DURATION=0
LAST_7Z_TEST_ERR=""
run_7z_test() {
    local archive_path="$1"
    local test_log test_start test_end test_pid test_rc pct now elapsed

    if ! check_memory_safety; then
        echo "-> CRITICAL ERROR: System memory reached 99% capacity!"
        echo "   Aborting archive test to protect system stability."
        fail_game
    fi

    ensure_log_tmp_dir
    test_log="$LOG_TMP_DIR/test_progress.log"
    : > "$test_log"

    test_start=$(date +%s)
    7z t -t7z -p -spd -bsp1 -sccUTF-8 -mmemuse="${SEVENZ_MEMUSE_MIB}m" -- "$archive_path" > "$test_log" 2>&1 &
    test_pid=$!
    active_pid="$test_pid"

    while kill -0 "$test_pid" 2>/dev/null; do
        if ! check_memory_safety; then
            printf "\r\033[K"
            echo "-> CRITICAL ERROR: System memory reached 99% capacity!"
            echo "   Killing archive test process to protect system stability."
            kill -9 "$test_pid" 2>/dev/null || true
            wait "$test_pid" 2>/dev/null || true
            active_pid=""
            rm -f "$test_log"
            fail_game
        fi
        pct=$(parse_7z_percent "$test_log")
        now=$(date +%s)
        elapsed=$((now - test_start))
        printf "\r   Progress: %3d%% | Elapsed time: %02dm %02ds" "$pct" $((elapsed / 60)) $((elapsed % 60))
        sleep 1
    done

    test_rc=0
    wait "$test_pid" 2>/dev/null || test_rc=$?
    active_pid=""

    LAST_7Z_TEST_ERR=""
    if [[ "$test_rc" -ne 0 ]]; then
        LAST_7Z_TEST_ERR=$(extract_7z_error "$test_log")
    fi
    rm -f "$test_log"

    test_end=$(date +%s)
    LAST_7Z_TEST_DURATION=$((test_end - test_start))
    LAST_7Z_TEST_RC="$test_rc"
    printf "\r\033[K"
}

# ==============================================================================
# Archive Discovery & Scan
# ==============================================================================
echo ""
if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
    echo "-> Non-interactive mode (-y): Scanning for game archives in \"$TARGET_DIR\"..."
else
    if ! ask_yn "Do you want to scan for game archives in \"$TARGET_DIR\"? (y/N) [default: N]: " n; then
        echo "Operation aborted by user."
        exit 0
    fi
    echo ""
    echo "Scanning for game archives in \"$TARGET_DIR\"..."
fi

mapfile -d '' -t archive_files < <(find -H "$TARGET_DIR" -maxdepth 1 -type f -iname "*.7z" -print0 | sort -z -V)
total_files="${#archive_files[@]}"

mapfile -d '' -t symlink_7z_files < <(find -H "$TARGET_DIR" -maxdepth 1 -type l -iname "*.7z" -print0 | sort -z -V)
symlink_7z_count="${#symlink_7z_files[@]}"
if [[ "$symlink_7z_count" -gt 0 ]]; then
    if [[ "$symlink_7z_count" -eq 1 ]]; then
        echo "Notice: Ignored 1 symlinked .7z file in \"$TARGET_DIR\" (symlinks are skipped for safety)."
    else
        echo "Notice: Ignored $symlink_7z_count symlinked .7z files in \"$TARGET_DIR\" (symlinks are skipped for safety)."
    fi
fi

mapfile -d '' -t unsupported_archive_files < <(
    find -H "$TARGET_DIR" -maxdepth 1 \( -type f -o -type l \) \( \
        -iname "*.zip" -o -iname "*.rar" -o -iname "*.wim" -o \
        -iname "*.tar" -o -iname "*.gz" -o -iname "*.tgz" -o \
        -iname "*.bz2" -o -iname "*.tbz" -o -iname "*.tbz2" -o \
        -iname "*.xz" -o -iname "*.txz" -o -iname "*.zst" -o -iname "*.tzst" -o \
        -iname "*.lz" -o -iname "*.lz4" -o -iname "*.lzma" -o \
        -iname "*.lzh" -o -iname "*.lha" -o -iname "*.cab" -o -iname "*.arj" -o -iname "*.ace" -o \
        -iname "*.7z.[0-9][0-9][0-9]" -o -iname "*.zip.[0-9][0-9][0-9]" -o -iname "*.rar.[0-9][0-9][0-9]" -o \
        -iname "*.z[0-9][0-9]" -o -iname "*.r[0-9][0-9]" \
    \) -print0 | sort -z -V
)
unsupported_archive_count="${#unsupported_archive_files[@]}"
if [[ "$unsupported_archive_count" -gt 0 ]]; then
    if [[ "$unsupported_archive_count" -eq 1 ]]; then
        echo "Notice: Ignored 1 non-.7z or split archive file in \"$TARGET_DIR\" (only single-volume .7z archives are supported; convert other formats to .7z first, see README.md)."
    else
        echo "Notice: Ignored $unsupported_archive_count non-.7z or split archive files in \"$TARGET_DIR\" (only single-volume .7z archives are supported; convert other formats to .7z first, see README.md)."
    fi
fi

if [[ "$total_files" -eq 0 ]]; then
    echo "No .7z archives found in \"$TARGET_DIR\"."
    if [[ "$unsupported_archive_count" -gt 0 ]]; then
        echo "Convert non-.7z or split game archives to single-volume .7z archives first (see README.md for PeaZip Store-mode conversion steps)."
    fi
    exit 0
fi

echo "--------------------------------------------------"
echo "Archives found ($total_files):"

# List archives naturally sorted and calculate total size
print_archive_list "${archive_files[@]}"
total_scan_bytes="$ARCHIVE_LIST_TOTAL_BYTES"

awk -v bytes="$total_scan_bytes" 'BEGIN {
    printf "\nTotal Archive Size: %.2f GiB\n", bytes / 1073741824
}'
echo "--------------------------------------------------"

# Discover optional Redump PlayStation 2 DAT file in TARGET_DIR
USE_REDUMP_DAT=0
REDUMP_DAT_FILE=""
REDUMP_DAT_VERSION=""
valid_dat_count=0

while IFS= read -r -d '' candidate_dat; do
    candidate_ver=$(get_redump_dat_version "$candidate_dat")
    if [[ -n "$candidate_ver" ]]; then
        valid_dat_count=$((valid_dat_count + 1))
        if [[ -z "$REDUMP_DAT_VERSION" || "$candidate_ver" > "$REDUMP_DAT_VERSION" || "$candidate_ver" == "$REDUMP_DAT_VERSION" ]]; then
            REDUMP_DAT_FILE="$candidate_dat"
            REDUMP_DAT_VERSION="$candidate_ver"
        fi
    fi
done < <(find -H "$TARGET_DIR" -maxdepth 1 -type f -iname "*.dat" -print0 | sort -z -V)

if [[ -n "$REDUMP_DAT_FILE" ]]; then
    if [[ "$valid_dat_count" -gt 1 ]]; then
        echo "Notice: Multiple Redump PlayStation 2 \".dat\" files found in \"$TARGET_DIR\" ($valid_dat_count)."
        echo "        Selected latest DAT file: \"$(basename "$REDUMP_DAT_FILE")\"."
    fi
    echo "Found Redump DAT file: \"$(basename "$REDUMP_DAT_FILE")\" (Version: $REDUMP_DAT_VERSION)"
    if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
        if [[ "$CLI_REDUMP_MODE" == "disable" ]]; then
            USE_REDUMP_DAT=0
            echo "-> Non-interactive mode (--no-redump-verification): Redump DAT verification: Disabled"
        elif [[ "$CLI_REDUMP_MODE" == "enable" ]]; then
            USE_REDUMP_DAT=1
            echo "-> Non-interactive mode (--redump-verification): Redump DAT verification: Enabled (Version: $REDUMP_DAT_VERSION)"
        else
            USE_REDUMP_DAT=1
            echo "-> Non-interactive mode (-y): Redump DAT verification: Enabled (Version: $REDUMP_DAT_VERSION)"
        fi
    else
        if ask_yn "Do you want to verify game archives against this Redump DAT file? (Y/n) [default: Y]: " y; then
            USE_REDUMP_DAT=1
            echo "-> Redump DAT verification: Enabled (Version: $REDUMP_DAT_VERSION)"
        else
            USE_REDUMP_DAT=0
            echo "-> Redump DAT verification: Disabled"
        fi
    fi
else
    echo "⚠️  WARNING: No Redump \".dat\" file found in \"$TARGET_DIR\"."
    echo "Verifying game files against Redump.info database will not be possible."
    if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
        if [[ "$CLI_REDUMP_MODE" == "disable" ]]; then
            USE_REDUMP_DAT=0
            echo "-> Non-interactive mode (--no-redump-verification): Proceeding without Redump verification..."
        else
            echo "Error: Non-interactive mode aborted because no Redump \".dat\" file was found in \"$TARGET_DIR\"."
            echo "Place a valid Redump PlayStation 2 \".dat\" file in \"$TARGET_DIR\" or pass '--no-redump-verification' with '-y' to proceed without it."
            exit 1
        fi
    else
        if ask_yn "Do you want to proceed without Redump verification? (y/N) [default: N]: " n; then
            USE_REDUMP_DAT=0
            echo "-> Proceeding without Redump verification..."
        else
            echo "Operation aborted by user."
            exit 0
        fi
    fi
fi
echo ""

# Safety validation prompt before scanning directory structures
echo "To avoid unintended personal data loss, scanning directory structures of all $total_files archives is required to ensure all of them are game archives."
if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
    echo "-> Non-interactive mode (-y): Proceeding with directory structure scan..."
else
    if ! ask_yn "Do you want to proceed? (Y/n) [default: Y]: " y; then
        echo "Operation aborted by user."
        exit 0
    fi
fi

# Validate that the temporary staging root directories do not already exist before scanning archives
staging_collision=0
if [[ -e "$EXTRACTED_ROOT_DIR" || -L "$EXTRACTED_ROOT_DIR" ]]; then
    echo "Found an existing file or directory at \"$EXTRACTED_ROOT_DIR\" (possibly in use by another running instance or left over from a previous run)."
    echo "If no other instance is running, please remove or move \"$EXTRACTED_ROOT_DIR\" before relaunching this script."
    staging_collision=1
fi

if [[ -e "$PROCESSED_ROOT_DIR" || -L "$PROCESSED_ROOT_DIR" ]]; then
    echo "Found an existing file or directory at \"$PROCESSED_ROOT_DIR\" (possibly in use by another running instance or left over from a previous run)."
    echo "If no other instance is running, please remove or move \"$PROCESSED_ROOT_DIR\" before relaunching this script."
    staging_collision=1
fi

if [[ "$staging_collision" -eq 1 ]]; then
    echo "Aborting the process"
    exit 1
fi

# Reject invalid base names (.7z, ..7z, ...7z) and input archives differing only in .7z/.7Z extension case
declare -A seen_input_bases=()
for f in "${archive_files[@]}"; do
    fname=$(basename "$f")
    expected_base="${fname%.[7][zZ]}"
    if [[ -z "$expected_base" || "$expected_base" == "." || "$expected_base" == ".." ]]; then
        echo "Found an archive with an invalid base name (\"$fname\")."
        echo "Please remove or rename this archive before relaunching this script."
        echo "Aborting the process"
        exit 1
    fi
    if [[ -v seen_input_bases["$expected_base"] ]]; then
        echo "Found duplicate archive names differing only in extension case (\"${seen_input_bases["$expected_base"]}\" and \"$fname\")."
        echo "Please remove or rename one of the duplicate archives before relaunching this script."
        echo "Aborting the process"
        exit 1
    fi
    seen_input_bases["$expected_base"]="$fname"
done

# Validate each archive to ensure a flat root structure, valid game dump files,
# matching base filenames, and optional Redump pre-check
for f in "${archive_files[@]}"; do
    fname=$(basename "$f")
    expected_base="${fname%.[7][zZ]}"

    if ! archive_slt=$(7z l -t7z -slt -p -spd -sccUTF-8 -- "$f" 2>/dev/null); then
        echo "Found an archive named \"$fname\" that could not be read (corrupt, encrypted, or invalid .7z archive). Fix or remove the non-compliant archive before relaunching this script."
        echo "Aborting the process"
        exit 1
    fi
    archive_status=$(EXPECTED_BASE="$expected_base" awk '
        BEGIN {
            expected_base = ENVIRON["EXPECTED_BASE"];
            MAX_ARCHIVE_FILES = 200;          # Hard cap of 200 files in an input archive
            MAX_BIN_FILES = 99;               # Max 99 BIN tracks (Red Book CD-ROM ceiling)
            MAX_AUX_FILES = 99;               # Max 99 combined JXL/PDF extras (99 BIN + 1 CUE + 99 extras <= 199, reserving slot 200 for Verification.txt)
            MAX_ISO_BYTES = 8547991552;       # 8,152 MiB (DVD-9 ceiling)
            MAX_BIN_BYTES = 847249408;        # 808 MiB (80-min raw 2352-byte CD-ROM ceiling)
            MAX_AUX_BYTES = 41418752;         # 39.50 MiB (40,448 KiB combined JXL/PDF cap)
            MAX_ARCHIVE_BYTES = 8589934592;   # 8,192 MiB (8.00 GiB total uncompressed cap)

            header_done = 0;
            file_count = 0;
            iso_count = 0;
            bin_count = 0;
            cue_count = 0;
            aux_count = 0;
            invalid_ext = 0;
            has_subdir = 0;
            has_encrypted = 0;
            has_symlink = 0;
            name_mismatch = 0;
            invalid_size = 0;
            iso_bytes = 0;
            bin_total_bytes = 0;
            aux_total_bytes = 0;
            total_uncompressed_bytes = 0;

            curr_path = "";
            curr_folder = 0;
            curr_size = "";
        }

        { sub(/\r$/, ""); }

        /^----------/ {
            header_done = 1;
            next;
        }

        header_done && /^Path = / {
            if (curr_path != "") {
                process_item(curr_path, curr_folder, curr_size);
            }
            curr_path = $0;
            sub(/^Path = /, "", curr_path);
            curr_folder = 0;
            curr_size = "";
        }

        header_done && /^Folder = / {
            val = $0;
            sub(/^Folder = /, "", val);
            if (val == "+") {
                curr_folder = 1;
            }
        }

        header_done && /^Size = / {
            curr_size = $0;
            sub(/^Size = /, "", curr_size);
        }

        header_done && /^Encrypted = / {
            val = $0;
            sub(/^Encrypted = /, "", val);
            if (val == "+") {
                has_encrypted++;
            }
        }

        header_done && /^Symbolic Link = / {
            val = $0;
            sub(/^Symbolic Link = /, "", val);
            if (val != "") {
                has_symlink++;
            }
        }

        header_done && /^Attributes = / {
            val = $0;
            sub(/^Attributes = /, "", val);
            if (val ~ /(^|[[:space:]])l[-rwxstST][-rwxstST][-rwxstST][-rwxstST][-rwxstST][-rwxstST][-rwxstST][-rwxstST][-rwxstST]([[:space:]]|$)/) {
                has_symlink++;
            }
        }

        END {
            if (curr_path != "") {
                process_item(curr_path, curr_folder, curr_size);
            }

            if (has_encrypted > 0) {
                print "ENCRYPTED";
                exit;
            }

            if (has_symlink > 0) {
                print "HAS_SYMLINK";
                exit;
            }

            if (has_subdir > 0) {
                print "HAS_SUBDIR";
                exit;
            }

            if (file_count == 0) {
                print "EMPTY";
                exit;
            }

            if (invalid_ext > 0) {
                print "INVALID_EXT";
                exit;
            }

            if (!((iso_count == 1 && bin_count == 0 && cue_count == 0) || (iso_count == 0 && bin_count >= 1 && cue_count == 1))) {
                print "INVALID_DUMP";
                exit;
            }

            if (file_count > MAX_ARCHIVE_FILES) {
                print "TOO_MANY_FILES";
                exit;
            }

            if (bin_count > MAX_BIN_FILES) {
                print "TOO_MANY_BIN_FILES";
                exit;
            }

            if (aux_count > MAX_AUX_FILES) {
                print "TOO_MANY_AUX_FILES";
                exit;
            }

            if (bin_count == 1) {
                if (bin_bases[1] != expected_base) {
                    name_mismatch++;
                }
            } else if (bin_count > 1) {
                prefix = expected_base " (Track ";
                for (i = 1; i <= bin_count; i++) {
                    b = bin_bases[i];
                    if (index(b, prefix) != 1 || substr(b, length(b), 1) != ")") {
                        name_mismatch++;
                        continue;
                    }
                    t_str = substr(b, length(prefix) + 1, length(b) - length(prefix) - 1);
                    if (t_str !~ /^[0-9]+$/) {
                        name_mismatch++;
                        continue;
                    }
                    t_num = t_str + 0;
                    if (t_num < 1 || t_num > bin_count) {
                        name_mismatch++;
                        continue;
                    }
                    if (t_str != (t_num "") && !(bin_count >= 10 && t_str == sprintf("%02d", t_num))) {
                        name_mismatch++;
                        continue;
                    }
                    seen_track[t_num]++;
                }
                for (t = 1; t <= bin_count; t++) {
                    if (seen_track[t] != 1) {
                        name_mismatch++;
                    }
                }
            }

            if (name_mismatch > 0) {
                print "NAME_MISMATCH";
                exit;
            }

            if (invalid_size > 0) {
                print "INVALID_SIZE";
                exit;
            }

            if (iso_bytes > MAX_ISO_BYTES) {
                print "ISO_TOO_LARGE";
                exit;
            }

            if (bin_total_bytes > MAX_BIN_BYTES) {
                print "BIN_TOO_LARGE";
                exit;
            }

            if (aux_total_bytes > MAX_AUX_BYTES) {
                print "AUX_TOO_LARGE";
                exit;
            }

            if (total_uncompressed_bytes > MAX_ARCHIVE_BYTES) {
                print "ARCHIVE_TOO_LARGE";
                exit;
            }

            print "OK";
        }

        function process_item(p, f, sz_str,    n, ext_parts, ext, base_part, sz_num) {
            if (f == 1 || p ~ /[\/\\]/) {
                has_subdir++;
                return;
            }

            file_count++;

            if (sz_str !~ /^[0-9]+$/) {
                invalid_size++;
                sz_num = 0;
            } else {
                sz_num = sz_str + 0;
            }
            total_uncompressed_bytes += sz_num;

            ext = "";
            base_part = p;
            if (p ~ /\./) {
                n = split(p, ext_parts, ".");
                ext = tolower(ext_parts[n]);
                base_part = substr(p, 1, length(p) - length(ext) - 1);
            }

            if (ext == "iso") {
                iso_count++;
                if (base_part != expected_base) name_mismatch++;
                if (sz_num <= 0) invalid_size++;
                iso_bytes += sz_num;
            } else if (ext == "bin") {
                bin_count++;
                bin_bases[bin_count] = base_part;
                if (sz_num <= 0) invalid_size++;
                bin_total_bytes += sz_num;
            } else if (ext == "cue") {
                cue_count++;
                if (base_part != expected_base) name_mismatch++;
                if (sz_num <= 0) invalid_size++;
            } else if (ext == "jxl" || ext == "pdf") {
                # Allowed auxiliary media/documentation files (any name permitted at root)
                aux_count++;
                if (sz_num <= 0) invalid_size++;
                aux_total_bytes += sz_num;
            } else if (ext == "txt") {
                # Redundant text files (removed in Step 4; still counted in total file count and uncompressed caps)
            } else {
                invalid_ext++;
            }
        }
    ' <<< "$archive_slt")

    if [[ "$archive_status" == "ENCRYPTED" ]]; then
        echo "Found an archive named \"$fname\" that contains encrypted files (encrypted archives are not supported)."
        echo "Please decrypt or re-create \"$fname\" without a password before relaunching this script."
        echo "Aborting the process"
        exit 1
    elif [[ "$archive_status" == "HAS_SYMLINK" ]]; then
        echo "Found an archive named \"$fname\" that contains symbolic links (symlinks inside archives are not supported)."
        echo "Please replace any symbolic links inside \"$fname\" with regular files before relaunching this script."
        echo "Aborting the process"
        exit 1
    elif [[ "$archive_status" == "HAS_SUBDIR" ]]; then
        echo "Found an archive named \"$fname\" that contains subdirectories."
        echo "Please flatten the directory structure inside \"$fname\" so all files are at the root of the archive before relaunching this script."
        echo "Aborting the process"
        exit 1
    elif [[ "$archive_status" == "NAME_MISMATCH" ]]; then
        echo "Found an archive named \"$fname\" whose internal game file names do not match the archive name."
        echo "Please make the game file names inside \"$fname\" match \"$expected_base\" (or \"$expected_base (Track n).bin\" for multi-track CD games) before relaunching this script."
        echo "Aborting the process"
        exit 1
    elif [[ "$archive_status" == "TOO_MANY_FILES" ]]; then
        echo "Found an archive named \"$fname\" containing more than 200 files (maximum allowed in an input archive)."
        echo "Fix or remove the non-compliant archive before relaunching this script."
        echo "Aborting the process"
        exit 1
    elif [[ "$archive_status" == "TOO_MANY_BIN_FILES" ]]; then
        echo "Found an archive named \"$fname\" containing more than 99 BIN tracks (maximum allowed under the Red Book CD-ROM standard)."
        echo "Fix or remove the non-compliant archive before relaunching this script."
        echo "Aborting the process"
        exit 1
    elif [[ "$archive_status" == "TOO_MANY_AUX_FILES" ]]; then
        echo "Found an archive named \"$fname\" containing more than 99 combined JXL/PDF extra files (maximum allowed in an input archive)."
        echo "Fix or remove the non-compliant archive before relaunching this script."
        echo "Aborting the process"
        exit 1
    elif [[ "$archive_status" == "INVALID_SIZE" ]]; then
        echo "Found an archive named \"$fname\" containing an empty disc or extra file, or an unreadable internal file size."
        echo "Fix or remove the non-compliant archive before relaunching this script."
        echo "Aborting the process"
        exit 1
    elif [[ "$archive_status" == "ISO_TOO_LARGE" ]]; then
        echo "Found an archive named \"$fname\" containing an ISO image exceeding the 8,152 MiB DVD-9 limit."
        echo "Fix or remove the non-compliant archive before relaunching this script."
        echo "Aborting the process"
        exit 1
    elif [[ "$archive_status" == "BIN_TOO_LARGE" ]]; then
        echo "Found an archive named \"$fname\" whose combined BIN tracks exceed the 808 MiB CD-ROM limit."
        echo "Fix or remove the non-compliant archive before relaunching this script."
        echo "Aborting the process"
        exit 1
    elif [[ "$archive_status" == "AUX_TOO_LARGE" ]]; then
        echo "Found an archive named \"$fname\" whose combined JXL/PDF extra files exceed the 39.50 MiB (40,448 KiB) limit."
        echo "Fix or remove the non-compliant archive before relaunching this script."
        echo "Aborting the process"
        exit 1
    elif [[ "$archive_status" == "ARCHIVE_TOO_LARGE" ]]; then
        echo "Found an archive named \"$fname\" whose total uncompressed contents exceed the 8,192 MiB (8.00 GiB) limit."
        echo "Fix or remove the non-compliant archive before relaunching this script."
        echo "Aborting the process"
        exit 1
    elif [[ "$archive_status" != "OK" ]]; then
        echo "Found an archive named \"$fname\" that does not seem to be a game archive. Fix or remove the non-compliant archive before relaunching this script."
        echo "Aborting the process"
        exit 1
    fi

    # Stage 1 Pre-flight Redump check (Filename + Size + CRC32) without extracting the archive
    if [[ "$USE_REDUMP_DAT" -eq 1 ]]; then
        dat_roms=$(get_redump_game_roms "$REDUMP_DAT_FILE" "$expected_base")
        if [[ -z "$dat_roms" ]]; then
            echo "Found an archive named \"$fname\" that was not found in the Redump DAT file (\"$(basename "$REDUMP_DAT_FILE")\")."
            echo "Fix or remove the non-compliant archive before relaunching this script."
            echo "Aborting the process"
            exit 1
        fi

        redump_precheck=$(verify_slt_against_dat_roms "$archive_slt" "$dat_roms")
        if [[ "$redump_precheck" != "OK" ]]; then
            echo "Found an archive named \"$fname\" whose internal game files do not match the Redump DAT file (filename, size, or CRC32 mismatch)."
            echo "Fix or remove the non-compliant archive before relaunching this script."
            echo "Aborting the process"
            exit 1
        fi
    fi
done

if [[ "$USE_REDUMP_DAT" -eq 1 ]]; then
    echo "All $total_files archives are valid Redump game archives!"
else
    echo "All $total_files archives are game archives!"
fi

# Pre-flight overwrite check for archives that already exist in GAMES_DIR
duplicate_summary="None found"
skipped_duplicates=()
if [[ -d "$GAMES_DIR" ]]; then
    duplicate_archives=()
    for f in "${archive_files[@]}"; do
        fname=$(basename "$f")
        dup_base="${fname%.[7][zZ]}"
        if [[ -f "$GAMES_DIR/${dup_base}.7z" || -f "$GAMES_DIR/${dup_base}.7Z" ]]; then
            duplicate_archives+=("$f")
        fi
    done

    if [[ "${#duplicate_archives[@]}" -gt 0 ]]; then
        echo ""
        echo "--------------------------------------------------"
        echo "⚠️  WARNING: The following archives already exist in \"$GAMES_DIR\" (${#duplicate_archives[@]}):"
        print_archive_list "${duplicate_archives[@]}"
        echo "--------------------------------------------------"

        if [[ "${#duplicate_archives[@]}" -eq 1 ]]; then
            dup_word="archive"
        else
            dup_word="archives"
        fi

        dup_action="exit"
        if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
            if [[ "$CLI_OVERWRITE_MODE" == "overwrite" ]]; then
                if [[ "$VALIDATE_ONLY" -eq 1 ]]; then
                    echo "-> Non-interactive mode (--overwrite-existing): Existing archives in \"$GAMES_DIR\" would be overwritten..."
                else
                    echo "-> Non-interactive mode (--overwrite-existing): Overwriting existing archives in \"$GAMES_DIR\"..."
                fi
                dup_action="overwrite"
            elif [[ "$CLI_OVERWRITE_MODE" == "skip" ]]; then
                if [[ "$VALIDATE_ONLY" -eq 1 ]]; then
                    echo "-> Non-interactive mode (--skip-existing): Skipping existing archives (would be moved to \"$SKIPPED_DIR\")..."
                else
                    echo "-> Non-interactive mode (--skip-existing): Skipping existing archives (will be moved to \"$SKIPPED_DIR\")..."
                fi
                dup_action="skip"
            else
                if [[ "$VALIDATE_ONLY" -eq 1 ]]; then
                    echo "-> Non-interactive mode (-y): Skipping existing archives (would be moved to \"$SKIPPED_DIR\")..."
                else
                    echo "-> Non-interactive mode (-y): Skipping existing archives (will be moved to \"$SKIPPED_DIR\")..."
                fi
                dup_action="skip"
            fi
        else
            echo "Entering 'o' will reprocess these archives and overwrite the existing files in \"$GAMES_DIR\"."
            echo "Entering 's' will skip these archives and move them to \"$SKIPPED_DIR\" when the task launches."
            echo "Entering 'E' (or pressing Enter) will exit without modifying any files."
            while true; do
                read -r -p "Choose an action for existing archives: [o]verwrite / [s]kip / [E]xit [default: E]: " dup_reply || abort_on_eof
                case "${dup_reply,,}" in
                    o|overwrite)
                        dup_action="overwrite"
                        break
                        ;;
                    s|skip)
                        dup_action="skip"
                        break
                        ;;
                    ""|e|exit)
                        dup_action="exit"
                        break
                        ;;
                    *)
                        echo "Invalid response. Please enter 'o' (overwrite), 's' (skip), or 'e' (exit; or press Enter to exit)."
                        ;;
                esac
            done
        fi

        if [[ "$dup_action" == "exit" ]]; then
            echo "Operation aborted by user."
            exit 0
        elif [[ "$dup_action" == "overwrite" ]]; then
            duplicate_summary="Overwrite ${#duplicate_archives[@]} existing ${dup_word} in PS2-Games/"
            echo "-> Proceeding with all $total_files archives (existing files in \"$GAMES_DIR\" will be overwritten)."
            echo ""
        else
            if [[ ( -e "$SKIPPED_DIR" || -L "$SKIPPED_DIR" ) && ! -d "$SKIPPED_DIR" ]]; then
                echo "Error: Skipped archives path \"$SKIPPED_DIR\" already exists and is not a directory. Please remove or rename it before relaunching this script."
                exit 1
            fi

            declare -A is_dup_archive=()
            for dup_f in "${duplicate_archives[@]}"; do
                is_dup_archive["$dup_f"]=1
            done
            skipped_duplicates=("${duplicate_archives[@]}")

            remaining_archives=()
            for cand_f in "${archive_files[@]}"; do
                if [[ ! -v is_dup_archive["$cand_f"] ]]; then
                    remaining_archives+=("$cand_f")
                fi
            done
            if [[ "${#remaining_archives[@]}" -gt 0 ]]; then
                archive_files=("${remaining_archives[@]}")
            else
                archive_files=()
            fi
            total_files="${#archive_files[@]}"

            if [[ "$total_files" -eq 0 ]]; then
                echo ""
                if [[ "$VALIDATE_ONLY" -eq 1 ]]; then
                    print_validate_only_report "all-duplicates"
                    exit 0
                fi
                move_and_exit=0
                if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
                    echo "Move ${#skipped_duplicates[@]} duplicate ${dup_word} to \"Skipped-PS2-Game-Archives/\" and exit? (Y/n) [default: Y]: y"
                    echo "-> Non-interactive mode (-y): Moving ${#skipped_duplicates[@]} duplicate ${dup_word} to \"$SKIPPED_DIR\" and exiting..."
                    move_and_exit=1
                else
                    if ask_yn "Move ${#skipped_duplicates[@]} duplicate ${dup_word} to \"Skipped-PS2-Game-Archives/\" and exit? (Y/n) [default: Y]: " y; then
                        move_and_exit=1
                    fi
                fi

                if [[ "$move_and_exit" -eq 1 ]]; then
                    if [[ ! -d "$SKIPPED_DIR" ]]; then
                        mkdir -p "$SKIPPED_DIR"
                        echo "-> Created directory: \"$SKIPPED_DIR\""
                    fi
                    for dup_f in "${skipped_duplicates[@]}"; do
                        mv -f -- "$dup_f" "$SKIPPED_DIR/"
                    done
                    echo "-> Moved ${#skipped_duplicates[@]} duplicate ${dup_word} to \"$SKIPPED_DIR\"."
                    echo ""
                    echo "All duplicate archives have been moved to \"$SKIPPED_DIR\"."
                    echo "No remaining archives to process in \"$TARGET_DIR\"."
                    exit 0
                else
                    echo "Operation aborted by user."
                    exit 0
                fi
            fi

            duplicate_summary="Skip ${#skipped_duplicates[@]} existing ${dup_word} (will be moved to Skipped-PS2-Game-Archives/)"
            if [[ "$VALIDATE_ONLY" -eq 1 ]]; then
                echo "-> Marked ${#skipped_duplicates[@]} duplicate ${dup_word} (would be moved to \"$SKIPPED_DIR\" when the task launches)."
            else
                echo "-> Marked ${#skipped_duplicates[@]} duplicate ${dup_word} to be moved to \"$SKIPPED_DIR\" when the task launches."
            fi

            echo ""
            echo "--------------------------------------------------"
            echo "Remaining archives to process ($total_files):"
            print_archive_list "${archive_files[@]}"
            total_scan_bytes="$ARCHIVE_LIST_TOTAL_BYTES"

            awk -v bytes="$total_scan_bytes" 'BEGIN {
                printf "\nTotal Remaining Archive Size: %.2f GiB\n", bytes / 1073741824
            }'
            echo "--------------------------------------------------"
        fi
    fi
fi

# Interactive user confirmation prompt to continue working with validated archives
if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
    echo "-> Non-interactive mode (-y): Proceeding with validated archives..."
else
    if ! ask_yn "Do you want to keep working with these archives? (y/N) [default: N]: " n; then
        echo "Operation aborted by user."
        exit 0
    fi
fi

# ==============================================================================
# Output Directory Setup (deferred until launch confirmation)
# ==============================================================================
# Check if destination directory exists, prompt user if missing (actual mkdir runs after launch confirmation)
need_create_games_dir=0
if [[ ( -e "$GAMES_DIR" || -L "$GAMES_DIR" ) && ! -d "$GAMES_DIR" ]]; then
    echo "Error: Output path \"$GAMES_DIR\" already exists and is not a directory. Please remove or rename it before relaunching this script."
    exit 1
fi
if [[ ! -d "$GAMES_DIR" ]]; then
    echo ""
    echo "Notice: Output directory \"$GAMES_DIR\" does not exist."
    if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
        need_create_games_dir=1
        if [[ "$VALIDATE_ONLY" -eq 1 ]]; then
            echo "-> Non-interactive mode (-y): Directory \"$GAMES_DIR\" would be created when the task launches."
        else
            echo "-> Non-interactive mode (-y): Directory \"$GAMES_DIR\" will be created when the task launches."
        fi
    else
        if ask_yn "Would you like to create \"PS2-Games\" in \"$TARGET_DIR\" and continue? (y/N) [default: N]: " n; then
            need_create_games_dir=1
            echo "-> Directory \"$GAMES_DIR\" will be created when the task launches."
        else
            echo "Operation aborted by user."
            exit 0
        fi
    fi
fi

# ==============================================================================
# Base Archive Timestamp Confirmation
# ==============================================================================
CUSTOM_TZ=""

first_archive="${archive_files[0]:-}"
if [[ -n "$first_archive" && -f "$first_archive" ]]; then
    base_archive_epoch=$(stat -c %Y "$first_archive")
    first_archive_name=$(basename "$first_archive")
    first_archive_local=$(date -d "@$base_archive_epoch" +'%Y-%m-%d %H:%M:%S (UTC%:z)')
    first_archive_utc=$(date -u -d "@$base_archive_epoch" +'%Y-%m-%d %H:%M:%S UTC')
else
    base_archive_epoch=$(date +%s)
    first_archive_name="N/A"
    first_archive_local=$(date -d "@$base_archive_epoch" +'%Y-%m-%d %H:%M:%S (UTC%:z)')
    first_archive_utc=$(date -u -d "@$base_archive_epoch" +'%Y-%m-%d %H:%M:%S UTC')
fi

echo ""
echo "Modification timestamp of the first archive ($first_archive_name) is:"
echo "  $first_archive_local ($first_archive_utc)"

if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
    if [[ "$CLI_TIMESTAMP_MODE" == "first" ]]; then
        if [[ "$base_archive_epoch" -lt "$MIN_BASE_EPOCH" ]]; then
            echo "⚠️  WARNING: The first archive's timestamp ($first_archive_utc) is older than 2014-01-01 00:00:00 UTC."
            echo "Error: Cannot use '--timestamp first' when the first archive's timestamp is older than 2014-01-01T00:00:00Z."
            echo "Please specify a custom ISO 8601 timestamp on or after 2014-01-01T00:00:00Z via '--timestamp YYYY-MM-DDTHH:mm:ssZ' or '--timestamp YYYY-MM-DDTHH:mm:ss±hh:mm'."
            exit 1
        fi
        echo "-> Non-interactive mode (--timestamp first): Keeping first archive's timestamp as base."
    else
        base_archive_epoch="$CLI_PARSED_EPOCH"
        CUSTOM_TZ="$CLI_CUSTOM_TZ"
        custom_local=$(TZ="$CUSTOM_TZ" date -d "@$base_archive_epoch" +'%Y-%m-%d %H:%M:%S (UTC%:z)')
        custom_utc=$(date -u -d "@$base_archive_epoch" +'%Y-%m-%d %H:%M:%S UTC')
        echo "-> Non-interactive mode (--timestamp): Base timestamp set to: $custom_local ($custom_utc)"
    fi
else
    prompt_custom_ts=1
    if ! ask_yn "This timestamp will be used as a base to regularize the timestamps of the rest of the archives. Do you want to change the base timestamp? (Y/n) [default: Y]: " y; then
        if [[ "$base_archive_epoch" -lt "$MIN_BASE_EPOCH" ]]; then
            echo "⚠️  WARNING: The first archive's timestamp ($first_archive_utc) is older than 2014-01-01 00:00:00 UTC."
            echo "Please enter a base timestamp on or after 2014-01-01T00:00:00Z so archives are never older than the games inside them."
            prompt_custom_ts=1
        else
            echo "-> Keeping first archive's timestamp as base."
            prompt_custom_ts=0
        fi
    fi

    if [[ "$prompt_custom_ts" -eq 1 ]]; then
        while true; do
            read -r -p "Enter the date and time in the ISO 8601 format (YYYY-MM-DDTHH:mm:ssZ or ±hh:mm, e.g. 2020-03-04T00:00:00+09:00): " user_iso_ts || abort_on_eof
            ts_rc=0
            validate_iso_timestamp "$user_iso_ts" || ts_rc=$?
            if [[ "$ts_rc" -eq 0 ]]; then
                base_archive_epoch="$VALIDATED_EPOCH"
                CUSTOM_TZ="$VALIDATED_TZ"
                custom_local=$(TZ="$CUSTOM_TZ" date -d "@$base_archive_epoch" +'%Y-%m-%d %H:%M:%S (UTC%:z)')
                custom_utc=$(date -u -d "@$base_archive_epoch" +'%Y-%m-%d %H:%M:%S UTC')
                echo "-> Base timestamp set to: $custom_local ($custom_utc)"
                break
            elif [[ "$ts_rc" -eq 2 ]]; then
                echo "Error: Base timestamp cannot be older than 2014-01-01T00:00:00Z (2014-01-01 00:00:00 UTC)."
            else
                echo "Error: Invalid ISO 8601 date/time or calendar value. Please follow YYYY-MM-DDTHH:mm:ssZ or YYYY-MM-DDTHH:mm:ss±hh:mm (e.g. 2020-03-04T00:00:00Z or 2020-03-04T00:00:00+09:00)."
            fi
        done
    fi
fi

# ==============================================================================
# Processing Options
# ==============================================================================

# Prompt for hash calculation during extraction (Default: SHA-1)
echo ""
if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
    CHECKSUM_ALGO="$CLI_DISPLAY_HASH"
    if [[ "$CLI_DISPLAY_HASH_SET" -eq 1 ]]; then
        echo "-> Non-interactive mode (--display-hash): Hash calculation: Enabled ($CHECKSUM_ALGO)"
    else
        echo "-> Non-interactive mode (-y): Hash calculation: Enabled ($CHECKSUM_ALGO)"
    fi
else
    echo "Select a hash function to generate and view hash values for extracted files:"
    echo "  [1] SHA-1     (Default) (Legacy, low error detection reliability, super fast (use for comparing hashes against sources e.g. Redump))"
    echo "  [2] SHA-512   (Modern, high error detection reliability, fast (use for a balance of speed and reliability))"
    echo "  [3] SHA3-512  (Post-modern, top-tier error detection reliability, slow (use for ensuring maximum reliability))"
    while true; do
        read -r -p "Enter choice (1-3) [default: 1]: " checksum_choice || abort_on_eof
        case "$checksum_choice" in
            ""|1)
                CHECKSUM_ALGO="SHA-1"
                echo "-> Hash calculation: Enabled (SHA-1)"
                break
                ;;
            2)
                CHECKSUM_ALGO="SHA-512"
                echo "-> Hash calculation: Enabled (SHA-512)"
                break
                ;;
            3)
                CHECKSUM_ALGO="SHA3-512"
                echo "-> Hash calculation: Enabled (SHA3-512)"
                break
                ;;
            *)
                echo "Invalid choice. Please enter 1, 2, or 3 (or press Enter for default: 1)."
                ;;
        esac
    done
fi

# Prompt for optional 7z test on newly created (output) archives in Step 9 (Default: Yes)
echo ""
if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
    if [[ "$CLI_OUTPUT_TEST_MODE" == "disable" ]]; then
        RUN_OUTPUT_TEST=0
        echo "-> Non-interactive mode (--no-output-archives-test): Output archive test: Disabled"
    elif [[ "$CLI_OUTPUT_TEST_MODE" == "enable" ]]; then
        RUN_OUTPUT_TEST=1
        echo "-> Non-interactive mode (--output-archives-test): Output archive test: Enabled"
    else
        RUN_OUTPUT_TEST=1
        echo "-> Non-interactive mode (-y): Output archive test: Enabled"
    fi
else
    if ask_yn "Perform '7z t' on the new (output) archives? (Y/n) [default: Y]: " y; then
        RUN_OUTPUT_TEST=1
        echo "-> Output archive test: Enabled"
    else
        RUN_OUTPUT_TEST=0
        echo "-> Output archive test: Disabled"
    fi
fi

# Prompt for optional read-only 7z test on remaining input archives now (Default: No)
echo ""
RUN_INPUT_TEST=0
if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
    if [[ "$CLI_INPUT_TEST_MODE" == "enable" ]]; then
        RUN_INPUT_TEST=1
        echo "-> Non-interactive mode (--input-archives-test): Input archive test: Enabled"
    elif [[ "$CLI_INPUT_TEST_MODE" == "disable" ]]; then
        RUN_INPUT_TEST=0
        echo "-> Non-interactive mode (--no-input-archives-test): Input archive test: Disabled"
    else
        RUN_INPUT_TEST=0
        echo "-> Non-interactive mode (-y): Input archive test: Disabled"
    fi
else
    if [[ "$total_files" -eq 1 ]]; then
        input_arc_word="archive"
    else
        input_arc_word="archives"
    fi
    if [[ "${#skipped_duplicates[@]}" -gt 0 ]]; then
        input_arc_scope="remaining input"
    else
        input_arc_scope="input"
    fi
    if ask_yn "Run '7z t' on the $total_files ${input_arc_scope} ${input_arc_word} now (read-only; can take a long time for large libraries)? (y/N) [default: N]: " n; then
        RUN_INPUT_TEST=1
        echo "-> Input archive test: Enabled"
    else
        RUN_INPUT_TEST=0
        echo "-> Input archive test: Disabled"
    fi
fi

# Prompt for optional Creator's Note embedded in Verification.txt (Default: No)
echo ""
if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
    if [[ "$CLI_CREATOR_NOTE_SET" -eq 1 ]]; then
        if [[ "${#CREATOR_NOTE_LINES[@]}" -eq 0 ]]; then
            echo "-> Non-interactive mode (--creator-note): Creator's Note: None (empty after trimming blank lines)"
        elif [[ "${#CREATOR_NOTE_LINES[@]}" -eq 1 ]]; then
            echo "-> Non-interactive mode (--creator-note): Creator's Note: Enabled (1 line)"
        else
            echo "-> Non-interactive mode (--creator-note): Creator's Note: Enabled (${#CREATOR_NOTE_LINES[@]} lines)"
        fi
    elif [[ "$CLI_CREATOR_NOTE_FILE_SET" -eq 1 ]]; then
        if [[ "${#CREATOR_NOTE_LINES[@]}" -eq 0 ]]; then
            echo "-> Non-interactive mode (--creator-note-file): Creator's Note: None (empty after trimming blank lines)"
        elif [[ "${#CREATOR_NOTE_LINES[@]}" -eq 1 ]]; then
            echo "-> Non-interactive mode (--creator-note-file): Creator's Note: Enabled (1 line)"
        else
            echo "-> Non-interactive mode (--creator-note-file): Creator's Note: Enabled (${#CREATOR_NOTE_LINES[@]} lines)"
        fi
    else
        echo "-> Non-interactive mode (-y): Creator's Note: None"
    fi
else
    if ask_yn "Do you want to add a Creator's Note to Verification.txt? (y/N) [default: N]: " n; then
        echo "Enter up to 15 lines (max 90 printable ASCII characters per line; tabs expand to 4 spaces)."
        echo "Press Enter for a blank line, or type DONE on its own line to finish."
        CREATOR_NOTE_LINES=()
        note_line_num=1
        while [[ "$note_line_num" -le 15 ]]; do
            IFS= read -r -p "  Line ${note_line_num}/15 (or DONE): " note_input || abort_on_eof
            if [[ "$note_input" == "DONE" ]]; then
                break
            fi
            note_rc=0
            validate_creator_note_line "$note_input" || note_rc=$?
            if [[ "$note_rc" -eq 1 ]]; then
                echo "Invalid line: only printable ASCII characters (0x20-0x7E) and tabs are allowed. Please re-enter line ${note_line_num}."
                continue
            elif [[ "$note_rc" -eq 2 ]]; then
                echo "Invalid line: ${VALIDATED_NOTE_LEN} columns exceeds the 90-column limit (after tab expansion). Please re-enter line ${note_line_num}."
                continue
            fi
            CREATOR_NOTE_LINES+=("$VALIDATED_NOTE_LINE")
            note_line_num=$((note_line_num + 1))
        done
        finalize_creator_note_lines
        if [[ "${#CREATOR_NOTE_LINES[@]}" -eq 0 ]]; then
            echo "-> Creator's Note: None"
        elif [[ "${#CREATOR_NOTE_LINES[@]}" -eq 1 ]]; then
            echo "-> Creator's Note: Enabled (1 line)"
        else
            echo "-> Creator's Note: Enabled (${#CREATOR_NOTE_LINES[@]} lines)"
        fi
    else
        CREATOR_NOTE_LINES=()
        echo "-> Creator's Note: None"
    fi
fi

# Validate temporary log directory (${TMPDIR:-/tmp}) before running input tests or launching the batch
# (--validate-only without --input-archives-test never creates logs and does not require TMPDIR)
if [[ "$VALIDATE_ONLY" -eq 0 || "$RUN_INPUT_TEST" -eq 1 ]]; then
    validate_tmp_dir
fi

# Optional read-only input archive integrity test (tests all remaining archives before summarizing/launching)
recap_input_test="Not run"
if [[ "$RUN_INPUT_TEST" -eq 1 ]]; then
    ensure_log_tmp_dir
    echo ""
    echo "Testing input archives (7z t)..."
    input_test_start=$(date +%s)
    input_test_idx=0
    input_test_passed=0
    input_test_failed=()

    for test_arc in "${archive_files[@]}"; do
        input_test_idx=$((input_test_idx + 1))
        test_arc_name=$(basename "$test_arc")
        echo "-> Testing input archive [$input_test_idx/$total_files]: \"$test_arc_name\""

        run_7z_test "$test_arc"
        dd if="$test_arc" iflag=nocache count=0 status=none 2>/dev/null || true

        if [[ "$LAST_7Z_TEST_RC" -eq 0 ]]; then
            input_test_passed=$((input_test_passed + 1))
            printf -- "-> OK in %dm %ds\n" $((LAST_7Z_TEST_DURATION / 60)) $((LAST_7Z_TEST_DURATION % 60))
        else
            if [[ -n "$LAST_7Z_TEST_ERR" ]]; then
                test_fail_reason="$LAST_7Z_TEST_ERR"
            else
                test_fail_reason="7z t reported errors"
            fi
            input_test_failed+=("\"$test_arc_name\" ($test_fail_reason)")
            printf -- "-> FAILED in %dm %ds: \"%s\" (%s)\n" \
                $((LAST_7Z_TEST_DURATION / 60)) $((LAST_7Z_TEST_DURATION % 60)) "$test_arc_name" "$test_fail_reason"
        fi
    done

    input_test_end=$(date +%s)
    input_test_duration=$((input_test_end - input_test_start))
    input_test_min=$((input_test_duration / 60))
    input_test_sec=$((input_test_duration % 60))

    if [[ "${#input_test_failed[@]}" -gt 0 ]]; then
        echo ""
        echo "-> ERROR: Input archive test failed for ${#input_test_failed[@]} of $total_files archive(s) (finished in ${input_test_min}m ${input_test_sec}s):"
        for bad_arc in "${input_test_failed[@]}"; do
            echo "   - $bad_arc"
        done
        echo "No files were modified."
        exit 1
    fi

    echo "-> Input archive test finished in ${input_test_min}m ${input_test_sec}s: $input_test_passed passed, 0 failed."
    if [[ "$total_files" -eq 1 ]]; then
        recap_input_test="Passed (1 archive, ${input_test_min}m ${input_test_sec}s)"
    else
        recap_input_test="Passed ($total_files archives, ${input_test_min}m ${input_test_sec}s)"
    fi
fi
echo ""

# Pre-launch configuration summary (shown in both interactive and -y modes)
recap_size=$(awk -v b="$total_scan_bytes" 'BEGIN {
    if (b >= 1073741824) printf "%.2f GiB", b / 1073741824;
    else printf "%.2f MiB", b / 1048576;
}')
if [[ "$TARGET_ON_RAMDISK" -eq 1 ]]; then
    if [[ "$USE_RAMDISK" -eq 1 ]]; then
        if [[ "$SAME_RAMDISK_MOUNT" -eq 1 ]]; then
            recap_storage="Ramdisk target + --ramdisk-dir (same mount: \"$EXTRACTED_ROOT_DIR\")"
        else
            recap_storage="Ramdisk target + --ramdisk-dir (\"$EXTRACTED_ROOT_DIR\")"
        fi
    else
        recap_storage="Ramdisk-backed target (\"$TARGET_DIR\")"
    fi
elif [[ "$USE_RAMDISK" -eq 1 ]]; then
    recap_storage="Disk + --ramdisk-dir (\"$EXTRACTED_ROOT_DIR\")"
else
    recap_storage="Disk (\"$TARGET_DIR\")"
fi
if [[ "$extra_total_kb" -gt 0 ]]; then
    extra_total_hundredths=$(( (extra_total_kb * 100 + 524288) / 1048576 ))
    printf -v extra_total_gib "%d.%02d" $(( extra_total_hundredths / 100 )) $(( extra_total_hundredths % 100 ))
    if (( env_ram_hundredths + sevenz_ram_hundredths + extra_total_hundredths == min_usable_hundredths )); then
        ram_eq_op="="
    else
        ram_eq_op="~"
    fi
    recap_env_ram="${env_ram_gib} GiB (required usable RAM: ${env_ram_gib} + ${sevenz_ram_gib} + ${extra_total_gib} ${ram_eq_op} ${min_usable_gib} GiB)"
else
    if (( env_ram_hundredths + sevenz_ram_hundredths == min_usable_hundredths )); then
        ram_eq_op="="
    else
        ram_eq_op="~"
    fi
    recap_env_ram="${env_ram_gib} GiB (required usable RAM: ${env_ram_gib} + ${sevenz_ram_gib} ${ram_eq_op} ${min_usable_gib} GiB)"
fi
recap_base_local=$(format_tz_date "$base_archive_epoch" '%Y-%m-%d %H:%M:%S (UTC%:z)')
recap_base_utc=$(date -u -d "@$base_archive_epoch" +'%Y-%m-%d %H:%M:%S UTC')
if [[ "$USE_REDUMP_DAT" -eq 1 ]]; then
    recap_redump="Enabled (DAT version: $REDUMP_DAT_VERSION)"
else
    recap_redump="Disabled"
fi
if [[ "$RUN_OUTPUT_TEST" -eq 1 ]]; then
    recap_output_test="Enabled (7z t)"
else
    recap_output_test="Disabled"
fi
if [[ "${#CREATOR_NOTE_LINES[@]}" -eq 0 ]]; then
    recap_creator_note="None"
elif [[ "${#CREATOR_NOTE_LINES[@]}" -eq 1 ]]; then
    recap_creator_note="Custom (1 line)"
else
    recap_creator_note="Custom (${#CREATOR_NOTE_LINES[@]} lines)"
fi

echo "--------------------------------------------------"
echo "Run Configuration Summary:"
if [[ "$VALIDATE_ONLY" -eq 1 ]]; then
    echo "  - Mode:                Validation only (no files will be modified)"
fi
echo "  - Target directory:    \"$TARGET_DIR\""
echo "  - Archives to process: $total_files ($recap_size total)"
echo "  - Storage mode:        $recap_storage"
echo "  - Compression:         LZMA2 (-md=512m, -mmt=$COMPRESSION_THREADS; 7z RAM <= ${sevenz_ram_gib} GiB, -mmemuse=${SEVENZ_MEMUSE_MIB}m)"
echo "  - Environment RAM:     $recap_env_ram"
echo "  - Base timestamp:      $recap_base_local [$recap_base_utc]"
echo "  - Redump verification: $recap_redump"
echo "  - Duplicate handling:  $duplicate_summary"
echo "  - Display hash:        $CHECKSUM_ALGO"
echo "  - Output archive test: $recap_output_test"
echo "  - Input archive test:  $recap_input_test"
echo "  - Creator's note:      $recap_creator_note"
echo "--------------------------------------------------"
if [[ "${#CREATOR_NOTE_LINES[@]}" -gt 0 ]]; then
    echo ""
    echo "Creator's Note Preview (as written to Verification.txt):"
    print_creator_note_box
fi
echo ""

# Stop here without modifying any files when --validate-only is active
if [[ "$VALIDATE_ONLY" -eq 1 ]]; then
    print_validate_only_report "normal"
    exit 0
fi

# Final launch prompt
if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
    ensure_log_tmp_dir
    echo "-> Non-interactive mode (-y): Starting batch operation..."
else
    if ask_yn "Everything set. Do you want to launch the task? (Y/n) [default: Y]: " y; then
        ensure_log_tmp_dir
        echo "Starting batch operation..."
    else
        echo "Operation aborted by user."
        echo ""
        exit 0
    fi
fi
echo ""

# Execute deferred filesystem preparations now that launch is confirmed
if [[ "${#skipped_duplicates[@]}" -gt 0 ]]; then
    if [[ ( -e "$SKIPPED_DIR" || -L "$SKIPPED_DIR" ) && ! -d "$SKIPPED_DIR" ]]; then
        echo "Error: Skipped archives path \"$SKIPPED_DIR\" already exists and is not a directory. Please remove or rename it before relaunching this script."
        exit 1
    fi
    if [[ ! -d "$SKIPPED_DIR" ]]; then
        mkdir -p "$SKIPPED_DIR"
        echo "-> Created directory: \"$SKIPPED_DIR\""
    fi
    for dup_f in "${skipped_duplicates[@]}"; do
        mv -f -- "$dup_f" "$SKIPPED_DIR/"
    done
    if [[ "${#skipped_duplicates[@]}" -eq 1 ]]; then
        echo "-> Moved 1 duplicate archive to \"$SKIPPED_DIR\"."
    else
        echo "-> Moved ${#skipped_duplicates[@]} duplicate archives to \"$SKIPPED_DIR\"."
    fi
fi

if [[ "$need_create_games_dir" -eq 1 ]]; then
    if [[ ( -e "$GAMES_DIR" || -L "$GAMES_DIR" ) && ! -d "$GAMES_DIR" ]]; then
        echo "Error: Output path \"$GAMES_DIR\" already exists and is not a directory. Please remove or rename it before relaunching this script."
        exit 1
    fi
    if [[ ! -d "$GAMES_DIR" ]]; then
        mkdir -p "$GAMES_DIR"
        created_games_dir=1
        echo "-> Created directory: \"$GAMES_DIR\""
    fi
fi

# ==============================================================================
# Batch Execution Loop
# ==============================================================================
current_count=0
processed_count=0

# Track global metrics
script_start_time=$(date +%s)
total_orig_bytes=0
total_new_bytes=0

# Shared base options for 7z ultra-compression passes
SEVENZ_BASE_OPTS=(
    -t7z -m0=LZMA2 -mmf=bt4 -mmt="$COMPRESSION_THREADS" -mx9 -md=512m -mfb=256 -mmc=256 -mqs=on
    -spd -sccUTF-8 -bb0 -bse0 -bsp1 -snl -mtm=on -mtc=off -mta=off
)

# Create temporary staging root directories for extracted files and newly compressed archives
staging_collision=0
if [[ -e "$EXTRACTED_ROOT_DIR" || -L "$EXTRACTED_ROOT_DIR" ]]; then
    echo "-> ERROR: Staging directory \"$EXTRACTED_ROOT_DIR\" already exists! Refusing to overwrite or delete existing path."
    staging_collision=1
fi
if [[ -e "$PROCESSED_ROOT_DIR" || -L "$PROCESSED_ROOT_DIR" ]]; then
    echo "-> ERROR: Staging directory \"$PROCESSED_ROOT_DIR\" already exists! Refusing to overwrite or delete existing path."
    staging_collision=1
fi
if [[ "$staging_collision" -eq 1 ]]; then
    exit 1
fi
mkdir "$EXTRACTED_ROOT_DIR"
created_extracted_root=1
mkdir "$PROCESSED_ROOT_DIR"
created_processed_root=1

# Process files in natural alphabetical order from pre-validated array
for file in "${archive_files[@]}"; do
    current_count=$((current_count + 1))
    file_name=$(basename "$file")
    base_name="${file_name%.[7][zZ]}"
    ext_dir="$EXTRACTED_ROOT_DIR/$base_name"
    new_archive="$PROCESSED_ROOT_DIR/${base_name}.7z"

    # Calculate scheduled base timestamp for this archive (+1 minute for each sequential archive)
    archive_base_epoch=$((base_archive_epoch + (current_count - 1) * 60))

    echo "--------------------------------------------------"
    echo "1. [$current_count/$total_files] Processing: $base_name.7z"

    # Pre-flight memory check
    if ! check_memory_safety; then
        echo "-> ERROR: Critical low memory detected (>= 99% usage) before processing \"$base_name.7z\". Aborting script."
        exit 1
    fi

    # Build per-file original compression method mapping
    declare -A file_methods=()
    while IFS=$'\t' read -r rel_p file_m; do
        if [[ -n "$rel_p" && -n "$file_m" ]]; then
            file_methods["$rel_p"]="$file_m"
        fi
    done < <(7z l -t7z -slt -p -spd -sccUTF-8 -- "$file" | awk '
        BEGIN { header_done = 0; path = ""; method = ""; }
        { sub(/\r$/, ""); }
        /^----------/ { header_done = 1; next; }
        header_done && /^Path = / {
            if (path != "" && method != "") {
                print path "\t" method;
            }
            path = $0;
            sub(/^Path = /, "", path);
            method = "";
        }
        header_done && /^Method = / {
            method = $0;
            sub(/^Method = /, "", method);
        }
        END {
            if (path != "" && method != "") {
                print path "\t" method;
            }
        }
    ')

    # Measure original file size in bytes
    orig_size=$(stat -c %s "$file")

    # 2. Retrieve original game CRCs
    echo "2. Retrieving original game CRCs..."
    orig_crc=$(get_game_crcs "$file")
    if [[ -z "$orig_crc" ]]; then
        echo "Warning: No valid game files found in \"$base_name.7z\"."
        exit 1
    fi
    echo "-> Original game CRCs retrieved."

    # 3. Extract to a dedicated folder with live percentage, elapsed timer, and 99% memory check
    echo "3. Extracting..."
    if [[ -e "$ext_dir" ]]; then
        echo "-> ERROR: Staging path \"$ext_dir\" already exists! Refusing to overwrite or delete existing path."
        exit 1
    fi
    mkdir "$ext_dir"
    active_ext_dir="$ext_dir"
    ensure_log_tmp_dir
    extract_start=$(date +%s)
    extract_log="$LOG_TMP_DIR/extract_progress.log"
    : > "$extract_log"

    (
        cd -- "$ext_dir" && exec 7z x -t7z -p -spd -aos -bsp1 -sccUTF-8 -mmemuse="${SEVENZ_MEMUSE_MIB}m" -- "$file"
    ) > "$extract_log" 2>&1 &
    extract_pid=$!
    active_pid="$extract_pid"

    while kill -0 "$extract_pid" 2>/dev/null; do
        if ! check_memory_safety; then
            printf "\r\033[K"
            echo "-> CRITICAL ERROR: System memory reached 99% capacity!"
            echo "   Killing extraction process to protect system stability."
            kill -9 "$extract_pid" 2>/dev/null || true
            wait "$extract_pid" 2>/dev/null || true
            active_pid=""
            rm -f "$extract_log"
            fail_game
        fi
        pct=$(parse_7z_percent "$extract_log")
        now=$(date +%s)
        elapsed=$((now - extract_start))
        printf "\r   Progress: %3d%% | Elapsed time: %02dm %02ds" "$pct" $((elapsed / 60)) $((elapsed % 60))
        sleep 1
    done

    if ! wait "$extract_pid" 2>/dev/null; then
        active_pid=""
        extract_err=$(extract_7z_error "$extract_log")
        rm -f "$extract_log"
        printf "\r\033[K"
        if [[ -n "$extract_err" ]]; then
            fail_game "-> ERROR: Extraction failed for \"$base_name.7z\" ($extract_err)."
        else
            fail_game "-> ERROR: Extraction failed for \"$base_name.7z\" (corrupt archive or insufficient disk space)."
        fi
    fi
    active_pid=""
    rm -f "$extract_log"

    extract_end=$(date +%s)
    extract_duration=$((extract_end - extract_start))
    printf "\r\033[K"
    printf -- "-> Extraction finished in %dm %ds\n" $((extract_duration / 60)) $((extract_duration % 60))
    drop_file_cache "$file"

    # Pre-calculate hashes and gather file info for extracted files with a live elapsed timer before printing the list.
    # Surviving files are hashed once across all 4 algorithms and cached for Step 6; redundant .txt files are hashed with CHECKSUM_ALGO.
    echo "-> Computing hash values and fetching file info of the extracted files..."
    fetch_start=$(date +%s)
    (
        { set +x; } 2>/dev/null
        trap 'exit 0' TERM INT HUP
        while true; do
            now=$(date +%s)
            elapsed=$((now - fetch_start))
            printf "\r   Elapsed time: %02dm %02ds" $((elapsed / 60)) $((elapsed % 60))
            read -r -t 1 _ <> <(:) || true
        done
    ) &
    fetch_timer_pid=$!
    active_pid="$fetch_timer_pid"

    declare -A cached_crc32=()
    declare -A cached_sha1=()
    declare -A cached_sha512=()
    declare -A cached_sha3_512=()
    extracted_file_entries=()

    while IFS= read -r -d '' ext_file; do
        rel_path="${ext_file#"$ext_dir"/}"
        file_bytes=$(stat -c %s "$ext_file")

        method="Unknown"
        if [[ -v file_methods["$rel_path"] ]]; then
            method="${file_methods["$rel_path"]}"
        fi

        if [[ "${rel_path,,}" == *.txt ]]; then
            hash_val=$(compute_file_hash "$CHECKSUM_ALGO" "$ext_file")
            if [[ -z "$hash_val" ]]; then
                fail_game "-> ERROR: Failed to calculate $CHECKSUM_ALGO checksum via rhash for \"$rel_path\"!"
            fi
        else
            all_hashes=$(compute_all_hashes "$ext_file")
            if [[ -z "$all_hashes" ]]; then
                fail_game "-> ERROR: Failed to calculate checksums via rhash for \"$rel_path\"!"
            fi
            IFS=$'\t' read -r h_crc32 h_sha1 h_sha512 h_sha3_512 <<< "$all_hashes"
            cached_crc32["$rel_path"]="$h_crc32"
            cached_sha1["$rel_path"]="$h_sha1"
            cached_sha512["$rel_path"]="$h_sha512"
            cached_sha3_512["$rel_path"]="$h_sha3_512"

            case "$CHECKSUM_ALGO" in
                "SHA-512")  hash_val="$h_sha512" ;;
                "SHA3-512") hash_val="$h_sha3_512" ;;
                *)          hash_val="$h_sha1" ;;
            esac
        fi

        entry_text=$(awk -v tag="$CHECKSUM_ALGO" -v hash="$hash_val" -v name="$rel_path" -v bytes="$file_bytes" -v m="$method" '
        function format_ext_size(b,    mib, unit, s) {
            mib = b / 1048576;
            if (mib >= 0.001) {
                return sprintf("%9.3f MiB", mib);
            }
            unit = (b == 1) ? "Byte" : "Bytes";
            s = sprintf("%d %s", b, unit);
            return sprintf("%13s", s);
        }
        BEGIN {
            printf "   - %s\n", name
            printf "     [%s: %s]  (%s)  [Method: %s]", tag, hash, format_ext_size(bytes), m
        }')
        extracted_file_entries+=("$entry_text")
    done < <(
        find "$ext_dir" -type f \( -iname "*.iso" -o -iname "*.bin" \) -print0 | sort -z -V
        find "$ext_dir" -type f -iname "*.cue" -print0 | sort -z -V
        find "$ext_dir" -type f -iname "*.jxl" -print0 | sort -z -V
        find "$ext_dir" -type f -iname "*.pdf" -print0 | sort -z -V
        find "$ext_dir" -type f ! -iname "*.iso" ! -iname "*.bin" ! -iname "*.cue" ! -iname "*.jxl" ! -iname "*.pdf" -print0 | sort -z -V
    )

    kill -TERM "$fetch_timer_pid" 2>/dev/null || true
    wait "$fetch_timer_pid" 2>/dev/null || true
    active_pid=""

    fetch_end=$(date +%s)
    fetch_duration=$((fetch_end - fetch_start))
    printf "\r\033[K"
    printf -- "-> Fetching finished in %dm %ds\n" $((fetch_duration / 60)) $((fetch_duration % 60))

    echo "-> Extracted files:"
    for entry_line in "${extracted_file_entries[@]}"; do
        printf '%s\n' "$entry_line"
    done

    # 4. Removing redundant text files...
    echo "4. Removing redundant text files..."
    find "$ext_dir" -type f -iname "*.txt" -delete
    echo "-> Redundant text files removed."

    # 5. Verify PlayStation 2 disc structure, inspect internal mastering date, and establish paired timestamps
    echo "5. Verifying PlayStation 2 disc structure and inspecting internal mastering date..."

    iso_file=$(find "$ext_dir" -type f -iname "*.iso" -print -quit)
    bin_file=""
    IFS= read -r -d '' bin_file < <(find "$ext_dir" -type f -iname "*.bin" -print0 | sort -z -V) || true
    cue_file=$(find "$ext_dir" -type f -iname "*.cue" -print -quit)

    internal_date=""
    base_target_file=""
    ps2_boot_exec=""
    ps2_boot_raw=""

    if [[ -n "$iso_file" ]]; then
        iso_size=$(stat -c %s "$iso_file")
        if [[ "$iso_size" -le 0 || $((iso_size % 2048)) -ne 0 ]]; then
            fail_game "-> ERROR: \"$(basename "$iso_file")\" is not a valid ISO image (file size is not a multiple of 2048 bytes)!"
        fi

        if ! boot2_verified=$(verify_ps2_iso "$iso_file"); then
            fail_game "-> ERROR: \"$(basename "$iso_file")\" is not a valid PlayStation 2 game disc (missing root SYSTEM.CNF, BOOT2 = cdrom0: entry, or target boot executable)!"
        fi
        IFS=$'\t' read -r ps2_boot_exec ps2_boot_raw <<< "$boot2_verified"
        echo "-> Verified PlayStation 2 ISO image: $ps2_boot_exec (BOOT2 = $ps2_boot_raw)."

        # Standard DVD ISO layout parsing (in UTC)
        internal_date=$( (TZ=UTC 7z l -spd -sccUTF-8 -- "$iso_file" 2>/dev/null || true) | awk '/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ && $2 ~ /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9]$/ {print $1, $2}' | sort | tail -n 1)
        base_target_file="$iso_file"

    elif [[ -n "$bin_file" && -n "$cue_file" ]]; then
        echo "-> BIN/CUE layout detected. Validating CUE sheet and BIN sector alignment..."

        actual_bins=""
        while IFS= read -r -d '' bf; do
            bf_size=$(stat -c %s "$bf")
            if [[ "$bf_size" -le 0 || $((bf_size % 2352)) -ne 0 ]]; then
                fail_game "-> ERROR: \"$(basename "$bf")\" is not a valid raw CD-ROM BIN track (file size is not a multiple of 2352 bytes)!"
            fi
            if [[ -n "$actual_bins" ]]; then
                actual_bins+=$'\n'
            fi
            actual_bins+="$(basename "$bf")"
        done < <(find "$ext_dir" -type f -iname "*.bin" -print0 | sort -z -V)

        cue_bins=$(LC_ALL=C awk '
            NR == 1 { sub(/^\357\273\277/, ""); }
            {
                sub(/\r$/, "");
                if (match($0, /^[[:space:]]*[Ff][Ii][Ll][Ee][[:space:]]+/)) {
                    rest = substr($0, RSTART + RLENGTH);
                    if (substr(rest, 1, 1) == "\"") {
                        rest = substr(rest, 2);
                        q_end = index(rest, "\"");
                        if (q_end > 0) {
                            print substr(rest, 1, q_end - 1);
                        } else {
                            print "INVALID_CUE_LINE";
                        }
                    } else {
                        split(rest, parts, /[[:space:]]+/);
                        if (parts[1] != "") {
                            print parts[1];
                        } else {
                            print "INVALID_CUE_LINE";
                        }
                    }
                }
            }
        ' "$cue_file")

        if [[ -z "$cue_bins" || "$cue_bins" != "$actual_bins" ]]; then
            echo "-> ERROR: CUE sheet \"$(basename "$cue_file")\" internal FILE references do not match the extracted BIN file names!"
            echo "--- Expected BIN files ---"
            awk '{print "  \"" $0 "\""}' <<< "$actual_bins"
            echo "--- CUE FILE references ---"
            if [[ -n "$cue_bins" ]]; then
                awk '{print "  \"" $0 "\""}' <<< "$cue_bins"
            else
                echo "  (None found)"
            fi
            fail_game
        fi
        echo "-> CUE sheet FILE references and 2352-byte BIN sector alignment verified."
        echo "-> Generating temporary track mapping via bchunk..."

        track1_mode=$(LC_ALL=C awk '
            NR == 1 { sub(/^\357\273\277/, ""); }
            {
                sub(/\r$/, "");
                if (match(toupper($0), /^[[:space:]]*TRACK[[:space:]]+0*1[[:space:]]+[A-Z0-9\/]+/)) {
                    line = toupper($0);
                    sub(/^[[:space:]]*TRACK[[:space:]]+0*1[[:space:]]+/, "", line);
                    sub(/[[:space:]].*$/, "", line);
                    if (line != "") {
                        print line;
                        exit;
                    }
                }
            }
        ' "$cue_file")
        if [[ -z "$track1_mode" ]]; then
            track1_mode="MODE2/2352"
        fi

        # Run bchunk inside an isolated private subdirectory of $ext_dir using a dedicated single-track
        # CUE descriptor for Track 01 (../<bin> avoids option injection on leading '-' filenames and
        # prevents collisions with any user extra files in $ext_dir)
        bchunk_dir=$(mktemp -d "$ext_dir/.ps2_bchunk_XXXXXX")
        (
            cd -- "$bchunk_dir"
            {
                printf 'FILE "%s" BINARY\n' "$(basename "$bin_file")"
                printf '  TRACK 01 %s\n' "$track1_mode"
                printf '    INDEX 01 00:00:00\n'
            } > "scan.cue"
            bchunk "../$(basename "$bin_file")" "scan.cue" "scan" > /dev/null 2>&1 || true
        )

        # Locate the newly generated temporary data ISO (Track 01 first)
        temp_iso=""
        IFS= read -r -d '' temp_iso < <(find "$bchunk_dir" -type f -name "scan*.iso" -print0 | sort -z -V) || true

        if [[ -z "$temp_iso" ]] || ! boot2_verified=$(verify_ps2_iso "$temp_iso"); then
            rm -rf -- "$bchunk_dir"
            fail_game "-> ERROR: \"$(basename "$bin_file")\" is not a valid PlayStation 2 game disc (missing root SYSTEM.CNF, BOOT2 = cdrom0: entry, or target boot executable)!"
        fi
        IFS=$'\t' read -r ps2_boot_exec ps2_boot_raw <<< "$boot2_verified"
        echo "-> Verified PlayStation 2 BIN/CUE image: $ps2_boot_exec (BOOT2 = $ps2_boot_raw)."

        # Parse the timestamp out of the clean ISO structure (in UTC)
        internal_date=$( (TZ=UTC 7z l -spd -sccUTF-8 -- "$temp_iso" 2>/dev/null || true) | awk '/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ && $2 ~ /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9]$/ {print $1, $2}' | sort | tail -n 1)

        # Immediately purge the temporary bchunk directory so it isn't compressed
        rm -rf -- "$bchunk_dir"
        base_target_file="$bin_file"
    else
        fail_game "-> ERROR: No valid ISO or BIN/CUE disc image found in \"$ext_dir\"!"
    fi

    # Apply historical metadata timestamps in UTC if image mapping was successful
    if [[ -n "$base_target_file" ]]; then
        if [[ -n "$internal_date" ]] && parsed_master_epoch=$(date -u -d "$internal_date" +%s 2>/dev/null); then
            echo "-> Success: Found original game mastering timestamp: $internal_date UTC"
            base_epoch="$parsed_master_epoch"
        else
            echo "-> Note: Internal date unreadable. Defaulting to 2013-12-31 00:00:00 UTC."
            # 2013-12-31T00:00:00Z = 1388448000
            base_epoch=1388448000
        fi
        cue_epoch=$((base_epoch + 1))

        # Set core binary dumps (ISO/BIN) to historical master time in UTC, excluding auxiliary files
        find "$ext_dir" -type f ! -iname "*.cue" ! -iname "Verification.txt" ! -iname "*.jxl" ! -iname "*.pdf" -exec touch -d "@$base_epoch" {} +

        # Stagger the .cue descriptor sheets exactly 1 second behind
        find "$ext_dir" -type f -iname "*.cue" -exec touch -d "@$cue_epoch" {} +

        # Determine latest game file timestamp (.cue if present, otherwise .iso)
        if [[ -n "$cue_file" ]]; then
            latest_game_epoch="$cue_epoch"
        else
            latest_game_epoch="$base_epoch"
        fi

        # Exception guard: If the game was mastered more recently than (or at) the scheduled archive base time,
        # anchor this archive's base time to the latest game file so Verification.txt and the .7z archive are never older than the game
        if [[ "$latest_game_epoch" -ge "$archive_base_epoch" ]]; then
            archive_base_epoch="$latest_game_epoch"
            override_fmt=$(format_tz_date "$archive_base_epoch" "%Y-%m-%d %H:%M:%S (UTC%:z)")
            echo "-> Note: Game mastering timestamp is newer than scheduled base time. Advancing base time for this archive to $override_fmt."
        fi
    fi

    verif_epoch=$((archive_base_epoch + 1))
    verif_local_date=$(format_tz_date "$verif_epoch" '%Y-%m-%d %H:%M:%S (UTC%:z)')
    verif_utc_date=$(date -u -d "@$verif_epoch" +'%Y-%m-%d %H:%M:%S UTC')

    # 6. Creating Verification.txt file...
    echo "6. Creating Verification.txt file..."
    verif_file="$ext_dir/Verification.txt"

    # Assemble checksums for game image components from the Step 3 cache
    # Core disc image files (.iso, .bin, .cue) are sorted first to appear at the top of Verification.txt
    file_blocks=()
    ordered_gfiles=()
    core_game_relfiles=()

    while IFS= read -r -d '' gfile; do
        ordered_gfiles+=("$gfile")
        core_game_relfiles+=("${gfile#"$ext_dir"/}")
    done < <(find "$ext_dir" -type f ! -iname "Verification.txt" \( -iname "*.iso" -o -iname "*.bin" \) -print0 | sort -z -V)

    while IFS= read -r -d '' gfile; do
        ordered_gfiles+=("$gfile")
        core_game_relfiles+=("${gfile#"$ext_dir"/}")
    done < <(find "$ext_dir" -type f ! -iname "Verification.txt" -iname "*.cue" -print0 | sort -z -V)

    while IFS= read -r -d '' gfile; do
        ordered_gfiles+=("$gfile")
    done < <(
        find "$ext_dir" -type f ! -iname "Verification.txt" -iname "*.jxl" -print0 | sort -z -V
        find "$ext_dir" -type f ! -iname "Verification.txt" -iname "*.pdf" -print0 | sort -z -V
        find "$ext_dir" -type f ! -iname "Verification.txt" ! -iname "*.iso" ! -iname "*.bin" ! -iname "*.cue" ! -iname "*.jxl" ! -iname "*.pdf" -print0 | sort -z -V
    )

    declare -A dat_rom_size=()
    declare -A dat_rom_sha1=()
    dat_rom_total=0

    if [[ "$USE_REDUMP_DAT" -eq 1 ]]; then
        while IFS=$'\t' read -r r_name r_size _ r_sha1; do
            if [[ -n "$r_name" ]]; then
                dat_rom_size["$r_name"]="$r_size"
                dat_rom_sha1["$r_name"]="${r_sha1,,}"
                dat_rom_total=$((dat_rom_total + 1))
            fi
        done < <(get_redump_game_roms "$REDUMP_DAT_FILE" "$base_name")

        if [[ "$dat_rom_total" -eq 0 || "${#core_game_relfiles[@]}" -ne "$dat_rom_total" ]]; then
            fail_game "-> ERROR: Redump verification failed for \"$base_name.7z\" (game entry or track count mismatch against Redump DAT)!"
        fi
    fi

    for gfile in "${ordered_gfiles[@]}"; do
        rel_gpath="${gfile#"$ext_dir"/}"
        rel_gname=$(basename "$gfile")

        if [[ -v cached_crc32["$rel_gpath"] && -v cached_sha1["$rel_gpath"] && -v cached_sha512["$rel_gpath"] && -v cached_sha3_512["$rel_gpath"] ]]; then
            c_crc32="${cached_crc32["$rel_gpath"]}"
            c_sha1="${cached_sha1["$rel_gpath"]}"
            c_sha512="${cached_sha512["$rel_gpath"]}"
            c_sha3_512="${cached_sha3_512["$rel_gpath"]}"
        else
            parsed_hashes=$(compute_all_hashes "$gfile")
            if [[ -z "$parsed_hashes" ]]; then
                fail_game "-> ERROR: Failed to calculate checksums via rhash for \"$rel_gname\"!"
            fi
            IFS=$'\t' read -r c_crc32 c_sha1 c_sha512 c_sha3_512 <<< "$parsed_hashes"
        fi

        if [[ "$USE_REDUMP_DAT" -eq 1 ]]; then
            case "${rel_gname,,}" in
                *.iso|*.bin|*.cue)
                    gfile_size=$(stat -c %s "$gfile")
                    if [[ ! -v dat_rom_size["$rel_gname"] ]] || \
                       [[ "$gfile_size" != "${dat_rom_size["$rel_gname"]}" ]] || \
                       [[ "${c_sha1,,}" != "${dat_rom_sha1["$rel_gname"]}" ]]; then
                        fail_game "-> ERROR: Redump verification failed for \"$rel_gname\" in \"$base_name.7z\" (filename, size, or SHA-1 mismatch against Redump DAT)!"
                    fi
                    ;;
            esac
        fi

        file_blocks+=("$rel_gname" "$c_crc32" "$c_sha1" "$c_sha512" "$c_sha3_512")
    done

    if [[ "$USE_REDUMP_DAT" -eq 1 ]]; then
        echo "-> Verified game files against Redump DAT (Version: $REDUMP_DAT_VERSION)."
        redump_status_line="This PlayStation 2 software is verified by Redump (DAT version: $REDUMP_DAT_VERSION)."
    else
        redump_status_line="Redump verification was not performed for this archive."
    fi

    # Build ASCII table border string
    table_border="+------------+$(printf '%.0s-' {1..130})+"

    {
        echo ""
        echo "This archive was created using ps2_archive_cleanser.sh (v2.7.2-2026-12-25) Copyright (c) 2026 zencatalyst."
        echo ""
        print_creator_note_box
        echo ""
        echo "$redump_status_line"
        echo ""
        echo ""
        echo "Archive: \"${base_name}.7z\""
        echo "BOOT2:   ${ps2_boot_exec} (${ps2_boot_raw})"
        echo ""

        num_blocks=$((${#file_blocks[@]} / 5))
        for (( i=0; i<num_blocks; i++ )); do
            if [[ "$i" -gt 0 ]]; then
                echo ""
            fi
            idx=$((i * 5))
            echo "$((i + 1)). \"${file_blocks[idx]}\""
            echo "$table_border"
            printf "| %-10s | %-128s |\n" "Algorithm" "Value"
            echo "$table_border"
            printf "| %-10s | %-128s |\n" "CRC32"    "${file_blocks[idx+1]}"
            printf "| %-10s | %-128s |\n" "SHA-1"    "${file_blocks[idx+2]}"
            printf "| %-10s | %-128s |\n" "SHA-512"  "${file_blocks[idx+3]}"
            printf "| %-10s | %-128s |\n" "SHA3-512" "${file_blocks[idx+4]}"
            echo "$table_border"
        done

        echo ""
        echo ""
        echo "Date:       $verif_local_date"
        echo "Date (UTC): $verif_utc_date"
    } > "$verif_file"

    verif_size=$(stat -c %s "$verif_file")
    if [[ "$verif_size" -gt 524288 ]]; then
        fail_game "-> ERROR: Generated Verification.txt for \"$base_name.7z\" is $verif_size bytes, exceeding the 512 KiB (524,288 bytes) limit."
    fi

    echo "-> Verification.txt created."

    # 7. Stamping auxiliary files (Verification.txt, JXL, PDF)...
    echo "7. Stamping auxiliary files (Verification.txt, JXL, PDF)..."

    # Stamp Verification.txt exactly 1s after archive base time
    touch -d "@$verif_epoch" "$verif_file"
    curr_aux_epoch=$verif_epoch

    v_fmt=$(format_tz_date "$verif_epoch" "%Y-%m-%d %H:%M:%S (UTC%:z)")
    echo "   - Verification.txt: $v_fmt"

    # Stamp all JXL files together 1 second after Verification.txt (if any exist)
    mapfile -d '' -t jxl_stamp_files < <(find "$ext_dir" -type f -iname "*.jxl" -print0 | sort -z -V)
    if [[ "${#jxl_stamp_files[@]}" -gt 0 ]]; then
        curr_aux_epoch=$((curr_aux_epoch + 1))
        jxl_fmt=$(format_tz_date "$curr_aux_epoch" "%Y-%m-%d %H:%M:%S (UTC%:z)")
        for jxl_f in "${jxl_stamp_files[@]}"; do
            touch -d "@$curr_aux_epoch" "$jxl_f"
            echo "   - $(basename "$jxl_f"): $jxl_fmt"
        done
    fi

    # Stamp all PDF files together 1 second after JXL files (or 1 second after Verification.txt if no JXL files exist)
    mapfile -d '' -t pdf_stamp_files < <(find "$ext_dir" -type f -iname "*.pdf" -print0 | sort -z -V)
    if [[ "${#pdf_stamp_files[@]}" -gt 0 ]]; then
        curr_aux_epoch=$((curr_aux_epoch + 1))
        pdf_fmt=$(format_tz_date "$curr_aux_epoch" "%Y-%m-%d %H:%M:%S (UTC%:z)")
        for pdf_f in "${pdf_stamp_files[@]}"; do
            touch -d "@$curr_aux_epoch" "$pdf_f"
            echo "   - $(basename "$pdf_f"): $pdf_fmt"
        done
    fi

    echo "-> Applied new clean timestamps to Verification.txt and auxiliary files."

    # 8. Recompress using exact ultra-settings with unified live progress, elapsed timer, and 99% memory check
    # Order tiny independent blocks first (Verification.txt, then optional JXL/PDF extras, then core game files)
    # so 7-Zip never re-copies the multi-gigabyte game block into a temporary archive during later appends
    echo "8. Recompressing with ultra-settings (-m0=LZMA2, -mmf=bt4, -mmt=$COMPRESSION_THREADS, -mx=9, -md=512m, -mfb=256, -mmc=256, -ms=8g, -mqs=on)..."
    if [[ -e "$new_archive" || -L "$new_archive" ]]; then
        fail_game "-> ERROR: Target staging archive \"$new_archive\" already exists!"
    fi

    aux_files=()
    while IFS= read -r -d '' aux_f; do
        aux_files+=("${aux_f#"$ext_dir"/}")
    done < <(find "$ext_dir" -type f -iname "*.jxl" -print0 | sort -z -V)

    while IFS= read -r -d '' aux_f; do
        aux_files+=("${aux_f#"$ext_dir"/}")
    done < <(find "$ext_dir" -type f -iname "*.pdf" -print0 | sort -z -V)

    pass_verif_bytes=$(stat -c %s "$verif_file")
    pass_aux_bytes=0
    for rel_aux in "${aux_files[@]}"; do
        pass_aux_bytes=$(( pass_aux_bytes + $(stat -c %s "$ext_dir/$rel_aux") ))
    done
    pass_game_bytes=0
    for rel_core in "${core_game_relfiles[@]}"; do
        pass_game_bytes=$(( pass_game_bytes + $(stat -c %s "$ext_dir/$rel_core") ))
    done

    total_compress_bytes=$(( pass_verif_bytes + pass_aux_bytes + pass_game_bytes ))
    completed_compress_bytes=0
    last_overall_pct=0
    if [[ ${#aux_files[@]} -gt 0 ]]; then
        total_compress_passes=3
        game_pass_num=3
    else
        total_compress_passes=2
        game_pass_num=2
    fi

    ensure_log_tmp_dir
    compress_start=$(date +%s)
    compress_log="$LOG_TMP_DIR/compress_progress.log"
    active_new_archive="$new_archive"

    # Pass 1: Compress Verification.txt into new archive (Block 0) inside PROCESSED_ROOT_DIR
    run_compress_pass 1 "$total_compress_passes" "manifest" "$pass_verif_bytes" \
        "-> ERROR: Failed to compress Verification.txt into \"$base_name.7z\"." \
        "${SEVENZ_BASE_OPTS[@]}" -- "$new_archive" "Verification.txt"

    # Pass 2 (optional): Append auxiliary files (JXL and PDF) as a second independent ultra-compressed block
    if [[ ${#aux_files[@]} -gt 0 ]]; then
        run_compress_pass 2 "$total_compress_passes" "extras" "$pass_aux_bytes" \
            "-> ERROR: Failed to append auxiliary files to \"$base_name.7z\"." \
            "${SEVENZ_BASE_OPTS[@]}" -- "$new_archive" "${aux_files[@]}"
    fi

    # Final Pass: Append core game files as an independent 8 GiB solid ultra-compressed block
    run_compress_pass "$game_pass_num" "$total_compress_passes" "game" "$pass_game_bytes" \
        "-> ERROR: Recompression failed for \"$base_name.7z\"." \
        "${SEVENZ_BASE_OPTS[@]}" -ms=8g -- "$new_archive" "${core_game_relfiles[@]}"

    rm -f "$compress_log"

    compress_end=$(date +%s)
    compress_duration=$((compress_end - compress_start))
    printf "\r\033[K"
    printf -- "-> Recompression finished in %dm %ds\n" $((compress_duration / 60)) $((compress_duration % 60))

    # 9. Verify integrity by checking internal CRCs and running optional integrity test
    echo "9. Verifying data integrity..."
    new_crc=$(get_game_crcs "$new_archive")

    # Guard clause: Fail fast if CRCs do not match
    if [[ "$orig_crc" != "$new_crc" ]]; then
        echo "-> ERROR: CRC mismatch detected for \"$base_name.7z\"!"
        echo "--- Original CRCs ---"
        awk '{print "  " $0}' <<< "$orig_crc"
        echo "--- New CRCs ---"
        awk '{print "  " $0}' <<< "$new_crc"
        echo "Leaving extracted files in \"$ext_dir\" and archive in \"$new_archive\" for you to inspect."
        if [[ "$TARGET_ON_RAMDISK" -eq 1 ]]; then
            echo "Note: Extracted files in \"$ext_dir\" and archive \"$new_archive\" are on the ramdisk and will continue to occupy system RAM until removed."
        elif [[ "$USE_RAMDISK" -eq 1 ]]; then
            echo "Note: Extracted files in \"$ext_dir\" are on the ramdisk and will continue to occupy system RAM until removed."
        fi
        active_ext_dir=""
        active_new_archive=""
        exit 1
    fi

    echo "-> Verification Success! CRCs match perfectly:"
    awk '{print "  [CRC32] " $0}' <<< "$new_crc"

    # Verify the final compression format of the core disc image (.iso or .bin)
    final_method=$(7z l -t7z -slt -spd -sccUTF-8 -- "$new_archive" | awk '
        BEGIN { header_done = 0; is_disc = 0; }
        { sub(/\r$/, ""); }
        /^----------/ { header_done = 1; next; }
        header_done && /^Path = / {
            p = $0;
            sub(/^Path = /, "", p);
            is_disc = (tolower(p) ~ /\.(iso|bin)$/) ? 1 : 0;
        }
        header_done && is_disc && /^Method = / {
            val = $0;
            sub(/^Method = /, "", val);
            print val;
            exit;
        }
    ')
    if [[ "$final_method" != "LZMA2:29" ]]; then
        echo "⚠️  ALERT: Archive compressed using $final_method instead of LZMA2:29"
        echo "   (This is normal if the extracted game files are 384 MiB or smaller)"
    fi

    # Sub-step: Run 7z t test on newly created (output) archive if requested
    if [[ "$RUN_OUTPUT_TEST" -eq 1 ]]; then
        echo "-> Output archive test (7z t)..."
        run_7z_test "$new_archive"
        printf -- "-> Testing finished in %dm %ds\n" $((LAST_7Z_TEST_DURATION / 60)) $((LAST_7Z_TEST_DURATION % 60))

        if [[ "$LAST_7Z_TEST_RC" -eq 0 ]]; then
            echo "-> Output archive test: Passed."
        else
            if [[ -n "$LAST_7Z_TEST_ERR" ]]; then
                echo "-> ERROR: Output archive test failed for \"$base_name.7z\" ($LAST_7Z_TEST_ERR)!"
            else
                echo "-> ERROR: Output archive test failed for \"$base_name.7z\"!"
            fi
            echo "Leaving extracted files in \"$ext_dir\" and archive in \"$new_archive\" for your inspection."
            if [[ "$TARGET_ON_RAMDISK" -eq 1 ]]; then
                echo "Note: Extracted files in \"$ext_dir\" and archive \"$new_archive\" are on the ramdisk and will continue to occupy system RAM until removed."
            elif [[ "$USE_RAMDISK" -eq 1 ]]; then
                echo "Note: Extracted files in \"$ext_dir\" are on the ramdisk and will continue to occupy system RAM until removed."
            fi
            active_ext_dir=""
            active_new_archive=""
            exit 1
        fi
    fi

    # Measure new file size in bytes
    new_size=$(stat -c %s "$new_archive")

    # Aggregate global data stats
    total_orig_bytes=$((total_orig_bytes + orig_size))
    total_new_bytes=$((total_new_bytes + new_size))

    # 10. Move file and cleanup temporary directory
    echo "10. Finalizing archive and moving to destination..."

    # Stamp archive 1 second after the latest auxiliary file (Verification.txt, JXL, or PDF)
    archive_stamp_epoch=$((curr_aux_epoch + 1))
    touch -d "@$archive_stamp_epoch" "$new_archive"
    formatted_archive_stamp=$(format_tz_date "$archive_stamp_epoch" "%Y-%m-%d %H:%M:%S (UTC%:z)")
    echo "-> Stamped archive \"${base_name}.7z\" with timestamp: $formatted_archive_stamp"

    mv -f -- "$new_archive" "$file"
    active_new_archive=""
    echo "-> Updated archive in target directory."

    rm -rf "$ext_dir"
    active_ext_dir=""
    echo "-> Cleaned up temporary extracted files."

    mv -f -- "$file" "$GAMES_DIR/${base_name}.7z"
    if [[ -f "$GAMES_DIR/${base_name}.7Z" && ! "$GAMES_DIR/${base_name}.7Z" -ef "$GAMES_DIR/${base_name}.7z" ]]; then
        rm -f -- "$GAMES_DIR/${base_name}.7Z"
    fi
    echo "-> Moved cleaned archive to \"$GAMES_DIR/$base_name.7z\""
    drop_file_cache "$GAMES_DIR/${base_name}.7z"

    processed_count=$((processed_count + 1))

    # Print size savings comparison as the final summary receipt for this archive
    report_savings "$orig_size" "$new_size"
done

# Remove temporary staging root directories once all archives are processed
cleanup_staging_roots

# Evict the Redump DAT file from the Linux page cache once the batch finishes
if [[ "$USE_REDUMP_DAT" -eq 1 && -n "$REDUMP_DAT_FILE" ]]; then
    drop_file_cache "$REDUMP_DAT_FILE"
fi

# Calculate global execution metrics
script_end_time=$(date +%s)
total_duration=$((script_end_time - script_start_time))
total_min=$((total_duration / 60))
total_sec=$((total_duration % 60))

echo "--------------------------------------------------"
echo "All done! Your cleaned PS2 library has been consolidated in \"$GAMES_DIR\"."
echo "Execution Summary:"
echo "  - Total time spent: ${total_min}m ${total_sec}s"
echo "  - Successfully processed: $processed_count"

if [[ "$processed_count" -gt 0 ]]; then
    awk -v orig="$total_orig_bytes" -v new="$total_new_bytes" '
    function format_diff_size(b,    mib, unit) {
        if (b < 0) b = -b;
        mib = b / 1048576;
        if (mib >= 0.001) {
            return sprintf("%.3f MiB", mib);
        }
        unit = (b == 1) ? "Byte" : "Bytes";
        return sprintf("%d %s", b, unit);
    }
    function format_diff_pct(p,    d, s) {
        if (p < 0) p = -p;
        if (p == 0) return "0.000";
        d = 3;
        while (d < 15 && (p * (10 ^ d)) < 1) {
            d++;
        }
        s = sprintf("%." d "f", p);
        if (d > 3 && s ~ /^0\.0*10$/) {
            s = substr(s, 1, length(s) - 1);
        }
        return s;
    }
    BEGIN {
        diff = orig - new;
        abs_diff = (diff < 0) ? -diff : diff;
        pct = (orig > 0) ? (abs_diff / orig) * 100 : 0;

        printf "\n  --- Total Library Data Impact ---\n"
        printf "  Original Total:  %.2f MiB (%.2f GiB)\n", orig / 1048576, orig / 1073741824
        printf "  Optimized Total: %.2f MiB (%.2f GiB)\n", new / 1048576, new / 1073741824
        if (diff > 0) {
            printf "  Overall Savings: Saved %s (%s%% smaller) ★\n", format_diff_size(abs_diff), format_diff_pct(pct)
        } else if (diff == 0) {
            printf "  Overall Savings: Identical size (0.000%% change)\n"
        } else {
            printf "  Overall Growth:  Grew by %s (%s%% larger) ⚠\n", format_diff_size(abs_diff), format_diff_pct(pct)
        }
    }'
fi
echo "--------------------------------------------------"
