# Home Manager configuration for the "martin" user.
{ ... }:

{
  imports = [
    ./avatar.nix
    ./bitwarden.nix
    ./browser.nix
    ./byobu.nix
    ./espanso.nix
    ./fish.nix
    ./ghostty.nix
    ./git.nix
    ./gnome.nix
    ./mac-folders.nix
    ./markdown-preview.nix
    ./mounts.nix
    ./music.nix
    ./nas.nix
    ./obsidian.nix
    ./remmina.nix
    ./shell.nix
    ./sqlite-browser.nix
    ./ssh.nix
    ./sublime.nix
    ./sublime-default.nix
    ./transcribe.nix
    ./unison.nix
    ./whipper.nix
    ./wispr-flow.nix
    ./yubikey.nix
    ./zotero.nix
  ];

  home.username = "martin";
  home.homeDirectory = "/home/martin";

  # The Home Manager release this configuration is written against.
  # See the Home Manager release notes before changing.
  home.stateVersion = "26.05";

  # Let Home Manager manage itself.
  programs.home-manager.enable = true;
}
