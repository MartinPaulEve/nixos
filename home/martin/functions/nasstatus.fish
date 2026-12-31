function nasstatus --description "Watch the NAS boxes, and wake or shut them down from there"
    # A screen with a row for each box, as the API on animal knows them
    # and keeps them: w wakes the selected box, s shuts it down, m mounts
    # its shares on animal and u unmounts them, r looks again, q quits.
    # See naswake.fish for how the program is run.
    env UV_PROJECT_ENVIRONMENT=$HOME/.cache/nasboxes/venv \
        uv run --quiet --frozen --no-dev --project $HOME/.local/share/nasboxes \
        nas status $argv
end
