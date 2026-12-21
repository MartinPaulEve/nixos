# The two steps that turn a machine's private mounts file into mounts. Kept
# apart from the module so they can be checked on their own
# (tests/cifs_shares.nix).
{ lib }:

let
  # "x" and 'x' are x.
  unquote = value:
    let quoted = builtins.match "\"(.*)\"|'(.*)'" value; in
    if quoted == null then value
    else lib.findFirst (part: part != null) value quoted;

  # The file's name for one of a slot's two settings: slot lg1 is described
  # by LG1_SHARE and LG1_MOUNTPOINT.
  key = slot: setting: "${lib.toUpper slot}_${setting}";
in
{
  # The text of a KEY=VALUE file, as an attribute set. Blank lines and lines
  # starting with # are skipped. A line is split at its first =, so a value
  # may contain one; spaces around either side, and quotes around the value,
  # are dropped.
  parseEnv = text:
    let
      lines = map lib.trim (lib.splitString "\n" text);
      assignments = builtins.filter (parts: parts != null)
        (map (line: if lib.hasPrefix "#" line then null else builtins.match "([^=]+)=(.*)" line)
          lines);
    in
    builtins.listToAttrs (map
      (parts: lib.nameValuePair
        (lib.trim (builtins.elemAt parts 0))
        (unquote (lib.trim (builtins.elemAt parts 1))))
      assignments);

  # Which slots the file fills in, and with what: `mounts` has a device and
  # a mountpoint for every slot the file describes in full, and `missing`
  # names the rest. A slot it describes wrongly is an error, which names the
  # setting at fault but never repeats its value.
  resolve = { slots, env }:
    let
      names = builtins.attrNames slots;
      described = slot: env ? ${key slot "SHARE"} && env ? ${key slot "MOUNTPOINT"};
      mount = slot:
        let
          # Written as host/share; //host/share is taken to mean the same.
          share = lib.removePrefix "//" env.${key slot "SHARE"};
          mountPoint = env.${key slot "MOUNTPOINT"};
        in
        if share == "" || builtins.match ".*[[:space:]].*" share != null then
          throw "${key slot "SHARE"} must be host/share, with no spaces"
        else if !(lib.hasPrefix "/" mountPoint) then
          throw "${key slot "MOUNTPOINT"} must be an absolute path"
        else
          { device = "//${share}"; inherit mountPoint; };
    in
    {
      mounts = lib.genAttrs (builtins.filter described names) mount;
      missing = builtins.filter (slot: !(described slot)) names;
    };
}
