function nasoff --description "Shut NAS boxes down over ssh: the ones named, or all of them"
    # nasoff lg        shut the box called lg down
    # nasoff           shut down every box
    #
    # A box's shares are unmounted from this machine first. Then the API on
    # animal is asked to shut it down, and logs in to it at its address on
    # the home network. See naswake.fish for how the program is run.
    env UV_PROJECT_ENVIRONMENT=$HOME/.cache/nasboxes/venv \
        uv run --quiet --frozen --no-dev --project $HOME/.local/share/nasboxes \
        nas off $argv
end
