# Only these public fields leave the evaluator.
{ root }:
let
  memberDir = root + "/user-vms";
  entries = builtins.readDir memberDir;
  files = builtins.filter (
    name: entries.${name} == "regular" && name != "template.nix" && builtins.match ".+[.]nix" name != null
  ) (builtins.attrNames entries);
in
{
  tierRam = builtins.mapAttrs (_: tier: tier.mem) (import (root + "/lib/tiers.nix"));
  members = map (
    file:
    let
      member = import (memberDir + "/${file}");
    in
    {
      name = builtins.substring 0 (builtins.stringLength file - 4) file;
      tier = member.tier or "small";
      enabled = member.enabled or true;
    }
  ) files;
}
