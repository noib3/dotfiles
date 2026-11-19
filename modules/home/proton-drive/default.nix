{
  config,
  lib,
  pkgs,
  ...
}:

with lib;
let
  cfg = config.modules.proton-drive;
in
{
  options.modules.proton-drive = {
    enable = mkEnableOption "the Proton Drive CLI";
  };

  config = mkIf cfg.enable {
    home.packages = [
      (pkgs.callPackage ./proton-drive-cli.nix { })
    ];
  };
}
