# The NAS boxes: which ones there are, and the program that wakes them,
# watches them and shuts them down.
#
#   naswake [name...]    wake boxes by Wake-on-LAN (all of them if none named)
#   nasoff [name...]     shut boxes down over ssh (likewise)
#   nasstatus            a screen showing which are on; w wakes the selected
#                        box, s shuts it down, m mounts its shares and u
#                        unmounts them
#
# Those three are fish functions (./functions, installed by fish.nix), and
# each runs the program in ./nas with uv, as martin: nothing here needs
# root. A wake-up packet is an ordinary UDP broadcast, and a shutdown is an
# ssh login.
#
# The boxes are listed in ./nas/nas_devices.json, which is put beside the
# credentials files of the shares they serve (modules/nixos/cifs-shares):
#
#   {
#     "mac_addresses": { "lg": "00:11:22:aa:bb:cc", ... },
#     "ip_addresses":  { "lg": "192.168.1.20", ... },
#     "mountpoints":   { "lg": ["lg1", "lg2"], ... }
#   }
#
# mac_addresses names each box and is what a wake-up packet is made from.
# ip_addresses is a box's address on the local network, where it is looked
# for and logged in to; a box left out of it is found by its MAC address
# instead. A Tailscale address is refused there: Tailscale is not how these
# are reached. mountpoints says which of the machine's fstab mounts are
# shares on which box, as many as it has: each is a slot of the private
# mounts file (modules/nixos/cifs-shares), which says where it is mounted,
# or else a full path. Like every file Home Manager places, the copy in
# ~/mounts cannot be edited; change the one here and rebuild.
#
# To shut a box down the program runs `ssh <name>`, so the user and key are
# whatever ./ssh/config says for a host of that name, with the address
# replaced by the local one. What it runs there is `sudo shutdown -h now`
# (plain `shutdown -h now` for root), so the login has to be allowed to run
# that through sudo without being asked for a password.
{ lib, ... }:

{
  home.file."mounts/.nas_devices.json".source = ./nas/nas_devices.json;

  # Only what uv needs to run the program. It is read-only here, like
  # everything in the Nix store, so the functions have uv keep the
  # virtualenv in ~/.cache/nasboxes; the first run on a machine fetches
  # what the program is built on, and needs the network for it.
  xdg.dataFile."nasboxes".source = lib.fileset.toSource {
    root = ./nas;
    fileset = lib.fileset.unions [
      ./nas/pyproject.toml
      ./nas/uv.lock
      # Not the bytecode Python leaves beside its sources when the tests
      # have been run in this checkout.
      (lib.fileset.fileFilter (file: file.hasExt "py") ./nas/src)
    ];
  };
}
