# Ollama, serving a language model from the graphics card.
#
# The model is Qwen 3.8 (27 billion parameters, 18GB as Ollama ships it),
# and the way in is Ollama's OpenAI-compatible API:
#
#   http://animal:11434/v1        (any API key; Ollama does not check it)
#
# with "qwen3.8:latest" as the model name. Who can reach that:
#
# - this machine;
# - machines on the tailnet, which the firewall lets in for everything
#   (modules/nixos/networking.nix);
# - nobody else. Ollama listens on every interface, but its port is not
#   opened, so on the home network or any other it gets no answer. Ollama
#   has no passwords of its own: anything on the tailnet can use it.
#
# tests/animal_ollama_vm.nix tries the last two of those on a running system;
# its header says how to run it.
#
# The model is loaded at boot and stays loaded, so the first request does not
# wait for 18GB to be read off the disk. That keeps most of the card's 32GB
# taken for as long as the machine is up. qwenunload (a fish function, as is
# qwenload: home/martin/functions) gives the memory back until the next
# request or qwenload brings the model back.
{ config, pkgs, ... }:

let
  model = "qwen3.8:latest";

  # How many tokens of context a request gets. The model's own limit is
  # 262144, but the context is held on the card beside the model, and the
  # card (32607MiB) also carries the desktop and the transcription model
  # (home/martin/transcribe.nix), about 5100MiB between them. Measured on
  # this card with this model, as the growth in `nvidia-smi`'s figure when
  # the model is loaded:
  #
  #    16384 tokens   19404MiB
  #    32768          20272
  #    65536          22482    <- 5GB of the card left over
  #    98304          24722       under 3GB left over
  #   131072          no longer fits: part of the model goes to main memory
  #
  # which is the model's 18.3GB and about 1.1GB for every 16384 tokens.
  # 65536 leaves room for whatever else the desktop wants of the card (a
  # browser, a video, a Jellyfin transcode) without anything being pushed
  # off it. A request longer than this is not refused: Ollama drops the
  # start of it to make it fit, and says nothing.
  #
  # If more is wanted, OLLAMA_KV_CACHE_TYPE = "q8_0" (with
  # OLLAMA_FLASH_ATTENTION = "1") stores the context at half the precision:
  # 131072 tokens then took 23592MiB, at some small cost in accuracy.
  contextLength = 65536;

  api = "http://127.0.0.1:${toString config.services.ollama.port}";
in
{
  services.ollama = {
    enable = true;
    # The build that runs models on an NVIDIA card. Plain `ollama` would run
    # this one on the processor, at a few words a second.
    package = pkgs.ollama-cuda;
    # Every interface, IPv4 and IPv6; the firewall decides who gets through.
    host = "[::]";
    # Downloaded when the service starts, if it is not there already, and
    # brought up to date if upstream has moved the tag since.
    loadModels = [ model ];
    environmentVariables = {
      # Never unload a model for sitting idle.
      OLLAMA_KEEP_ALIVE = "-1";
      OLLAMA_CONTEXT_LENGTH = toString contextLength;
      # One request at a time. Each request served at once would need a
      # context of its own on the card; a second one waits its turn instead.
      OLLAMA_NUM_PARALLEL = "1";
      # And one model at a time: asking for another one unloads this one
      # rather than pushing part of either into main memory.
      OLLAMA_MAX_LOADED_MODELS = "1";
    };
  };

  # Loads the model as soon as there is a model to load, rather than at the
  # first request. On the very first start that is after the download, which
  # takes as long as 18GB takes; until then Ollama answers "not found" and
  # this asks again. Tied to the server, so it runs again whenever the server
  # is restarted.
  systemd.services.ollama-preload = {
    description = "Load ${model} onto the graphics card";
    wantedBy = [ "multi-user.target" "ollama.service" ];
    after = [ "ollama.service" "ollama-model-loader.service" ];
    bindsTo = [ "ollama.service" ];
    path = [ pkgs.curl ];
    serviceConfig = {
      # Started and left to get on with it: nothing waits for the model, so
      # neither a boot nor a rebuild is held up by the download.
      Type = "exec";
      RemainAfterExit = true;
      DynamicUser = true;
    };
    # A request with no prompt only loads the model; the negative keep_alive
    # says, as the server's own setting does, to keep it.
    script = ''
      until curl --fail-with-body --silent --show-error --max-time 600 \
          --json '{"model": "${model}", "keep_alive": -1, "stream": false}' \
          ${api}/api/generate; do
        echo
        echo "${model} is not loaded yet; trying again in 30 seconds"
        sleep 30
      done
    '';
  };
}
