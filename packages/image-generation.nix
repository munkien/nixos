{pkgs}: let
  # ---------------------------------------------------------------------------
  # ComfyUI backend (current nixpkgs ComfyUI with ROCm torch)
  #
  # Nixpkgs' ComfyUI package wraps Python 3.14 and its full dependency set, but
  # its torch is CPU-only here. Replace just torch/torchvision/triton with
  # PyTorch's ROCm 7.2 cp314 wheels for the Radeon RX 7800 XT (gfx1101).
  # ---------------------------------------------------------------------------
  comfyPython = pkgs.python314;
  comfyPyPkgs = comfyPython.pkgs;

  comfyTriton = comfyPyPkgs.buildPythonPackage rec {
    pname = "triton-rocm";
    version = "3.8.0";
    format = "wheel";

    src = pkgs.fetchurl {
      url = "https://download.pytorch.org/whl/triton_rocm-3.8.0-cp314-cp314-linux_x86_64.whl";
      hash = "sha256-uyeJBwRNLXGyZNTrogX76h343PBR03tLNENacElx2ZU=";
    };

    dependencies = with comfyPyPkgs; [filelock];
    nativeBuildInputs = [pkgs.autoPatchelfHook pkgs.zlib pkgs.zstd];
    buildInputs = [pkgs.zlib pkgs.zstd];
    autoPatchelfIgnoreMissingDeps = true;
    doCheck = false;
    pythonImportsCheck = ["triton"];
  };

  comfyTorch = comfyPyPkgs.buildPythonPackage rec {
    pname = "torch";
    version = "2.14.1+rocm7.2";
    format = "wheel";

    src = pkgs.fetchurl {
      url = "https://download-r2.pytorch.org/whl/rocm7.2/torch-2.14.1%2Brocm7.2-cp314-cp314-manylinux_2_28_x86_64.whl";
      hash = "sha256-43i6+QugbJiOI0RJeHpv2drGDc2Gnu81z8yVRs0/HxQ=";
    };

    dependencies = with comfyPyPkgs; [
      filelock
      fsspec
      jinja2
      networkx
      setuptools
      sympy
      typing-extensions
      comfyTriton
    ];
    nativeBuildInputs = [pkgs.autoPatchelfHook];
    buildInputs = [pkgs.zlib];
    autoPatchelfIgnoreMissingDeps = true;
    doCheck = false;
    pythonImportsCheck = ["torch"];
  };

  comfyTorchvision = comfyPyPkgs.buildPythonPackage rec {
    pname = "torchvision";
    version = "0.29.1+rocm7.2";
    format = "wheel";

    src = pkgs.fetchurl {
      url = "https://download-r2.pytorch.org/whl/rocm7.2/torchvision-0.29.1%2Brocm7.2-cp314-cp314-manylinux_2_28_x86_64.whl";
      hash = "sha256-2uVXO9uAxpSz6GvRSz8iTy0Moo/aF1jUCbRki8rvmWc=";
    };

    dependencies = [comfyPyPkgs.numpy comfyPyPkgs.pillow comfyTorch];
    doCheck = false;
    pythonImportsCheck = ["torchvision"];
  };

  comfyPythonRocm = comfyPython.override {
    packageOverrides = _: _: {
      torch = comfyTorch;
      torchvision = comfyTorchvision;
      triton-rocm = comfyTriton;
    };
  };

  comfyuiBackend = pkgs.comfyui.override {python3 = comfyPythonRocm;};

  # The Desktop app launches a checkout with its venv's bin/python3. Point that
  # at the same ROCm environment instead of an imperatively-managed venv.
  comfyDesktopPython = pkgs.writeShellScriptBin "comfyui-desktop-python" ''
    export LD_LIBRARY_PATH="/run/opengl-driver/lib:/run/opengl-driver-32/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}:${pkgs.lib.makeLibraryPath [comfyPython]}"
    exec ${comfyuiBackend.passthru.pythonEnv}/bin/python3 "$@"
  '';

  # ---------------------------------------------------------------------------
  # ComfyUI Desktop (official ToDesktop AppImage, pinned version)
  # ---------------------------------------------------------------------------
  comfyDesktopVersion = "1.3.0";
  comfyDesktopAppImage = pkgs.fetchurl {
    name = "comfyui-desktop-2-${comfyDesktopVersion}-x86_64.AppImage";
    url = "https://dl.todesktop.com/241130tqe9q3y/versions/${comfyDesktopVersion}/linux";
    hash = "sha256-AElst6GQ0XJ4nkNRmpHbrZGqgRHIFCfk5TWLUNM1Dtw=";
  };
  comfyDesktopExtracted = pkgs.appimageTools.extract {
    pname = "comfyui-desktop";
    version = comfyDesktopVersion;
    src = comfyDesktopAppImage;
  };
  comfyDesktopIcon = "${comfyDesktopExtracted}/usr/share/icons/hicolor/512x512/apps/comfyui-desktop-2.png";
  comfyuiDesktopUnwrapped = pkgs.appimageTools.wrapType2 {
    pname = "comfyui-desktop";
    version = comfyDesktopVersion;
    src = comfyDesktopAppImage;
    extraPkgs = p:
      with p; [
        libgbm
        libGL
        libxkbcommon
        alsa-lib
      ];
  };
  comfyuiDesktop = pkgs.writeShellScriptBin "comfyui-desktop" ''
    exec ${comfyuiDesktopUnwrapped}/bin/comfyui-desktop "$@"
  '';

  # ---------------------------------------------------------------------------
  # Pony Diffusion V6 XL (official SDXL 6.5 GiB checkpoint, Civitai SHA256)
  # ---------------------------------------------------------------------------
  ponyDiffusionV6XL = pkgs.fetchurl {
    name = "ponyDiffusionV6XL_v6StartWithThisOne.safetensors";
    url = "https://huggingface.co/LyliaEngine/Pony_Diffusion_V6_XL/resolve/main/ponyDiffusionV6XL_v6StartWithThisOne.safetensors";
    hash = "sha256-Z6sv2OxDmomz/tsVzGX1QzavFjx+teTyrMmPCQopsLM=";
  };
in {
  inherit
    comfyuiBackend
    comfyuiDesktop
    comfyDesktopPython
    comfyDesktopVersion
    comfyDesktopIcon
    ponyDiffusionV6XL
    ;
}
