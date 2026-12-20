_yap()
{
    local cur=${COMP_WORDS[COMP_CWORD]}
    local line
    local -a args
    args=("${COMP_WORDS[@]:1:COMP_CWORD-1}")
    COMPREPLY=()
    if (( COMP_CWORD == 2 )); then
        case ${COMP_WORDS[1]} in
            import|update)
                mapfile -t COMPREPLY < <(compgen -d -- "$cur")
                if [[ ${COMP_WORDS[1]} == import ]]; then return; fi
                ;;
        esac
    fi
    if (( COMP_CWORD >= 3 )) && [[ ${COMP_WORDS[1]} == pack ]]; then
        case ${COMP_WORDS[2]} in
            check|install)
                mapfile -t COMPREPLY < <(compgen -f -- "$cur")
                return
                ;;
        esac
    fi
    while IFS= read -r line; do
        [[ $line == "$cur"* ]] && COMPREPLY+=("$line")
    done < <(command yap --complete "${args[@]}" 2>/dev/null)
}
complete -F _yap yap
