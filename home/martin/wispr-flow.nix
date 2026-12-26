# Wispr Flow, the voice dictation app: its login entry and its GNOME Shell
# extension. The app itself is installed by modules/nixos/wispr-flow, on the
# machines upstream builds it for; on any other machine this declares
# nothing.
#
# All three files below are ones the app would otherwise write for itself,
# and each of its own versions goes wrong on NixOS:
#
#   - The login entry. With "Launch at login" on (its default), the app
#     writes ~/.config/autostart/ai.wispr.Flow.desktop at every start,
#     pointing at the program it is running from. Here that is the bare
#     Electron binary inside the unpacked image in /nix/store, which cannot
#     start outside the package's wrapper and moves with every update. So
#     the entry is declared here instead, under the app's own file name and
#     starting the wrapper. The app's rewrite then fails against the
#     read-only link, and it carries on: the failure is caught and logged
#     (a "Failed to update the Linux autostart entry" warning in
#     `journalctl --user -t wispr-flow`), unlike Bitwarden's, which takes
#     the app down with it (see bitwarden.nix).
#
#     Turning "Launch at login" off in the app deletes the link, but only
#     until the next rebuild puts it back. To stop it starting at login for
#     good, remove the entry below.
#
#   - The menu entry. The package already puts one in the system's menu,
#     but the app's helper wants one in the home directory as well, and
#     when it finds none it writes a placeholder to
#     ~/.local/share/applications/ai.wispr.Flow.desktop: hidden, and
#     running /bin/true, which NixOS does not have. A file there outranks
#     the system's, so the app would vanish from the menu and its
#     wispr-flow:// sign-in links would go nowhere. With the package's real
#     entry linked there first, the helper finds what it wants and writes
#     nothing.
#
#   - The extension. On Wayland, GNOME gives an app no way to paste into
#     another window, so the app ships a small Shell extension that does it
#     and copies it into ~/.local/share/gnome-shell/extensions whenever the
#     copy there differs from the one in the image. A copy made from
#     /nix/store is read-only, directories included, so the app could never
#     replace it again after an update. Linked from the package instead, it
#     is always identical to the installed build's, and the app leaves it
#     alone. gnome.nix has it in enabled-extensions, which is declared there
#     and would otherwise drop the app's own addition at each rebuild.
{ lib, osConfig, ... }:

let
  cfg = osConfig.programs.wispr-flow;
  extension = "wispr-flow@wispr.ai";
in
{
  config = lib.mkIf cfg.enable {
    # The fields are the ones the app writes. --opened-at-login is how it
    # knows to stay in the tray instead of opening its window.
    xdg.configFile."autostart/ai.wispr.Flow.desktop".text = ''
      [Desktop Entry]
      Type=Application
      Name=Wispr Flow
      Exec=${lib.getExe cfg.package} --opened-at-login
      StartupWMClass=wispr-flow
      X-GNOME-Autostart-enabled=true
      Terminal=false
    '';

    xdg.dataFile."applications/ai.wispr.Flow.desktop".source =
      "${cfg.package}/share/applications/ai.wispr.Flow.desktop";

    xdg.dataFile."gnome-shell/extensions/${extension}".source =
      "${cfg.package}/share/gnome-shell/extensions/${extension}";
  };
}
