function qwenload --description "Load the qwen3.8 model onto animal's graphics card, to stay until unloaded"
    # animal keeps this model loaded from boot (hosts/animal/ollama.nix), so
    # this is for putting it back after qwenunload. It works from any machine
    # on the tailnet; $OLLAMA_HOST, if set, names some other Ollama to ask.
    set -l model qwen3.8:latest
    set -l host animal:11434
    test -n "$OLLAMA_HOST"; and set host $OLLAMA_HOST
    string match -q '*://*' -- $host; or set host http://$host

    # A request with no prompt only loads the model; a negative keep_alive
    # keeps it loaded however long it then sits unused. Loading takes as
    # long as reading the model off the disk does, hence the long wait.
    set -l reply (curl --silent --show-error --connect-timeout 5 --max-time 600 \
        --json '{"model": "'$model'", "keep_alive": -1, "stream": false}' \
        $host/api/generate)
    if test $status -ne 0
        echo "qwenload: no answer from Ollama at $host" >&2
        return 1
    end
    set -l problem (string join \n -- $reply | jq -r '.error // empty' 2>/dev/null)
    if test $pipestatus[2] -ne 0
        echo "qwenload: Ollama at $host gave an answer that makes no sense: $reply" >&2
        return 1
    else if test -n "$problem"
        echo "qwenload: $problem" >&2
        return 1
    end

    # Say where it ended up: a model that does not fit on the card is split
    # with main memory, and is then far slower.
    curl --silent --max-time 10 $host/api/ps | jq -r --arg model $model '
        .models[] | select(.name == $model)
        | (if .size_vram >= .size then "all of it on the graphics card"
           else "\(.size_vram * 100 / .size | floor)% of it on the graphics card, the rest in main memory"
           end) as $where
        | "\($model) is loaded: \(.size / 1e9 * 10 | round / 10) GB, \($where), \(.context_length) tokens of context."'
    return 0
end
