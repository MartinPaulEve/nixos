# Aggregate all system-level modules.
{ ... }:

{
  imports = [
    ./audio.nix
    ./boot.nix
    ./cifs-shares
    ./desktop.nix
    ./email.nix
    ./espanso.nix
    ./fonts.nix
    ./immurok
    ./keyd.nix
    ./localization.nix
    ./mounts.nix
    ./networking.nix
    ./nix.nix
    ./packages.nix
    ./power.nix
    ./printing.nix
    ./security.nix
    ./shutdown.nix
    ./transcribe.nix
    ./users.nix
    ./virtualisation.nix
    ./wispr-flow
    ./vm.nix
  ];
}
