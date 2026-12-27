{pkgs}: let
  # Ahwoo desktop client (Neutrino beta). Upstream ships a bootstrapper
  # tarball; the bootstrapper fetches and updates the client payload under
  # $XDG_DATA_HOME/Ahwoo/Client on first launch, like Steam fetches its runtime
  # and games into user state.
  version = "2026.12.49.1885";

  runtimeLibs = with pkgs; [
    alsa-lib
    atk
    cairo
    dbus
    fontconfig
    freetype
    gdk-pixbuf
    glib
    gtk3
    icu
    libGL
    libICE
    libSM
    libX11
    libXcursor
    libXext
    libXfixes
    libXi
    libXrandr
    libgbm
    libsecret
    libxkbcommon
    openssl
    pango
    stdenv.cc.cc.lib
    vulkan-loader
    wayland
    zlib
  ];
in {
  ahwoo = pkgs.stdenvNoCC.mkDerivation {
    pname = "ahwoo";
    inherit version;
    sourceRoot = ".";

    src = pkgs.fetchurl {
      name = "Ahwoo-${version}.tar.gz";
      url = "https://install.ahwoo.com/linux-x64/tar/Ahwoo.tar.gz";
      hash = "sha256-Htr7+iFL1HRV46A4NfJ5dbcAsdGUo+YiP/zV+cjJh1A=";
    };

    nativeBuildInputs = [
      pkgs.autoPatchelfHook
      pkgs.makeWrapper
    ];

    buildInputs = runtimeLibs;

    # The tarball contains the bootstrapper, its update service and the
    # tarball applier. They are self-contained .NET binaries that dlopen ICU,
    # SSL and Avalonia's X11/GL stack at runtime; LD_LIBRARY_PATH via the
    # wrapper covers those, and autoPatchelf fixes the ELF interpreter/rpath.
    installPhase = ''
      runHook preInstall
      mkdir -p "$out/share"
      cp -a ahwoo "$out/share/ahwoo"
      chmod +x "$out/share/ahwoo/ahwoo" \
        "$out/share/ahwoo/Service/ahwoo_service" \
        "$out/share/ahwoo/libexec/ahwoo_tarball_update_applier"

      makeWrapper "$out/share/ahwoo/ahwoo" "$out/bin/ahwoo" \
        --prefix LD_LIBRARY_PATH : "/run/opengl-driver/lib:/run/opengl-driver-32/lib:${pkgs.lib.makeLibraryPath runtimeLibs}" \
        --prefix PATH : "${pkgs.lib.makeBinPath [pkgs.xdg-utils]}" \
        --set AHWOO_DISABLE_BOOTSTRAPPER_SELF_UPDATE 1
      runHook postInstall
    '';

    meta = {
      description = "Ahwoo desktop client bootstrapper";
      homepage = "https://ahwoo.com/";
      license = pkgs.lib.licenses.unfree;
      mainProgram = "ahwoo";
      platforms = ["x86_64-linux"];
      sourceProvenance = [pkgs.lib.sourceTypes.binaryNativeCode];
    };
  };

  ahwooIcon = pkgs.fetchurl {
    name = "ahwoo.png";
    url = "https://neutrino.ahwoo.com/favicon.png";
    hash = "sha256-G9kv0z0p3m+hvzfek4bu828AMQ58gMvCRgn2M3iO5q8=";
  };
}
