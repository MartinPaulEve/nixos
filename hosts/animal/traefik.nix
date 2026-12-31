# Traefik: the one way in to every API this machine serves over HTTP.
#
#   http://animal/<something>     from this machine and from the tailnet
#
# It runs in a container (./traefik/compose.yml, started at boot by
# ./compose-stacks.nix) and watches Docker for other containers. One that
# carries labels saying so is served, at whatever path the labels give, from
# the moment it starts; one that stops is dropped. Nothing here names any of
# them. The NAS boxes' API (./nas-api.nix) is the first.
#
# To add another API, give its container labels like these. No `ports:` —
# Traefik reaches the container on Docker's own network, and a published
# port would be open to every network this machine is on:
#
#   services:
#     thing:
#       image: …
#       labels:
#         traefik.enable: "true"
#         traefik.http.routers.thing.rule: PathPrefix(`/thing`)
#         traefik.http.routers.thing.entrypoints: web
#         # The port the program listens on inside its container.
#         traefik.http.services.thing.loadbalancer.server.port: "8000"
#         # If the program expects to be asked for / and not for /thing:
#         traefik.http.routers.thing.middlewares: thing-strip
#         traefik.http.middlewares.thing-strip.stripprefix.prefixes: /thing
#
# Start it however is convenient: `docker compose up -d` by hand, or as
# another entry in composeStacks so that it starts at boot.
#
# Who can reach it:
#
# - this machine;
# - machines on the tailnet, which the firewall lets in for everything
#   (modules/nixos/networking.nix);
# - nobody else. It listens on port 80 of every interface, but the port is
#   not opened, so on the home network or any other it gets no answer.
#
# It speaks plain HTTP. On the tailnet that is inside WireGuard, which
# encrypts it and knows both ends; Traefik has no passwords of its own, so
# an API that should not be open to the whole tailnet has to check who is
# asking, as the NAS boxes' does.
#
# It reads Docker's socket, and whatever can talk to that socket can do
# anything on this machine. The container is otherwise shut in (no
# capabilities but binding its port, a read-only filesystem), but that is
# the trust placed in it.
#
# tests/animal_nas_api_vm.nix tries all this on a running system.
{ pkgs, ... }:

{
  imports = [ ./compose-stacks.nix ];

  composeStacks.traefik = {
    description = "Traefik, in front of this machine's APIs";
    composeFile = ./traefik/compose.yml;
    image = pkgs.dockerTools.streamLayeredImage {
      name = "local/traefik";
      # Docker puts its own resolv.conf and hosts files in /etc.
      extraCommands = "mkdir -p etc";
      config.Entrypoint = [ "${pkgs.traefik}/bin/traefik" ];
    };
  };
}
