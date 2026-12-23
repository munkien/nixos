# Agent instructions

- Respond only in English or Danish. Do not answer in other languages (e.g. Norwegian or Swedish).
- Always remember to commit and push your changes.
- Run `nix flake check` before committing. New files are invisible to it until they are `git add`ed.
- Push to `main` only. Never push to `deploy`: CI moves it when the checks pass, and the hosts deploy from it (README section 6).
- You cannot create or rekey secrets (the master key needs the owner's passphrase). Declare the secret, tell the owner which file to create, and do not push a commit that references a secret file that does not exist yet.
- Adding a service or a host: follow the checklists at the top of `README.md`. Things only the owner can do go in `docs/manual-steps.md`.
