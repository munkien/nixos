{
  pkgs,
  inputs,
}: let
  # ---------------------------------------------------------------------------
  # Forge WebUI with ROCm PyTorch
  #
  # The upstream stable-diffusion-webui-nix flake already solves the hard part
  # of Forge: it seals the exact 2025-06 PyPI dependency set (cp312 wheels) into
  # a Nix Python environment and patches Forge to keep its mutable data under
  # --data-dir. Its CUDA package is not usable on pc-anders' Radeon, so we reuse
  # its source/requirements builders with our own install-instructions JSON:
  # the same versions, except torch/torchvision (and triton-rocm) come from
  # PyTorch's ROCm 7.1 wheel index. CUDA-only wheels (nvidia-*, xformers) are
  # dropped so the closure stays ROCm-only.
  # ---------------------------------------------------------------------------
  sd = inputs.stable-diffusion-webui-nix;
  sdPkgs = pkgs.extend sd.overlays.default;

  forgeSource = sdPkgs.callPackage ./forge-source.nix {};

  forgeWebuiPkgs = {
    type = "stable-diffusion-webui-derivation";
    source = forgeSource;
    python = pkgs.python312;
    installInstructions = ./forge-install-instructions-rocm.json;
    requirementsFileName = "requirements_versions.txt";
    additionalRequirements = [];
    additionalPipArgs = [];
    additionalBuildRequirements = [];
    additionalBuildInputs = [];
  };

  forgeRequirements = sdPkgs.callPackage "${sd}/requirements/default.nix" {
    webuiPkgs = forgeWebuiPkgs;
    inherit (sdPkgs) python-flexseal;
  };

  forgeRequirementPkgs = forgeRequirements.requirementPkgs.overrideScope (
    _final: prev: {
      # scikit-image 0.21.0 predates cp312 wheels and fails to compile against
      # current pythran (template depth). Use the cp312 wheel of 0.22.0 (still
      # built against NumPy 1.x) and undo upstream's sdist-only build fixup.
      scikit-image = prev.scikit-image.overridePythonAttrs (_old: {
        format = "wheel";
        postPatch = "";
        build-system = [];
      });

      # Upstream's fixup for the ROCm Triton wheel is keyed on
      # `pytorch-triton-rocm`; our sealed instruction uses the wheel's own
      # `triton-rocm` name, so apply the same archive/lib dependency fixups.
      triton-rocm = prev.triton-rocm.overridePythonAttrs (old: {
        dependencies = (old.dependencies or []) ++ [pkgs.zlib pkgs.zstd pkgs.xz pkgs.bzip2];
      });

      # torchvision's cp312 wheel links libamdhip64.so.7, but PyTorch's wheel
      # ships that file as libamdhip64.so (its SONAME is the .so.7). Ignore it
      # during patchelf; the wrapper below provides the SONAME symlink at
      # runtime via LD_LIBRARY_PATH.
      torchvision = prev.torchvision.overridePythonAttrs (_old: {
        autoPatchelfIgnoreMissingDeps = ["libamdhip64.so.7"];
      });

      # The CUDA-optimized bitsandbytes wheel links CUDA 12 libraries not in
      # its fixup allowlist; it is optional for Forge and not used on ROCm.
      bitsandbytes = prev.bitsandbytes.overridePythonAttrs (_old: {
        autoPatchelfIgnoreMissingDeps = true;
      });
    }
  );

  forgePython = forgeRequirementPkgs.webui-python-env;

  # libamdhip64.so in the ROCm torch wheel has SONAME libamdhip64.so.7; give
  # torchvision's loader a directory containing the name it looks for.
  forgeTorchSonameLibs = pkgs.runCommand "forge-torch-sonames" {} ''
    mkdir -p $out
    ln -s ${pkgs.lib.getLib forgeRequirementPkgs.torch}/libamdhip64.so $out/libamdhip64.so.7
  '';

  # `propagateLib` moves torch's .so files to the lib output but leaves the
  # rocBLAS/hipBLASLt kernel data next to the Python package; point their
  # loaders at the original directories.
  forgeTorchLib = "${forgeRequirementPkgs.torch}/${pkgs.python312.sitePackages}/torch/lib";

  forgeWebui = pkgs.writeShellScriptBin "forge-webui" ''
    set -eu

    prog_args=("$@")
    data_dir="''${XDG_DATA_HOME:-$HOME/.local/share}/stable-diffusion-webui-forge"
    has_data_dir=false
    for arg in "$@"; do
      case "$arg" in
        --data-dir|--data-dir=*) has_data_dir=true ;;
      esac
    done

    if [ "$has_data_dir" = false ]; then
      # Forge's --gradio-allowed-path rejects dot-directories such as
      # ~/.local, so pass the real data dir through a dot-free runtime symlink
      # (the same workaround upstream stable-diffusion-webui-nix uses).
      runtime_dir="''${XDG_RUNTIME_DIR:-/tmp}"
      link_dir="$runtime_dir/forge-webui-data"
      mkdir -p "$data_dir" "$runtime_dir"
      rm -f "$link_dir"
      ln -s "$data_dir" "$link_dir"
      prog_args+=("--data-dir" "$link_dir")
    fi

    # Forge treats an explicit server name as non-local and disables extension
    # install/update unless --enable-insecure-extension-access is also passed.
    prog_args+=("--server-name" "127.0.0.1")
    prog_args+=("--gradio-allowed-path" "${forgeSource}")

    export LD_LIBRARY_PATH="${forgeTorchSonameLibs}:/run/opengl-driver/lib:/run/opengl-driver-32/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}:${pkgs.lib.makeLibraryPath [pkgs.python312]}"
    export ROCBLAS_TENSILE_LIBPATH="${forgeTorchLib}/rocblas/library"
    export HIPBLASLT_TENSILE_LIBPATH="${forgeTorchLib}/hipblaslt/library"

    cd ${forgeSource}
    exec ${forgePython}/bin/python ${forgeSource}/webui.py "''${prog_args[@]}"
  '';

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
    forgeWebui
    comfyuiBackend
    comfyuiDesktop
    comfyDesktopPython
    comfyDesktopVersion
    comfyDesktopIcon
    ponyDiffusionV6XL
    ;
}
