function nasoff --description "Shut NAS boxes down over ssh: the ones named, or all of them"
    # nasoff lg        shut the box called lg down
    # nasoff           shut down every box in ~/mounts/.nas_devices.json
    #
    # Each box is logged in to at its address on the local network, never
    # over Tailscale. See naswake.fish for how the program is run.
    env UV_PROJECT_ENVIRONMENT=$HOME/.cache/nasboxes/venv \
        uv run --quiet --frozen --no-dev --project $HOME/.local/share/nasboxes \
        nas off $argv
end
