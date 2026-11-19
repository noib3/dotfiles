{
  config,
  lib,
  pkgs,
  ...
}:

with lib;
let
  cfg = config.modules.direnv;
in
{
  options.modules.direnv = {
    enable = mkEnableOption "Direnv";
  };

  config = mkIf cfg.enable {
    programs.direnv = {
      enable = true;

      config = {
        global = {
          disable_stdin = true;
          warn_timeout = "5m";
        };
      };

      nix-direnv = {
        enable = true;
        package = pkgs.nix-direnv.overrideAttrs (old: {
          src = old.src.overrideAttrs (oldSrc: {
            patches = (oldSrc.patches or [ ]) ++ [
              ./patches/refresh-gcroots-skip-rc-files.patch
            ];
          });
        });
      };
    };
  };
}
