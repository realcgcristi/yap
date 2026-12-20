function __yap_complete
    set -l words (commandline -opc)[2..-1]
    command yap --complete $words 2>/dev/null
end

function __yap_at
    set -l words (commandline -opc)
    test (count $words) -ge $argv[1]
    or return 1
    contains -- $words[$argv[1]] $argv[2..-1]
end

complete -c yap -f
complete -c yap -n '__fish_use_subcommand' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 test' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 typewriter' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 volume' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 quiet' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 stats' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 device' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 bind' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 unbind' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 list' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 fav' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 app' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 mix' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 release' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 delete' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 record' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 layout' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 mouse' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 pack' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 update' -F -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 import' -F
complete -c yap -n '__yap_at 2 ui' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 tray' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 help' -a '(__yap_complete)'
complete -c yap -n '__yap_at 2 pack; and __yap_at 3 check install' -F
