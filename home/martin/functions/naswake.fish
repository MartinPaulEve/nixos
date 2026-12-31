function naswake --description "Wake NAS boxes by Wake-on-LAN: the ones named, or all of them"
    # naswake lg       wake the box called lg
    # naswake          wake every box
    #
    # It asks the API on animal to send the packet, which is the machine on
    # the boxes' network (home/martin/nas.nix), so this works from anywhere
    # that can reach animal.
    #
    # The program is home/martin/nas in the NixOS repository, which Home
    # Manager links to ~/.local/share/nasboxes (home/martin/nas.nix). That
    # copy cannot be written to, so uv is told to keep the program's
    # virtualenv under ~/.cache instead of beside it; and every path here is
    # a full one, so this works from whatever directory it is run in.
    env UV_PROJECT_ENVIRONMENT=$HOME/.cache/nasboxes/venv \
        uv run --quiet --frozen --no-dev --project $HOME/.local/share/nasboxes \
        nas wake $argv
end
