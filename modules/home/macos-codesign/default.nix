{
  config,
  lib,
  pkgs,
  ...
}:

# macOS ties privacy grants like Accessibility and access to keychain items to a
# program's code signature. An ad-hoc signature changes on every rebuild, and
# the program loses both. This module signs programs with a self-signed
# certificate instead. Bare binaries also get copied to
# ~/.local/state/codesign/bin because macOS identifies them by their path too.
with lib;
let
  cfg = config.modules.macosCodesign;
  codesignDir = "${config.xdg.stateHome}/codesign";
  openssl = getExe pkgs.openssl;
  rcodesign = getExe pkgs.rcodesign;

  setCertificateVars = ''
    codesignDir=${escapeShellArg codesignDir}
    key="$codesignDir/key.pem"
    cert="$codesignDir/cert.pem"
    certHash=$(${openssl} x509 -in "$cert" -outform DER | /usr/bin/shasum -a 1 | cut -d' ' -f1)
  '';

  signBinary = name: binary: ''
    source=${escapeShellArg (getExe binary.package)}
    signed="$codesignDir/bin/${name}"
    stampFile="$codesignDir/sources/${name}"
    stamp="$source $certHash"
    if [[ ! -x "$signed" || "$(cat "$stampFile" 2>/dev/null)" != "$stamp" ]]; then
      # Like Apple's codesign, the identifier comes from the CFBundleIdentifier
      # of the binary's embedded Info.plist, or else from its file name. The
      # sed drops the semicolon that launchctl prints after the closing brace
      # because plutil rejects it.
      if ! identifier=$(/bin/launchctl plist __TEXT,__info_plist "$source" 2>/dev/null \
        | sed 's/^};$/}/' \
        | /usr/bin/plutil -extract CFBundleIdentifier raw -o - - 2>/dev/null); then
        identifier=$(basename "$source")
      fi
      tmpDir=$(mktemp -d)
      cp "$source" "$tmpDir/${name}"
      chmod u+w "$tmpDir/${name}"
      /usr/bin/csreq \
        -r "=identifier \"$identifier\" and certificate leaf = H\"$certHash\"" \
        -b "$tmpDir/requirement"
      if ${rcodesign} sign \
        --pem-file "$key" --pem-file "$cert" \
        --binary-identifier "$identifier" \
        --code-requirements-file "$tmpDir/requirement" \
        --timestamp-url none \
        "$tmpDir/${name}" >/dev/null 2>&1; then
        # The signed copy replaces the old file instead of overwriting it
        # because the kernel kills a process whose signed pages change on disk.
        mv "$tmpDir/${name}" "$signed"
        printf '%s\n' "$stamp" > "$stampFile"
      else
        warnEcho "Couldn't sign ${name}. It will run without its Accessibility grant."
      fi
      rm -rf "$tmpDir"
    fi
  '';

  signAppBundle = bundle: ''
    bundle=${escapeShellArg bundle}
    if [[ -d "$bundle" ]]; then
      identifier=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$bundle/Contents/Info.plist")
      requirement="identifier \"$identifier\" and certificate leaf = H\"$certHash\""
      if ! /usr/bin/codesign --verify --deep --strict -R="$requirement" "$bundle" >/dev/null 2>&1; then
        # The bundle gets signed as an APFS clone and swapped in because
        # rcodesign rewrites files in place. The kernel kills a running app
        # whose executable changes in place.
        tmpDir=$(mktemp -d "$(dirname "$bundle")/.codesign.XXXXXX")
        clone="$tmpDir/$(basename "$bundle")"
        /bin/cp -cR "$bundle" "$clone"
        # The clone gets ad-hoc signed first because rcodesign keeps the
        # entitlements of the signature it replaces, and Apple's codesign drops
        # them. The kernel kills an app whose restricted entitlements don't
        # come with an Apple-issued signature.
        /usr/bin/xattr -cr "$clone"
        /usr/bin/codesign --force --deep --sign - "$clone" >/dev/null 2>&1
        /usr/bin/csreq -r "=$requirement" -b "$tmpDir/requirement"
        if ${rcodesign} sign \
          --pem-file "$key" --pem-file "$cert" \
          --code-requirements-file "$tmpDir/requirement" \
          --timestamp-url none \
          "$clone" >/dev/null 2>&1; then
          mv "$bundle" "$tmpDir/old"
          mv "$clone" "$bundle"
        else
          warnEcho "Couldn't sign $bundle. It will lose its permissions and keychain access on updates."
        fi
        rm -rf "$tmpDir"
      fi
    fi
  '';
in
{
  options.modules.macosCodesign = {
    appBundles = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [
        "/Users/me/Applications/Home Manager Apps/Brave Browser.app"
      ];
      description = "The absolute paths of the app bundles to sign.";
    };

    binaries = mkOption {
      type = types.attrsOf (
        types.submodule (
          { name, config, ... }:
          {
            options = {
              package = mkOption {
                type = types.package;
                description = "The package that provides the binary.";
              };

              wrapper = mkOption {
                type = types.package;
                readOnly = true;
                description = "A package whose binary runs the signed copy.";
              };
            };

            config.wrapper = pkgs.writeScriptBin name ''
              #!/bin/sh
              # The wrapper runs under /bin/sh instead of Nix's bash because TCC
              # charges a process's permissions to the first binary not signed
              # by Apple that it executed. Under Nix's bash, macOS asks to grant
              # Accessibility to bash instead of the signed binary.
              #
              # Until activation has signed a copy, the wrapper falls back to
              # the unsigned binary. Keep this fallback even once the copy
              # exists. The unsigned binary's store path changes the launchd
              # plist whenever the binary changes, and home-manager only reloads
              # agents whose plist changed.
              signed=${escapeShellArg "${codesignDir}/bin/${name}"}
              if [ -x "$signed" ]; then
                exec "$signed" "$@"
              fi
              exec ${escapeShellArg (getExe config.package)} "$@"
            '';
          }
        )
      );
      default = { };
      description = "The binaries to sign with this machine's code-signing certificate.";
    };
  };

  config = mkIf (cfg.binaries != { } || cfg.appBundles != [ ]) {
    assertions = [
      (lib.hm.assertions.assertPlatform "modules.macosCodesign" pkgs
        lib.platforms.darwin
      )
    ];

    home.activation = {
      macosCodesignCertificate = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        if [[ ! -v DRY_RUN ]]; then
          key=${escapeShellArg "${codesignDir}/key.pem"}
          cert=${escapeShellArg "${codesignDir}/cert.pem"}
          # The key is generated here instead of in a derivation because the
          # Nix store is world-readable.
          if [[ ! -f "$key" || ! -f "$cert" ]]; then
            mkdir -p ${escapeShellArg codesignDir}
            (umask 077 && ${openssl} req -x509 -newkey rsa:2048 -nodes -days 36500 \
              -keyout "$key" -out "$cert" -subj "/CN=Home Manager code signing" \
              -addext "keyUsage=critical,digitalSignature" \
              -addext "extendedKeyUsage=critical,codeSigning" \
              -addext "basicConstraints=critical,CA:false" >/dev/null 2>&1)
          fi
        fi
      '';

      macosCodesignBinaries = mkIf (cfg.binaries != { }) (
        lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "macosCodesignCertificate" ]
          ''
            if [[ ! -v DRY_RUN ]]; then
              ${setCertificateVars}
              mkdir -p "$codesignDir/bin" "$codesignDir/sources"
              ${concatStrings (mapAttrsToList signBinary cfg.binaries)}
            fi
          ''
      );

      macosCodesignAppBundles = mkIf (cfg.appBundles != [ ]) (
        lib.hm.dag.entryAfter [ "copyApps" "macosCodesignCertificate" ] ''
          if [[ ! -v DRY_RUN ]]; then
            ${setCertificateVars}
            ${concatMapStrings signAppBundle cfg.appBundles}
          fi
        ''
      );
    };
  };
}
