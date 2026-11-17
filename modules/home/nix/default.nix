{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.modules.nix;

  nix = pkgs.nixVersions.latest;

  nixWrapper = pkgs.writeShellApplication {
    name = "nix";
    runtimeInputs = [
      nix
      pkgs.coreutils
      pkgs.gnused
      pkgs.jq
    ];
    runtimeEnv = {
      DOCUMENTS = config.lib.mine.documentsDir;
      XDG_STATE_HOME = config.xdg.stateHome;
    };
    text = ''
      ${builtins.readFile ../scripts/project-hash-utils.sh}
      ${builtins.readFile ./nix-wrapper.sh}
    '';
    # A lower priority makes our wrapper have precendece over the real Nix
    # binary.
    meta.priority = (nix.meta.priority or 5) - 1;
  };

  # Wrap nixd so that it doesn't load Nix's config.
  nixdWrapper = pkgs.writeShellApplication {
    name = "nixd";
    text = ''
      exec ${lib.getExe pkgs.nixd} "$@"
    '';
    runtimeEnv = {
      NIX_CONF_DIR = "/dev/null";
      NIX_CONFIG = "experimental-features = nix-command flakes";
      NIX_USER_CONF_FILES = "";
    };
  };
  accessTokensFile = "${config.xdg.stateHome}/nix/access-tokens.conf";
in
{
  options.modules.nix.accessTokens = lib.mkOption {
    type = lib.types.attrsOf lib.types.singleLineStr;
    default = { };
    example = lib.literalExpression ''
      { "github.com" = "/run/secrets/github-token"; }
    '';
    description = ''
      The files holding the access tokens Nix fetches private inputs with, by
      host, e.g. `github.com` or `gitlab.com`. Each file's contents is the
      token as Nix's `access-tokens` setting expects it. A host whose file
      can't be read gets no token.
    '';
  };

  config = {
    home.packages = with pkgs; [
      # We add the original Nix package because it contains the legacy nix-*
      # commands used by home-manager.
      nix
      nixWrapper
      nixdWrapper
      nixfmt
    ];

    nix = {
      package = lib.mkForce nix;
      settings = {
        experimental-features = [
          "flakes"
          "nix-command"
          "pipe-operators"
        ];
        keep-outputs = true;
        use-xdg-base-directories = true;
        warn-dirty = false;
      };
      extraOptions = lib.mkIf (cfg.accessTokens != { }) ''
        !include ${accessTokensFile}
      '';
    };

    # Make `nix develop` and `nix shell` use fish instead of bash.
    programs.fish.interactiveShellInit = lib.mkIf config.programs.fish.enable ''
      function nix --description "Reproducible and declarative configuration management"
          # The absolute path to the pkgs.nix-your-shell package could be stale
          # if the package has been garbage-collected after fish loaded its
          # config, so check that it still exists or we'd get infinite
          # recursion.
          if test -x ${pkgs.nix-your-shell}/bin/nix-your-shell
              ${pkgs.nix-your-shell}/bin/nix-your-shell fish nix -- $argv
          else
              command nix $argv
          end
      end
    '';

    programs.nix-index.enable = true;

    home.activation.nixAccessTokens = lib.mkIf (cfg.accessTokens != { }) (
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        tokens=()
        ${lib.concatStrings (
          lib.mapAttrsToList (host: file: ''
            if [ -r ${lib.escapeShellArg file} ]; then
              tokens+=(${lib.escapeShellArg host}="$(cat ${lib.escapeShellArg file})")
            else
              warnEcho "Couldn't read the access token of ${host} from ${file}."
            fi
          '') cfg.accessTokens
        )}
        run mkdir -p ${lib.escapeShellArg (dirOf accessTokensFile)}
        (umask 077 && printf 'access-tokens = %s\n' "''${tokens[*]}" > ${lib.escapeShellArg "${accessTokensFile}.tmp"})
        run mv ${lib.escapeShellArg "${accessTokensFile}.tmp"} ${lib.escapeShellArg accessTokensFile}
      ''
    );
  };
}
