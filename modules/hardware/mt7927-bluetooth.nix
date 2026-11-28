# Hardware profile: the Bluetooth half of a MediaTek MT7927 Wi-Fi 7 card
# (the chip inside is an MT6639), as soldered to current ASUS, Gigabyte and
# MSI AMD boards. On USB it is 0489:e13a, 0489:e10f, 13d3:3588 and a few
# others.
#
# Opt-in — imported by the hosts that have one (hosts/<name>/default.nix).
#
# The adapter needs two things before it will switch on:
#
#   - a kernel whose Bluetooth driver knows it, which means 7.1 or newer.
#     modules/nixos/boot.nix runs the newest kernel on every host. An older
#     one still lists the adapter, then fails its first command
#     ("Bluetooth: hci0: Opcode 0x0c03 failed: -16") and GNOME's Bluetooth
#     switch does nothing.
#   - the firmware the driver loads into it at every boot. That file is what
#     this profile adds. linux-firmware, where every other firmware file on
#     the system comes from (hardware.enableRedistributableFirmware), does
#     not have it: the request to add it was closed unmerged in November
#     2026, waiting on MediaTek's permission to redistribute. (The Wi-Fi
#     half's firmware is in linux-firmware and needs nothing from here.)
#
# So the file is fetched from the branch that request was made from, pinned
# to one commit and to the file's hash; a different file at that address
# fails the build. It is MediaTek's own firmware, as shipped in the board
# makers' Windows drivers, but it reaches this machine by way of a third
# party, which is why it is marked unfree.
#
# When linux-firmware gains mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin,
# delete this file and its import. To see whether it has:
#
#   ls /run/current-system/firmware/mediatek/mt7927/
#
# tests/animal_bluetooth.nix checks that the kernel and the firmware a host
# is built with still fit each other.
#
# If the adapter has disappeared altogether (nothing in `rfkill list`, USB
# "error -110" timeouts at boot), the chip is stuck from an earlier failed
# start and a restart will not clear it: shut down, switch the power supply
# off at the back for a minute, and boot again.
{ lib, pkgs, ... }:

let
  firmware = pkgs.stdenvNoCC.mkDerivation {
    pname = "mt7927-bluetooth-firmware";
    # The build date in the file's own header.
    version = "20250606";

    src = pkgs.fetchurl {
      url = "https://gitlab.com/jetm/linux-firmware/-/raw/77ad2a92acf2ac3e5ea47432b43d925ff99db909/mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin";
      hash = "sha256-ZpxcmaDFnIXBKF09G4sxkVwtMTQaIkT07dy/1g/7vHY=";
    };

    dontUnpack = true;

    # Under the name, and in the directory, the driver asks for.
    installPhase = ''
      install -Dm644 $src $out/lib/firmware/mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin
    '';

    meta = {
      description = "Bluetooth firmware for the MediaTek MT7927 (MT6639)";
      homepage = "https://gitlab.com/kernel-firmware/linux-firmware/-/merge_requests/946";
      license = lib.licenses.unfree;
      platforms = lib.platforms.linux;
    };
  };
in
{
  hardware.firmware = [ firmware ];
}
