{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

with lib;
let
  cfg = config.modules.claude-code;

  # Flags comments shaped "<claim>, <connective> <tail>". Claude reads the
  # report because the hook exits with status 2.
  checkCommentCadence = pkgs.writeShellApplication {
    name = "check-comment-cadence";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      gnused
      jq
    ];
    text = ''
      text=$(jq -r '.tool_input | .new_string // .new_text // .content // ""')

      comments=$(
        printf '%s\n' "$text" \
          | sed -n 's#^[[:space:]]*//[/!]\{0,1\} \{0,1\}##p' \
          | tr '\n' ' '
      )

      matches=$(
        printf '%s' "$comments" \
          | sed 's/\. /.\n/g' \
          | grep -iE ', (with|as|which|that|so|since) ' \
          || true
      )

      if [ -n "$matches" ]; then
        {
          echo "These comments have the \"<claim>, <connective> <tail>\" shape" \
            "that CLAUDE.md's writing rules forbid. Rewrite each one, or say" \
            "why it's fine:"
          printf '%s\n' "$matches" | sed 's/^ */- /'
        } >&2
        exit 2
      fi
    '';
  };
in
{
  options.modules.claude-code = {
    enable = mkEnableOption "Claude Code";
  };

  config = mkIf cfg.enable {
    programs.claude-code = {
      enable = true;
      package = inputs.claude-code-nix.packages.${pkgs.stdenv.system}.default;
      configDir = "${config.xdg.configHome}/claude";
      commandsDir = ./commands;
      settings = {
        modelSettings."claude-opus-5-5".effortLevel = "high";
        tui = "default";
        extraKnownMarketplaces.cloudflare.source = {
          source = "github";
          repo = "cloudflare/skills";
        };
        enabledPlugins."cloudflare@cloudflare" = true;
        env = {
          CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY = "1";
        };
        hooks.PostToolUse = [
          {
            matcher = "Edit|Write|mcp__plugin_hm_nvim__edit";
            hooks = [
              {
                type = "command";
                command = getExe checkCommentCadence;
              }
            ];
          }
        ];
        permissions = {
          defaultMode = "acceptEdits";
          allow = [
            "Bash"
            "Edit"
            "Edit(//**)"
            "Read"
            "Read(//**)"
            "WebFetch"
            "WebSearch"
          ];
          deny = [ "SendFeedback" ];
        };
      };
    };
  };
}
