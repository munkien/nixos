test:
  git add .
  nh os test

switch:
  nh os switch

update:
  nix flake update
  nix run .#write-flake
  nix flake check

# Hosts do not follow main: CI promotes a green main commit to the `deploy`
# branch, and comin on every host polls `deploy`. See README "Deployment".
# Rekey secrets, commit them, run the checks, then push main (CI promotes it to deploy)
deploy:
  #!/usr/bin/env bash
  set -euo pipefail

  if [ "$(git branch --show-current)" != "main" ]; then
    echo "deploy pushes main; switch to main first." >&2
    exit 1
  fi

  agenix rekey -a

  # Commit only the secret paths, and only if rekeying changed something.
  # Anything else staged or modified is left exactly as it was.
  shopt -s nullglob
  secret_paths=(secrets hosts/*/secrets)
  if [ -n "$(git status --porcelain -- "${secret_paths[@]}")" ]; then
    git add -- "${secret_paths[@]}"
    git commit -m "rekey" -- "${secret_paths[@]}"
  fi

  # `nix flake check` evaluates the working tree, `git push` publishes
  # commits. Refuse to go on if they differ, so what is pushed is what was
  # checked. (Untracked files are invisible to the flake and do not count.)
  if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    echo "Uncommitted changes to tracked files; commit or stash them first:" >&2
    git status --short --untracked-files=no >&2
    exit 1
  fi

  nix flake check

  read -r -p "Push to main? CI promotes it to deploy, which all hosts follow [y/N] " answer
  case "$answer" in
    y | Y | yes | Yes) ;;
    *)
      echo "Not pushed."
      exit 1
      ;;
  esac

  git push origin main

# Warning: while the maps are immutable, an unattended comin deploy that adds a user or group fails.
# Lock UID/GID maps against automatic regeneration
protect-maps:
  sudo chattr +i /var/lib/nixos/uid-map /var/lib/nixos/gid-map

# Unprotect UID/GID maps for deployment
unprotect-maps:
  sudo chattr -i /var/lib/nixos/uid-map /var/lib/nixos/gid-map
