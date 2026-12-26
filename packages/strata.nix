{pkgs}: let
  # Strata desktop app (official Linux AppImage, pinned release) and the
  # self-contained Terminal/Control archive used for `strata launch` and
  # `strata connect`.
  strataVersion = "0.2.44";
  strataControlVersion = "0.1.96";

  strataDesktopAppImage = pkgs.fetchurl {
    name = "Strata-${strataVersion}-linux-x86_64.AppImage";
    url = "https://github.com/Niko1221/Strata/releases/download/v${strataVersion}/Strata-${strataVersion}-linux-x86_64.AppImage";
    hash = "sha256-h8VgEL8X8Z3cZAqIr563XP/R+gam26+0DBE69diq9Hs=";
  };

  strataDesktopExtracted = pkgs.appimageTools.extract {
    pname = "strata-desktop";
    version = strataVersion;
    src = strataDesktopAppImage;
  };

  strataDesktopIcon = "${strataDesktopExtracted}/usr/share/icons/hicolor/512x512/apps/strata-desktop.png";

  strataDesktop = pkgs.appimageTools.wrapType2 {
    pname = "strata-desktop";
    version = strataVersion;
    src = strataDesktopAppImage;
    extraPkgs = p:
      with p; [
        libgbm
        libGL
        libxkbcommon
        alsa-lib
      ];
  };

  strataTerminal = pkgs.stdenvNoCC.mkDerivation {
    pname = "strata";
    version = strataVersion;

    src = pkgs.fetchurl {
      name = "strata-control-${strataControlVersion}-linux-x86_64.tar.gz";
      url = "https://github.com/Niko1221/Strata/releases/download/v${strataVersion}/strata-control-${strataControlVersion}-linux-x86_64.tar.gz";
      hash = "sha256-RO1lfSk30Yww2TRhZCnrgEVbACLOf5ywHcdxmmW/3Ig=";
    };

    dontUnpack = true;

    nativeBuildInputs = [pkgs.autoPatchelfHook];
    buildInputs = with pkgs; [
      stdenv.cc.cc.lib
      zlib
      openssl
      libffi
    ];
    # Optional stdlib crypt module; nothing in Strata uses it and nixpkgs'
    # libxcrypt only ships the .so.2 ABI.
    autoPatchelfIgnoreMissingDeps = ["libcrypt.so.1"];

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/share/strata" "$out/bin"
      tar -xzf "$src" -C "$out/share/strata"
      ln -s ../share/strata/bin/strata "$out/bin/strata"
      runHook postInstall
    '';

    meta = {
      description = "Strata Terminal and Control bundle for local AI models";
      homepage = "https://github.com/Niko1221/Strata";
      license = pkgs.lib.licenses.mit;
      mainProgram = "strata";
      platforms = ["x86_64-linux"];
      sourceProvenance = [pkgs.lib.sourceTypes.binaryNativeCode];
    };
  };
in {
  inherit
    strataDesktop
    strataDesktopIcon
    strataDesktopExtracted
    strataTerminal
    strataVersion
    strataControlVersion
    ;
}
