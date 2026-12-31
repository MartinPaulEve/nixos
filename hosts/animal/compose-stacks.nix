# Docker Compose stacks that start with the machine.
#
#   composeStacks.<name> = {
#     description = "…";
#     composeFile = ./<name>/compose.yml;
#     image = pkgs.dockerTools.streamLayeredImage { … };
#   };
#
# becomes a unit, <name>-stack.service, which brings the stack up at boot
# and keeps it up: `systemctl status <name>-stack`, `journalctl -u
# <name>-stack` for what its containers print, `systemctl restart
# <name>-stack` to start it afresh. Changing the compose file or the image
# and rebuilding restarts it.
#
# The image is built by Nix with the rest of the system and loaded into
# Docker when the unit starts, so nothing is fetched at boot and a stack
# comes up with no network at all. The compose file says `image: ${IMAGE}`
# and gets whatever was built; anything else it should be told goes in
# `environment`.
#
# Who can reach a stack is the firewall's business, and Docker goes round
# the firewall for any port a compose file publishes (`ports:`): such a port
# is open to every network the machine is on. So nothing here publishes
# one. A stack that should be reachable is given labels for the proxy
# (./traefik.nix), which is the one way in.
{ config, lib, pkgs, ... }:

let
  docker = "${config.virtualisation.docker.package}/bin/docker";

  stack = lib.types.submodule {
    options = {
      description = lib.mkOption {
        type = lib.types.str;
        description = "What the stack is, for systemctl to say.";
      };
      composeFile = lib.mkOption {
        type = lib.types.path;
        description = "Its compose file.";
      };
      image = lib.mkOption {
        type = lib.types.package;
        description = ''
          Its image, as dockerTools.streamLayeredImage builds one. The
          compose file refers to it as ''${IMAGE}.
        '';
      };
      environment = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Further variables for the compose file to refer to.";
      };
      requires = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Units that have to be up first, and without which it stops.";
      };
      preStart = lib.mkOption {
        type = lib.types.lines;
        default = "";
        description = ''
          Shell to run, as root, before the stack is brought up. The unit
          has a directory of its own to write to, /run/<name>-stack.
        '';
      };
    };
  };
in
{
  options.composeStacks = lib.mkOption {
    type = lib.types.attrsOf stack;
    default = { };
    description = "Docker Compose stacks to run from boot, by name.";
  };

  config.systemd.services = lib.mapAttrs'
    (name: stack:
      let
        image = "${stack.image.imageName}:${stack.image.imageTag}";
        compose = "${docker} compose --project-name ${name} --file ${stack.composeFile}";
      in
      lib.nameValuePair "${name}-stack" {
        inherit (stack) description;
        wantedBy = [ "multi-user.target" ];
        requires = [ "docker.service" ] ++ stack.requires;
        after = [ "docker.service" ] ++ stack.requires;
        environment = stack.environment // {
          IMAGE = image;
          # The docker command keeps its settings out of anyone's home.
          DOCKER_CONFIG = "/run/${name}-stack/docker";
        };
        preStart = ''
          # The image, unless Docker has it from last time; then any older
          # builds of it, which nothing uses now.
          if ! ${docker} image inspect ${image} > /dev/null 2>&1; then
            ${stack.image} | ${docker} load --quiet
          fi
          ${docker} image ls --format '{{.Repository}}:{{.Tag}}' ${stack.image.imageName} \
            | { grep -vxF ${image} || true; } \
            | while read -r old; do ${docker} image rm "$old" > /dev/null 2>&1 || true; done
          ${stack.preStart}
        '';
        serviceConfig = {
          RuntimeDirectory = "${name}-stack";
          # In the foreground, so that what the containers print is in the
          # journal and the unit is up for as long as they are.
          ExecStart = "${compose} up --remove-orphans --no-color";
          ExecStop = "${compose} down";
          Restart = "always";
          RestartSec = "10s";
          TimeoutStartSec = "5min";
        };
      })
    config.composeStacks;
}
