# shellcheck shell=bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Bash completion for ps2_archive_cleanser.sh
#
# Install (autoloaded when 'ps2_archive_cleanser.sh' is on PATH):
#   mkdir -p ~/.local/share/bash-completion/completions
#   cp completions/ps2_archive_cleanser.sh ~/.local/share/bash-completion/completions/ps2_archive_cleanser.sh
# Or system-wide:
#   sudo install -Dm644 completions/ps2_archive_cleanser.sh /usr/share/bash-completion/completions/ps2_archive_cleanser.sh
# Or for direct './ps2_archive_cleanser.sh' invocations from a clone, source it in ~/.bashrc:
#   source /path/to/ps2-archive-cleanser/completions/ps2_archive_cleanser.sh

_ps2_archive_cleanser_completions() {
    local cur prev prev2 cmd resolved_cmd flags opt val prefix has_eq was_quoted unescaped rest
    COMPREPLY=()
    cmd="${COMP_WORDS[0]}"
    cur="${COMP_WORDS[COMP_CWORD]}"
    prev=""
    prev2=""
    if (( COMP_CWORD >= 1 )); then
        prev="${COMP_WORDS[COMP_CWORD - 1]}"
    fi
    if (( COMP_CWORD >= 2 )); then
        prev2="${COMP_WORDS[COMP_CWORD - 2]}"
    fi

    # Support both '--opt val' and '--opt=val' regardless of whether '=' is in COMP_WORDBREAKS
    opt=""
    val=""
    prefix=""
    has_eq=0
    if [[ "$prev" == "=" && "$prev2" == --* ]]; then
        opt="$prev2"
        val="$cur"
        has_eq=1
    elif [[ "$prev" == "=" && "$prev2" == -* ]]; then
        has_eq=1
    elif [[ "$cur" == "=" && "$prev" == --* ]]; then
        opt="$prev"
        val=""
        has_eq=1
    elif [[ "$cur" == "=" && "$prev" == -* ]]; then
        has_eq=1
    elif [[ "$cur" == --*=* ]]; then
        opt="${cur%%=*}"
        val="${cur#*=}"
        prefix="${opt}="
        has_eq=1
    elif [[ "$cur" == -*=* ]]; then
        has_eq=1
    else
        opt="$prev"
        val="$cur"
    fi

    case "$opt" in
        -t|--timestamp)
            mapfile -t COMPREPLY < <(compgen -P "$prefix" -W "first" -- "$val")
            return 0
            ;;
        --display-hash)
            mapfile -t COMPREPLY < <(compgen -P "$prefix" -W "SHA-1 SHA-512 SHA3-512 1 2 3" -- "$val")
            return 0
            ;;
        --compression-threads)
            mapfile -t COMPREPLY < <(compgen -P "$prefix" -W "4 6 8 10 12 14 16 18 20 22 24 26 28 30 32" -- "$val")
            return 0
            ;;
        --env-ram-usage)
            mapfile -t COMPREPLY < <(compgen -P "$prefix" -W "512m 1g 2g 3g 4g 8g" -- "$val")
            return 0
            ;;
        -d|--target-dir|--ramdisk-dir)
            compopt -o filenames 2>/dev/null || true
            mapfile -t COMPREPLY < <(compgen -P "$prefix" -d -- "$val")
            return 0
            ;;
        --creator-note-file)
            compopt -o filenames 2>/dev/null || true
            mapfile -t COMPREPLY < <(compgen -P "$prefix" -f -- "$val")
            return 0
            ;;
        --creator-note)
            return 0
            ;;
    esac

    # Do not fall through to flag completion after '--bool-flag=' or '-x='
    if (( has_eq )); then
        return 0
    fi

    if [[ "$cur" == -* || -z "$cur" ]]; then
        resolved_cmd="$cmd"
        was_quoted=0
        if [[ "$resolved_cmd" == \"*\" && ${#resolved_cmd} -ge 2 ]]; then
            resolved_cmd="${resolved_cmd:1:${#resolved_cmd}-2}"
            was_quoted=1
        elif [[ "$resolved_cmd" == \'*\' && ${#resolved_cmd} -ge 2 ]]; then
            resolved_cmd="${resolved_cmd:1:${#resolved_cmd}-2}"
            was_quoted=1
        fi
        if (( ! was_quoted )); then
            # shellcheck disable=SC2088  # a literal ~/ is intended: the completion sees the word unexpanded
            if [[ "$resolved_cmd" == "~/"* ]]; then
                resolved_cmd="${HOME}/${resolved_cmd#\~/}"
            fi
            if [[ "$resolved_cmd" == *\\* ]]; then
                unescaped=""
                rest="$resolved_cmd"
                while [[ "$rest" == *\\* ]]; do
                    unescaped+="${rest%%\\*}"
                    rest="${rest#*\\}"
                    if [[ -n "$rest" ]]; then
                        unescaped+="${rest:0:1}"
                        rest="${rest:1}"
                    else
                        unescaped+="\\"
                    fi
                done
                resolved_cmd="${unescaped}${rest}"
            fi
        fi

        flags=""
        if command -v "$resolved_cmd" >/dev/null 2>&1; then
            flags=$("$resolved_cmd" --_complete-flags 2>/dev/null) || flags=""
        fi
        if [[ -n "$flags" ]]; then
            mapfile -t COMPREPLY < <(compgen -W "$flags" -- "$cur")
        fi
    fi
}

complete -F _ps2_archive_cleanser_completions ps2_archive_cleanser.sh ./ps2_archive_cleanser.sh
