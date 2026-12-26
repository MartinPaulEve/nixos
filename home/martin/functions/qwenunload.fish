function qwenunload --description "Unload the qwen3.8 model from animal's graphics card, freeing its memory"
    # Frees the card for something else. The model comes back with qwenload,
    # or by itself with the next request anything makes of it, or when
    # animal restarts. It works from any machine on the tailnet; $OLLAMA_HOST,
    # if set, names some other Ollama to ask.
    set -l model qwen3.8:latest
    set -l host animal:11434
    test -n "$OLLAMA_HOST"; and set host $OLLAMA_HOST
    string match -q '*://*' -- $host; or set host http://$host

    # A request with no prompt and a keep_alive of zero unloads the model,
    # and does nothing if it was not loaded.
    set -l reply (curl --silent --show-error --connect-timeout 5 --max-time 60 \
        --json '{"model": "'$model'", "keep_alive": 0, "stream": false}' \
        $host/api/generate)
    if test $status -ne 0
        echo "qwenunload: no answer from Ollama at $host" >&2
        return 1
    end
    set -l problem (string join \n -- $reply | jq -r '.error // empty' 2>/dev/null)
    if test $pipestatus[2] -ne 0
        echo "qwenunload: Ollama at $host gave an answer that makes no sense: $reply" >&2
        return 1
    else if test -n "$problem"
        echo "qwenunload: $problem" >&2
        return 1
    end

    echo "$model is unloaded."
end
