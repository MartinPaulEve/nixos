# Jellyfin media server, for the home network and for Tailscale.
#
# The web interface and the apps all use http://animal:8096 (or the
# machine's address in place of the name). Who can reach that:
#
# - machines on the home network, by the rule below;
# - machines on the tailnet, which the firewall lets in for everything
#   (modules/nixos/networking.nix);
# - nobody else. The rule goes by where a connection comes from, not by
#   which socket it arrives on, so a connection passed in from the internet
#   by the router, or one from some other network this machine might join,
#   gets no answer. That is why this is not services.jellyfin.openFirewall,
#   which opens the ports to every network alike.
#
# tests/animal_jellyfin_vm.nix tries the first and the last of those on a
# running system; its header says how to run it.
#
# What is not here is Jellyfin's own setup, which it keeps in
# /var/lib/jellyfin and is done in the browser: the first visit asks for an
# administrator account and where the media is, which is under
# /srv/storage/Library (storage.nix). Likewise transcoding on the graphics
# card: Dashboard → Playback → Transcoding, "Nvidia NVENC".
{ ... }:

let
  # The home network. If the router is ever renumbered, this is the one
  # place to change.
  homeNetwork = "192.168.1.0/24";
in
{
  services.jellyfin.enable = true;

  # Never without the drive the library is on. Started with nothing mounted
  # there, Jellyfin would find empty folders where the library was and could
  # take that for everything having been deleted. With this the service
  # waits for the mount, and is simply not running if the drive is missing
  # or will not mount (storage.nix says when that happens).
  systemd.services.jellyfin.unitConfig.RequiresMountsFor = [ "/srv/storage" ];

  # 8096 is Jellyfin itself; 7359 is how its apps find a server on the
  # network without being told its address. (extraInputRules needs the
  # nftables firewall, which networking.nix turns on.)
  networking.firewall.extraInputRules = ''
    ip saddr ${homeNetwork} tcp dport 8096 accept
    ip saddr ${homeNetwork} udp dport 7359 accept
  '';
}
