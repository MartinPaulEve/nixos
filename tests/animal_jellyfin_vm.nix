# Jellyfin on animal (hosts/animal/jellyfin.nix) on a running system: who can
# reach it. A NixOS test that boots the module in a small VM on a network
# numbered like the one at home, with two other machines on the same wire:
# one with a home address, and one with an address from somewhere else, which
# is what a connection passed in from the internet by the router would look
# like when it arrived. The first must get an answer and the second none.
#
# Unlike tests/hosts.nix this builds and boots something (it needs KVM), so
# it is run by hand, after a change to the module or to the firewall:
#
#   nix build --impure --no-link -L -f tests/animal_jellyfin_vm.nix
#
# What it cannot try is Tailscale, which needs the real network: that the
# Tailscale interface is let through is checked, as a setting, in
# tests/hosts.nix. Nor the media library, which is on a drive in animal.
let
  flake = builtins.getFlake (toString ./..);
  system = builtins.currentSystem;
  pkgs = flake.inputs.nixpkgs.legacyPackages.${system};

  # The test network is 192.168.1.0/24 already: NixOS numbers a test's first
  # network that way, and it is the home network's range too.
  outsideAddress = "203.0.113.9";
in
pkgs.testers.runNixOSTest {
  name = "animal-jellyfin";

  nodes.server = { ... }: {
    imports = [ ../hosts/animal/jellyfin.nix ];

    # The firewall every host has (modules/nixos/networking.nix).
    networking.nftables.enable = true;
    networking.firewall.enable = true;

    # Standing in for the router: replies to the outside address go back out
    # on the wire, so that when the outsider gets no answer it is the
    # firewall's doing and not a reply with nowhere to go.
    networking.interfaces.eth1.ipv4.routes = [
      { address = "203.0.113.0"; prefixLength = 24; }
    ];

    # Jellyfin will not start with less than 2GB free for its data.
    virtualisation.diskSize = 3 * 1024;
    virtualisation.memorySize = 2048;
  };

  nodes.lan = { pkgs, ... }: {
    environment.systemPackages = [ pkgs.curl pkgs.socat ];
  };

  nodes.outsider = { lib, pkgs, ... }: {
    environment.systemPackages = [ pkgs.curl pkgs.socat ];
    # On the same wire, but with an address that is not the home network's.
    networking.interfaces.eth1.ipv4 = {
      addresses = lib.mkForce [ { address = outsideAddress; prefixLength = 24; } ];
      routes = [ { address = "192.168.1.0"; prefixLength = 24; } ];
    };
  };

  testScript = { nodes, ... }:
    let
      server = (builtins.head nodes.server.networking.interfaces.eth1.ipv4.addresses).address;
    in
    ''
      health = "curl --fail --silent --max-time 10 http://${server}:8096/health"
      # What a Jellyfin app sends to find a server, and waits to hear back.
      discover = "echo -n 'who is JellyfinServer?' | socat -T 5 - UDP:${server}:7359"

      start_all()

      with subtest("Jellyfin is up and answering"):
          server.wait_for_unit("jellyfin.service")
          server.wait_for_open_port(8096)
          # It answers "Degraded" while it is still starting.
          server.wait_until_succeeds(
              "curl --fail --silent http://localhost:8096/health | grep -qx Healthy", timeout=300
          )

      with subtest("a machine on the home network can use it"):
          lan.wait_for_unit("network.target")
          assert lan.succeed(health).strip() == "Healthy"

      with subtest("and its apps can find it"):
          assert "Address" in lan.succeed(discover)

      with subtest("an address from outside the home network gets no answer"):
          outsider.wait_for_unit("network.target")
          # It is on the wire and the server does hear it...
          outsider.succeed("ping -c 1 -W 5 ${server}")
          # ...but Jellyfin is not there for it.
          outsider.fail(health)
          assert "Address" not in outsider.succeed(discover + " || true")
    '';
}
