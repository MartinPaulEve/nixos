# Ollama on animal (hosts/animal/ollama.nix) on a running system: who can
# reach it. A NixOS test that boots the module in a small VM with two
# networks. One stands in for the tailnet: the server trusts the interface it
# is on, as every host trusts its Tailscale interface
# (modules/nixos/networking.nix). The other is whatever ordinary network the
# machine happens to be on. A machine on the first must get an answer from
# the OpenAI-compatible API, and a machine on the second none. And the
# server itself must finish booting with no model to load.
#
# Unlike tests/hosts.nix this builds and boots something (it needs KVM), so
# it is run by hand, after a change to the module or to the firewall:
#
#   nix build --impure --no-link -L -f tests/animal_ollama_vm.nix
#
# What it cannot try is the model: the VM has no graphics card to run it on
# and no internet to download it from, so the units that fetch and load it
# just keep waiting here. Nor Tailscale itself, which needs the real network:
# that the Tailscale interface is the trusted one is checked, as a setting,
# in tests/hosts.nix.
let
  flake = builtins.getFlake (toString ./..);
  system = builtins.currentSystem;
  pkgs = flake.inputs.nixpkgs.legacyPackages.${system};
in
pkgs.testers.runNixOSTest {
  name = "animal-ollama";

  nodes.server = { lib, pkgs, ... }: {
    imports = [ ../hosts/animal/ollama.nix ];

    # The firewall every host has (modules/nixos/networking.nix), with the
    # second network's interface in the place of Tailscale's.
    networking.nftables.enable = true;
    networking.firewall.enable = true;
    networking.firewall.trustedInterfaces = [ "eth2" ];
    virtualisation.vlans = [ 1 2 ];

    # No graphics card here, so the build of Ollama that does without one.
    services.ollama.package = lib.mkForce pkgs.ollama-cpu;

    virtualisation.memorySize = 2048;
  };

  nodes.tailnet = { pkgs, ... }: {
    virtualisation.vlans = [ 2 ];
    environment.systemPackages = [ pkgs.curl ];
  };

  nodes.stranger = { pkgs, ... }: {
    virtualisation.vlans = [ 1 ];
    environment.systemPackages = [ pkgs.curl ];
  };

  testScript = { nodes, ... }:
    let
      address = interface:
        (builtins.head nodes.server.networking.interfaces.${interface}.ipv4.addresses).address;
      models = host: "curl --fail --silent --max-time 10 http://${host}:11434/v1/models";
    in
    ''
      import json

      start_all()

      with subtest("Ollama is up, and speaks the OpenAI API"):
          server.wait_for_unit("ollama.service")
          server.wait_for_open_port(11434)
          assert json.loads(server.succeed("${models "localhost"}"))["object"] == "list"

      with subtest("the machine comes up without waiting for the model"):
          # There is no model to be had here, and on animal there is none
          # until 18GB of it has been downloaded: neither a boot nor a
          # rebuild should sit waiting for that.
          server.wait_for_unit("multi-user.target", timeout=120)

      with subtest("a machine on the tailnet can use it"):
          tailnet.wait_for_unit("network.target")
          assert json.loads(tailnet.succeed("${models (address "eth2")}"))["object"] == "list"

      with subtest("a machine on any other network gets no answer"):
          stranger.wait_for_unit("network.target")
          # It is on the wire and the server does hear it...
          stranger.succeed("ping -c 1 -W 5 ${address "eth1"}")
          # ...but Ollama is not there for it.
          stranger.fail("${models (address "eth1")}")
    '';
}
