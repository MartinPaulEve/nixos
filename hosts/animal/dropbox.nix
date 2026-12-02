# The Dropbox client, synchronising the copy of the Dropbox folder that is
# already on the central home volume.
#
# That copy (some 440GB) is the Ubuntu install's, under martin/Dropbox on the
# volume. central-home.nix links ~/Dropbox onto it, as it does ~/Documents,
# so the client here works on the same files and has none of them to fetch
# again. Ubuntu's client and this one each keep their own record of what
# they have synchronised (~/.dropbox, in each system's own home directory)
# and are never running at the same time; README.md says what that costs.
#
# The client is nixpkgs' `dropbox`: a wrapper that, the first time it runs,
# downloads the real client from Dropbox into ~/.dropbox-dist, which then
# keeps itself up to date there. Nothing of it is pinned by this repository.
# It is x86-only, which is one reason this is animal's and not every host's.
#
# It runs as a user service and is installed no other way — no launcher, no
# `dropbox` command — because the service is what makes sure of the folder
# first. Started with ~/Dropbox anything other than the link onto the mounted
# volume, the client would either find its folder gone or begin fetching all
# of it into the home directory. So:
#
# - it asks for central-home-links and waits for it, so the link is made
#   before the client looks for its folder;
# - it does not start unless the volume is mounted;
# - it does not start unless ~/Dropbox is that link, to a folder that exists.
#   When it holds back for that reason it says so in the journal
#   (journalctl --user -u dropbox).
#
# tests/animal_dropbox_vm.nix tries each of those on a running system.
#
# The account is not configuration: the first time it runs, the client opens
# a browser to sign in. README.md has the steps.
{ pkgs, ... }:

let
  # As in central-home.nix.
  mountPoint = "/home/martin/mounts/central_home";
  folder = "${mountPoint}/martin/Dropbox";

  # Exits non-zero, which systemd takes as "skip this start" rather than as
  # a failure, unless ~/Dropbox is the link to the folder on the volume.
  folderInPlace = pkgs.writeShellScript "dropbox-folder-in-place" ''
    set -u
    export PATH=${pkgs.coreutils}/bin

    if [ ! -d "${folder}" ]; then
      echo "not starting Dropbox: ${folder} is not a directory" >&2
      exit 1
    fi
    if [ "$(readlink "$HOME/Dropbox")" != "${folder}" ]; then
      echo "not starting Dropbox: $HOME/Dropbox is not a link to ${folder}" >&2
      exit 1
    fi
  '';
in
{
  home-manager.users.martin.systemd.user.services.dropbox = {
    Unit = {
      Description = "Dropbox";
      Wants = [ "central-home-links.service" ];
      After = [ "graphical-session.target" "central-home-links.service" ];
      PartOf = [ "graphical-session.target" ];
      ConditionPathIsMountPoint = mountPoint;
    };

    Service = {
      ExecCondition = "${folderInPlace}";
      ExecStart = "${pkgs.dropbox}/bin/dropbox";
      Restart = "on-failure";
      RestartSec = 5;
    };

    # With the desktop, not merely the login: the client has a tray icon.
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
