{
  config,
  lib,
  pkgs,
  ...
}:

with lib;
let
  cfg = config.modules.proton-pass;
  secretsDir = "${config.xdg.stateHome}/proton-pass/secrets";
in
{
  options.modules.proton-pass = {
    enable = mkEnableOption "Proton Pass's CLI";

    vaults = mkOption {
      type = types.attrsOf (
        types.submodule (
          { config, ... }:
          let
            vault = config;
          in
          {
            options = {
              shareId = mkOption {
                type = types.singleLineStr;
                description = "The vault's share ID.";
              };

              items = mkOption {
                type = types.attrsOf (
                  types.submodule (
                    { config, ... }:
                    {
                      options = {
                        id = mkOption {
                          type = types.singleLineStr;
                          description = "The item's ID.";
                        };

                        reference = mkOption {
                          type = types.singleLineStr;
                          readOnly = true;
                          default = "pass://${vault.shareId}/${config.id}";
                          description = "The item's Proton Pass reference.";
                        };
                      };
                    }
                  )
                );
                default = { };
              };
            };
          }
        )
      );
      default = { };
    };

    secrets = mkOption {
      type = types.attrsOf (
        types.submodule (
          { name, config, ... }:
          {
            options = {
              item = mkOption {
                type = types.addCheck types.attrs (item: item ? reference) // {
                  description = "Proton Pass item, from `modules.proton-pass.vaults.<vault>.items`";
                  descriptionClass = "noun";
                };
                example = literalExpression "config.modules.proton-pass.vaults.Personal.items.GitHub";
                description = "The item holding the secret.";
              };

              field = mkOption {
                type = types.singleLineStr;
                description = "The name of the item's field holding the secret.";
              };

              reference = mkOption {
                type = types.singleLineStr;
                readOnly = true;
                default = "${config.item.reference}/${config.field}";
                description = "The secret's Proton Pass secret reference.";
              };

              path = mkOption {
                type = types.singleLineStr;
                readOnly = true;
                default = "${secretsDir}/${name}";
                description = ''
                  The file the secret's value is written to when the
                  configuration is activated, which only the user can read.
                '';
              };
            };
          }
        )
      );
      default = { };
      description = ''
        The secrets read from Proton Pass when the configuration is activated,
        by name. A secret that can't be read, e.g. because Proton Pass's CLI
        isn't logged in, keeps its previous value, and a secret that's no
        longer declared is deleted.
      '';
    };

    sshAgent = {
      enable = mkOption {
        type = types.bool;
        default = cfg.enable;
        defaultText = literalExpression "config.modules.proton-pass.enable";
        description = "Whether to enable Proton Pass's SSH agent.";
      };

      vault = mkOption {
        type = types.nullOr (
          types.addCheck types.attrs (vault: vault ? shareId)
          // {
            description = "Proton Pass vault, from `modules.proton-pass.vaults`";
            descriptionClass = "noun";
          }
        );
        default = null;
        example = literalExpression "config.modules.proton-pass.vaults.Personal";
        description = ''
          The vault holding the SSH keys the agent serves. Leaving it null lets
          the agent serve keys from every vault.
        '';
      };

      socketPath = mkOption {
        type = types.singleLineStr;
        readOnly = true;
        default = "${config.xdg.stateHome}/proton-pass/ssh-agent.sock";
        description = "The path of the agent's socket.";
      };
    };
  };

  config = mkMerge [
    {
      assertions = [
        {
          assertion = cfg.secrets == { } || cfg.enable;
          message = "modules.proton-pass.secrets needs modules.proton-pass.enable";
        }
        {
          assertion = !cfg.sshAgent.enable || cfg.enable;
          message = "modules.proton-pass.sshAgent needs modules.proton-pass.enable";
        }
      ];
    }

    (mkIf cfg.enable {
      home.packages = [ pkgs.proton-pass-cli ];

      modules.proton-pass.vaults.Personal = {
        shareId = "Ec4WM6XvNlzj40RW_EWRxK4OGecPnW2EW9TK3tg-70lq9aWNLOdnxv7mcRLwgfae6suda6J9-pN0yESLadHy4w==";
      };

      home.activation.protonPassSecrets =
        hm.dag.entryBetween [ "nixAccessTokens" ] [ "writeBoundary" ]
          ''
            run install -d -m 700 ${escapeShellArg secretsDir}

            # Delete the secrets that are no longer declared.
            for file in ${escapeShellArg secretsDir}/*; do
              [ -e "$file" ] || continue
              case "$(basename "$file")" in
                ${
                  concatMapStringsSep "|" escapeShellArg (attrNames cfg.secrets ++ [ "" ])
                }) ;;
                *) run rm -f "$file" ;;
              esac
            done

            ${concatStrings (
              mapAttrsToList (name: secret: ''
                if value=$(${lib.getExe pkgs.proton-pass-cli} item view ${escapeShellArg secret.reference} 2>/dev/null); then
                  (umask 077 && printf '%s' "$value" > ${escapeShellArg "${secret.path}.tmp"})
                  run mv ${escapeShellArg "${secret.path}.tmp"} ${escapeShellArg secret.path}
                else
                  warnEcho "Couldn't read the secret ${name} from Proton Pass. Is pass-cli logged in?"
                fi
              '') cfg.secrets
            )}
          '';
    })

    (mkIf (cfg.enable && cfg.sshAgent.enable) (
      let
        agentCommand = [
          (getExe pkgs.proton-pass-cli)
          "ssh-agent"
          "start"
          "--socket-path"
          cfg.sshAgent.socketPath
        ]
        ++ optionals (cfg.sshAgent.vault != null) [
          "--share-id"
          cfg.sshAgent.vault.shareId
        ];
      in
      mkMerge [
        {
          programs.ssh.settings."*".IdentityAgent = cfg.sshAgent.socketPath;
        }

        (mkIf pkgs.stdenv.hostPlatform.isDarwin {
          launchd.agents.proton-pass-ssh-agent = {
            enable = true;
            config = {
              ProgramArguments = agentCommand;
              RunAtLoad = true;
              KeepAlive = {
                SuccessfulExit = false;
              };
              StandardOutPath = "${config.xdg.stateHome}/proton-pass/ssh-agent.log";
              StandardErrorPath = "${config.xdg.stateHome}/proton-pass/ssh-agent.log";
            };
          };
        })

        (mkIf pkgs.stdenv.hostPlatform.isLinux {
          systemd.user.services.proton-pass-ssh-agent = {
            Unit.Description = "Proton Pass SSH agent";

            Service = {
              ExecStart = escapeShellArgs agentCommand;
              Restart = "on-failure";
              RestartSec = "5s";
            };

            Install.WantedBy = [ "default.target" ];
          };
        })
      ]
    ))
  ];
}
