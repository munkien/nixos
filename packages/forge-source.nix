{
  stdenv,
  fetchFromGitHub,
  dos2unix,
  findutils,
}: let
  # Copied from inputs.stable-diffusion-webui-nix/source/forge/raw.nix. The
  # google_blockly_prototypes repository was removed from lllyasviel's account;
  # the fork below still carries the exact commit the pinned Forge revision
  # expects, with identical contents (same archive hash). The patch moves
  # Forge's config_states into --data-dir so the read-only store checkout is
  # never written to.
  extraRepos = {
    assets = fetchFromGitHub {
      owner = "AUTOMATIC1111";
      repo = "stable-diffusion-webui-assets";
      rev = "6f7db241d2f8ba7457bac5ca9753331f0c266917";
      hash = "sha256-gos24/VHz+Es834ZfMVdu3L9m04CR0cLi54bgTlWLJk=";
    };

    huggingfaceGuess = fetchFromGitHub {
      owner = "lllyasviel";
      repo = "huggingface_guess";
      rev = "84826248b49bb7ca754c73293299c4d4e23a548d";
      hash = "sha256-kL430JmKSriqYJgdhPdquf2qu4Qkb9riGeJLMor4XxA=";
    };

    googleBlockly = fetchFromGitHub {
      owner = "parsee-mizuhashi";
      repo = "google_blockly_prototypes";
      rev = "1e98997c7fedaf5106af9849b6f50ebe5c4408f1";
      hash = "sha256-e2T1NH+gyt0K1Vx+i8vU5xxiZEC2BC4t7didU3juRRg=";
    };

    blip = fetchFromGitHub {
      owner = "salesforce";
      repo = "BLIP";
      rev = "48211a1594f1321b00f14c9f7a5b4813144b2fb9";
      hash = "sha256-0IO+3M/Gy4VrNBFYYgZB2CzWhT3PTGBXNKPad61px5k=";
    };
  };

  additionalRequirements = [
    # Usually installed when launching the WebUI
    {
      name = "clip";
      spec = "https://github.com/openai/CLIP/archive/d05afc436d78f1c48dc0dbf8e5980a9d471f35f6.zip";
    }

    # Required by the stable diffusion model, no idea where it comes from usually
    {
      name = "timm";
      spec = "0.9.16";
    }

    # Installed from modules_forge/bnb_installer.py
    {
      name = "bitsandbytes";
      spec = "0.45.3";
    }

    # Reported as missing in https://github.com/Janrupf/stable-diffusion-webui-nix/issues/7
    {name = "ultralytics";}

    # Required by ControlNet
    {name = "joblib";}
  ];
in
  stdenv.mkDerivation {
    name = "stable-diffusion-webui-forge";

    src = fetchFromGitHub {
      owner = "lllyasviel";
      repo = "stable-diffusion-webui-forge";
      rev = "ab9c2e2b2741c549092b8e4e5fa2b0d9aed838ce";
      hash = "sha256-aE3P6NNJeZfz1e8cx645COb8X/kHWFTBrh4FQO99w+o=";
    };

    patches = [
      ./forge-move-config-states.patch
    ];

    unpackPhase = ''
      runHook preUnpack

      unpackFile $src
      sourceRoot="source"

      # Make sources writeable so we can copy in the other repositories
      chmod -R u+w -- "$sourceRoot"

      mkdir -p $sourceRoot/repositories
      cp -r ${extraRepos.assets} $sourceRoot/repositories/stable-diffusion-webui-assets
      cp -r ${extraRepos.huggingfaceGuess} $sourceRoot/repositories/huggingface_guess
      cp -r ${extraRepos.googleBlockly} $sourceRoot/repositories/google_blockly_prototypes
      cp -r ${extraRepos.blip} $sourceRoot/repositories/BLIP

      chmod -R u+w -- "$sourceRoot"

      # Convert all files to LF line endings so patches apply properly
      for f in $(${findutils}/bin/find "$sourceRoot" -name '*.py'); do
        if [[ -f "$f" ]]; then
          ${dos2unix}/bin/dos2unix "$f"
        fi
      done

      runHook postUnpack
    '';

    installPhase = ''
      cp -r . "$out"
    '';

    passthru = {
      inherit additionalRequirements;
    };
  }
