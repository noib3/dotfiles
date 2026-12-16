{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  cfg = config.modules.codex;

  tomlFormat = pkgs.formats.toml { };

  codexConfig = {
    approval_policy.granular = {
      rules = true;
      sandbox_approval = false;
      mcp_elicitations = false;
      request_permissions = false;
      skill_approval = false;
    };
    cli_auth_credentials_store = "ephemeral";
    features.apps = false;
    model = "gpt-6.1-sol";
    model_reasoning_effort = "xhigh";
    notice.hide_rate_limit_model_nudge = true;
    plan_mode_reasoning_effort = "xhigh";
    sandbox_mode = "danger-full-access";
    tui.alternate_screen = "never";
    tui.model_availability_nux."gpt-6.1-sol" = 4;
  };
in
{
  options.modules.codex = {
    enable = lib.mkEnableOption "Codex";
  };

  config = lib.mkIf cfg.enable {
    home = {
      packages = [
        (pkgs.writeShellApplication {
          name = "codex";
          runtimeInputs = [
            pkgs.git
            inputs.codex-cli-nix.packages.${pkgs.stdenv.system}.default
          ];
          text = ''
            project=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || pwd -P)
            project=''${project%/.git}
            project=''${project//\\/\\\\}
            project=''${project//\"/\\\"}
            exec codex -c "projects={\"$project\"={trust_level=\"trusted\"}}" "$@"
          '';
        })
      ];

      sessionVariables.CODEX_HOME = "${config.xdg.configHome}/codex";

      # When setting a custom CODEX_HOME, Codex will refuse to start if the
      # directory doesn't exist instead of creating it automatically, so
      # let's make sure it exists.
      activation.createCodexState = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        run mkdir -p ${lib.escapeShellArg config.home.sessionVariables.CODEX_HOME}
      '';
    };

    xdg.configFile."codex/config.toml" = {
      source = tomlFormat.generate "codex-config.toml" codexConfig;
      force = true;
    };

    xdg.configFile."codex" = {
      source = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.fileFilter (file: !lib.hasSuffix ".nix" file.name) ./.;
      };
      recursive = true;
    };
  };
}
