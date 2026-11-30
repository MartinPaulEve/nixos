# espanso configuration: the options file and the snippets.
#
# The app itself, its user service and the device access it needs are
# declared at the system level in modules/nixos/espanso.nix; this file
# places what it reads. espanso looks in ~/.config/espanso for
# config/default.yml (global options; per-application overrides would go
# beside it) and match/*.yml (the snippets), and reloads them on save.
#
# Each file is linked on its own rather than the whole directory, because
# espanso also writes there: `espanso install` puts packages under
# match/packages/, which must stay an ordinary, writable folder. Add a new
# match file by dropping it into ./espanso/match and listing it below.
#
# The files are shipped verbatim from ./espanso so they read in the home
# directory exactly as written here; being store links they cannot be
# edited in place, so change them in the repo and rebuild. Home Manager
# moves aside any copy that was already there (as <name>.backup).
{ ... }:

{
  xdg.configFile = {
    "espanso/config/default.yml".source = ./espanso/config/default.yml;
    "espanso/match/base.yml".source = ./espanso/match/base.yml;
    "espanso/match/mine.yml".source = ./espanso/match/mine.yml;
  };
}
