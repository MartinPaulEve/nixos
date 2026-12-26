# Wispr Flow (https://wisprflow.ai): hold a key, speak, and the text is
# typed into whichever window has the focus. The speech is transcribed on
# Wispr's servers, so it needs an account and a network connection.
#
# Upstream publishes it for Linux as an AppImage, for x86_64 only, so it is
# installed on the machines with that processor and nowhere else; the
# aarch64 Parallels guest has none of it. ./package.nix wraps the image the
# way packages.nix wraps GpgFrontend's.
#
# How the app expects to live, and what is done about each part here:
#
#   - Updates. Left to itself the app copies its image to
#     ~/.local/share/wispr-flow and replaces that copy as new builds appear.
#     It only does so when it is running from that copy, which it never is
#     here, so the build in use is the one ./pin.json names. Upstream
#     releases often, and scripts/update.sh checks for a newer build each
#     time it runs: it reads the same signed feed the app's own updater
#     does, and commits the new version and hash to pin.json.
#
#   - The app menu. The package carries the image's own menu entry and icon.
#
#   - Starting at login, and the GNOME Shell extension it pastes through:
#     home/martin/wispr-flow.nix.
#
#   - The dictation shortcut. Under GNOME on Wayland the app registers it as
#     a custom keyboard shortcut (Settings → Keyboard → Custom Shortcuts,
#     "Wispr Flow dictation"), through gsettings. Nothing in this repository
#     declares those settings, so what the app sets stays set.
#
# One-time setup, per machine, after the first rebuild with this in it: open
# "Wispr Flow" from the app menu, sign in (the browser hands the session
# back through a wispr-flow:// link), choose the microphone and shortcut,
# then log out and in again so the desktop loads the extension. The account,
# the settings and the dictation history are the app's own state, in
# ~/.config/Wispr Flow, and stay out of this repository.
{ config, lib, pkgs, ... }:

let
  cfg = config.programs.wispr-flow;
in
{
  options.programs.wispr-flow = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = pkgs.stdenv.hostPlatform.isx86_64;
      defaultText = lib.literalExpression "pkgs.stdenv.hostPlatform.isx86_64";
      description = "Whether to install Wispr Flow. On wherever upstream has a build.";
    };
    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ./package.nix { };
      defaultText = lib.literalExpression "pkgs.callPackage ./package.nix { }";
      description = "The Wispr Flow package. Home Manager's side reads it from here.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ cfg.package ];
  };
}
