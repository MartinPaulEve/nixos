#!/usr/bin/env bash
# Tests for the fish functions that load and unload the language model animal
# serves (home/martin/functions/qwenload.fish and qwenunload.fish).
#
# Each case runs a function in a fish with no configuration of its own,
# against a stand-in for Ollama on this machine: a small server that answers
# the two requests Ollama takes for this, keeps a note of which models it
# has "loaded", and does nothing else. No model, no graphics card and no
# other machine is involved; $OLLAMA_HOST points the functions at the
# stand-in, as it would point them at any other Ollama.
#
#   tests/qwen_functions_test.sh
#
# Needs fish, python3 and jq.
set -uo pipefail

REPO="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
WORK="$(mktemp -d)"
SERVER_PID=""
stop_server() {
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2> /dev/null && wait "$SERVER_PID" 2> /dev/null
  SERVER_PID=""
}
trap 'stop_server; rm -rf "$WORK"' EXIT

for tool in fish python3 jq; do
  command -v "$tool" > /dev/null || { echo "error: $tool is needed to run these tests" >&2; exit 2; }
done

fails=0
ok() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }
check() { # check NAME ACTUAL EXPECTED
  if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 (got '$2', wanted '$3')"; fi
}

MODEL="qwen3.8:latest"

# The stand-in. It knows the models named in $WORK/downloaded (one a line)
# and keeps what is loaded in $WORK/loaded.json, as {model: "forever"} or
# {model: "for a while"}. As with Ollama:
#
#   POST /api/generate {"model": M, "keep_alive": K}, with no prompt, loads M
#     and keeps it for K — for ever if K is negative — or, if K is zero,
#     unloads it; a model that was never downloaded is a 404.
#   GET /api/ps lists what is loaded.
#
# With a file $WORK/not-ollama it is some other server that happens to be on
# the port, and answers every request with a web page.
cat > "$WORK/ollama.py" <<'PY'
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

work = sys.argv[1]

def read(name, default):
    try:
        with open(f"{work}/{name}") as f:
            return f.read()
    except FileNotFoundError:
        return default

def loaded():
    return json.loads(read("loaded.json", "{}"))

def keep(value):
    """How long a keep_alive asks for: 'forever', 'for a while' or None."""
    text = str(value).strip()
    if text.startswith("-"):
        return "forever"
    if text.rstrip("smh") in ("0", "0.0"):
        return None
    return "for a while"

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path != "/api/ps":
            return self.reply(404, {"error": "not found"})
        self.reply(200, {"models": [
            {"name": m, "model": m, "size": 20 * 10**9, "size_vram": 20 * 10**9,
             "context_length": 32768}
            for m in loaded()]})

    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if read("not-ollama", ""):
            data = b"<html>Welcome to something else</html>"
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            return self.wfile.write(data)
        if self.path != "/api/generate":
            return self.reply(404, {"error": "not found"})
        model = request.get("model", "")
        if model not in read("downloaded", "").split():
            return self.reply(404, {"error": f"model '{model}' not found"})
        state = loaded()
        how_long = keep(request.get("keep_alive", "5m"))
        if how_long is None:
            state.pop(model, None)
            reason = "unload"
        else:
            state[model] = how_long
            reason = "load"
        with open(f"{work}/loaded.json", "w") as f:
            json.dump(state, f)
        self.reply(200, {"model": model, "response": "", "done": True, "done_reason": reason})

server = HTTPServer(("127.0.0.1", 0), Handler)
with open(f"{work}/port", "w") as f:
    f.write(str(server.server_port))
server.serve_forever()
PY

# start_server [LOADED_JSON]: a fresh stand-in that has the model downloaded
# and, unless told otherwise, nothing loaded.
start_server() {
  stop_server
  rm -f "$WORK/port" "$WORK/not-ollama"
  echo "$MODEL" > "$WORK/downloaded"
  echo "${1:-{\}}" > "$WORK/loaded.json"
  python3 "$WORK/ollama.py" "$WORK" &
  SERVER_PID=$!
  for _ in $(seq 50); do [ -s "$WORK/port" ] && break; sleep 0.1; done
  PORT="$(cat "$WORK/port")"
}

# run FUNCTION: runs it against the stand-in. Leaves its exit status in
# $status_, what it printed in $WORK/out and what it complained of in
# $WORK/err. The function is found by fish's own autoloading, from the
# directory Home Manager installs.
run() {
  OLLAMA_HOST="127.0.0.1:$PORT" fish --no-config -c \
    "set fish_function_path '$REPO/home/martin/functions' \$fish_function_path; $1" \
    > "$WORK/out" 2> "$WORK/err"
  status_=$?
}

loaded() { jq -cS . "$WORK/loaded.json"; }
complained() { [ -s "$WORK/err" ] && echo yes || echo no; }

# --- qwenload ---------------------------------------------------------------

start_server
run qwenload
check "qwenload succeeds" "$status_" 0
check "qwenload loads the model, to stay until it is unloaded" "$(loaded)" "{\"$MODEL\":\"forever\"}"

run qwenload
check "qwenload succeeds when the model is already loaded" "$status_" 0
check "and leaves it loaded" "$(loaded)" "{\"$MODEL\":\"forever\"}"

start_server '{"other:latest":"for a while"}'
run qwenload
check "qwenload leaves another loaded model alone" \
  "$(loaded)" "{\"other:latest\":\"for a while\",\"$MODEL\":\"forever\"}"

start_server
: > "$WORK/downloaded"
run qwenload
check "qwenload fails when Ollama does not have the model" "$([ "$status_" -ne 0 ] && echo failed)" failed
check "and says so" "$(complained)" yes
check "and loads nothing" "$(loaded)" "{}"

# --- qwenunload -------------------------------------------------------------

start_server "{\"$MODEL\":\"forever\"}"
run qwenunload
check "qwenunload succeeds" "$status_" 0
check "qwenunload unloads the model" "$(loaded)" "{}"

run qwenunload
check "qwenunload succeeds when the model is not loaded" "$status_" 0
check "and does not load it" "$(loaded)" "{}"

start_server "{\"other:latest\":\"for a while\",\"$MODEL\":\"forever\"}"
run qwenunload
check "qwenunload leaves another loaded model alone" "$(loaded)" '{"other:latest":"for a while"}'

# --- No Ollama to talk to ---------------------------------------------------

stop_server
for f in qwenload qwenunload; do
  run "$f"
  check "$f fails when Ollama cannot be reached" "$([ "$status_" -ne 0 ] && echo failed)" failed
  check "and says so" "$(complained)" yes
done

# --- Something there, but not Ollama ----------------------------------------

start_server
echo yes > "$WORK/not-ollama"
for f in qwenload qwenunload; do
  run "$f"
  check "$f fails when what answers is not Ollama" "$([ "$status_" -ne 0 ] && echo failed)" failed
  check "and says so" "$(complained)" yes
done

echo
if [ "$fails" -ne 0 ]; then
  echo "$fails checks failed."
  exit 1
fi
echo "All checks passed."
