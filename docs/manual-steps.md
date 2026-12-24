# Manual steps

Things this repository cannot do for itself: they need a secret only the owner
has, a click in GitHub, or a decision. Each item says why it is needed, what to
run, and how to tell it worked. Delete an item when it is done.

Commands that use `agenix` are run in the dev shell (`nix develop`, or direnv)
on a machine that has the master identity `~/.ssh/id_ed25519`.

**Adding a secret, in general.** The order matters, because `agenix rekey` only
rekeys secrets that some host's configuration declares, and the flake only sees
files that git tracks:

```bash
agenix edit secrets/services/<name>.age    # opens $EDITOR; creates the file
#   or, from an existing file:  agenix edit -i <plaintext-file> secrets/services/<name>.age
git add secrets/services/<name>.age
# now turn on the option that declares the secret (see the item), then:
agenix rekey -a                            # writes hosts/<host>/secrets/*.age and stages them
git commit                                 # the host change, the source secret and the rekeyed copy
just deploy                                # rekey (no-op now), nix flake check, confirm, push main
```

`just deploy` refuses to run with uncommitted changes to tracked files, so
commit first. After the push, CI promotes the commit to `deploy` and comin
applies it; nothing reaches a host if CI is red.

---

## 0. Fix DNSSEC for munkie.dk (the vhosts are down until this is done)

**Why.** `ha.munkie.dk`, `frigate.munkie.dk`, `authelia.munkie.dk` and `z2m.munkie.dk` do not
resolve on validating resolvers, and Caddy cannot obtain certificates for
them. Checked 2026-12-23:

```console
$ dig NS munkie.dk @1.1.1.1
;; status: SERVFAIL
; EDE: 9 (DNSKEY Missing): (no SEP matching the DS found for munkie.dk.)
```

The `.dk` registry publishes a DS record for the domain, but Cloudflare (the
name servers, `donald`/`karsyn.ns.cloudflare.com`) serves no matching DNSKEY.
That is what a domain looks like when DNSSEC was switched off at Cloudflare
(or the zone was re-created) while the old DS record stayed at the registry.
With validation disabled (`dig +cd`) the zone answers normally, so the records
themselves are fine. Caddy's log on the server shows the consequence:
`could not determine zone for domain "_acme-challenge.authelia.munkie.dk":
unexpected response code 'SERVFAIL'`.

Nothing in this repository can fix it.

**Do.** One of:

- Cloudflare dashboard → munkie.dk → DNS → Settings → DNSSEC → enable, then
  copy the DS record it shows to the registrar (Punktum dk / your registrar's
  self-service) replacing the old one; or
- remove the DS record at the registrar and leave DNSSEC off.

**Worked when.** `dig NS munkie.dk @1.1.1.1` answers `NOERROR` (allow up to a
day for the registry and caches), and on server-home-1
`sudo journalctl -u caddy -f` shows `certificate obtained successfully` for
the four names. Caddy retries by itself; its state is now preserved under
`/persist/var/lib/caddy`, so the certificates survive reboots.

## 1. Log Tailscale back in on pc-anders

**Why.** `tailscale status` on pc-anders prints `Logged out`. The likely cause:
the node used to register as ephemeral, was removed from the tailnet while
offline, and the auth key in `secrets/common/tailscale.age` no longer works.
Nodes are no longer ephemeral, so this should be a one-time repair.

**Do — either** log in interactively (enough for this machine):

```bash
sudo tailscale up --ssh --accept-dns=true
```

and open the URL it prints. The flags are the ones `modules/nixos/tailscale.nix`
uses.

**Or** replace the auth key, which also covers reinstalls and new hosts. In the
Tailscale admin console create a key that is **reusable** and **not ephemeral**,
then:

```bash
agenix edit secrets/common/tailscale.age   # replace the content with the new key
just deploy                                # rekeys, commits the secret paths, checks, pushes
```

Once the deploy has reached pc-anders, `sudo systemctl restart
tailscaled-autoconnect.service` (or a reboot) logs it in with the new key.

**Worked when.** `tailscale status` on pc-anders lists the machine and its
peers instead of `Logged out`, and `ssh server-home-1` works over the tailnet.

## 2. Turn on Gatus alerts (ntfy)

**Why.** Gatus on server-home-1 watches every service declared in
`my.services` (plus ebusd and glances, which listen locally without being
declared there), but tells nobody when one fails. Alerting is written and
switched off (`my.gatus.ntfy.enable`, `common/services/gatus.nix`) because it
needs a secret that does not exist yet. The topic name is the only thing
protecting an ntfy.sh topic, so it is the secret.

**Do.**

```bash
umask 077
echo "NTFY_TOPIC=fleet-$(head -c 24 /dev/urandom | base64 | tr -dc 'a-z0-9')" > /dev/shm/gatus-env
cat /dev/shm/gatus-env                     # note the topic for the app
agenix edit -i /dev/shm/gatus-env secrets/services/gatus-env.age
rm /dev/shm/gatus-env
git add secrets/services/gatus-env.age
```

The file must contain exactly one line, `NTFY_TOPIC=<long random topic>`. Then
in `hosts/server-home-1/default.nix`:

```nix
my.gatus.ntfy.enable = true;
```

Rekey, commit and deploy as described at the top. Subscribe to the topic in the
ntfy app (server `https://ntfy.sh`, the default of `my.gatus.ntfy.url`).

**Worked when.** `curl -d "test" https://ntfy.sh/<topic>` shows up on the
phone (the subscription works), and stopping a monitored service on the server
for a little over three minutes produces an alert, followed by a "resolved"
message once it is started again. Gatus alerts after three failed checks and
resolves after two good ones.

## 3. Turn on backups (restic to Jottacloud)

**Why.** This repository configures no backup of server-home-1 that is switched
on. `common/services/backup.nix` defines a daily restic backup (03:30) of the service state that would hurt to
lose — Home Assistant, Authelia, Zigbee2MQTT, Omada, Mosquitto, matterjs, plus
consistent SQLite snapshots — to `rclone:jottacloud:restic/server-home-1`. It is
switched off (`my.backup.enable`) until its two secrets exist. Frigate
recordings and its local database/cache are deliberately not included.

**Do.** The repository password:

```bash
umask 077
head -c 32 /dev/urandom | base64 > /dev/shm/restic-password
agenix edit -i /dev/shm/restic-password secrets/services/restic-password.age
```

**Before deleting `/dev/shm/restic-password`, store a copy of the password
somewhere that is not the server** (password manager, paper). Without it the
backup cannot be read, and the only other copy is on the machine the backup
exists to replace.

The rclone remote. It must be named `jottacloud`:

```bash
nix shell nixpkgs#rclone -c rclone config --config /dev/shm/rclone.conf
#   n) new remote, name: jottacloud, storage: jottacloud, then follow the login
agenix edit -i /dev/shm/rclone.conf secrets/services/rclone-jottacloud.age
rm /dev/shm/restic-password /dev/shm/rclone.conf
git add secrets/services/restic-password.age secrets/services/rclone-jottacloud.age
```

Then in `hosts/server-home-1/default.nix`:

```nix
my.backup.enable = true;
```

Rekey, commit and deploy as described at the top.

**About the rclone config.** Jottacloud rotates its refresh token every time
rclone renews the session, and rclone has to write the new token back. The
agenix copy is read-only, so it is used only once: `restic-rclone-seed.service`
copies it to `/var/lib/restic-rclone/rclone.conf` (preserved under `/persist`)
if that file does not exist yet, and restic works from that copy from then on.
Two consequences: the token in the agenix secret goes stale after the first
renewal, and updating the secret later changes nothing while the working copy
exists. To log in again, redo `rclone config`, update the secret, deploy, and
delete `/var/lib/restic-rclone/rclone.conf` on the server so it is seeded anew.

**Worked when.** On server-home-1, after the deploy:

```bash
sudo systemctl start restic-backups-services.service
journalctl -u restic-backups-services.service -e      # ends without an error
sudo restic-services snapshots                        # lists one snapshot
sudo restic-services restore latest --target /tmp/restore-test \
  --include /persist/var/lib/mosquitto
sudo ls -R /tmp/restore-test | head                   # the files are there
sudo rm -rf /tmp/restore-test
systemctl list-timers restic-backups-services.timer   # next run is scheduled
```

`restic-services` is the wrapper the NixOS restic module installs with the
repository, password file and rclone config already set. A backup that has
never been restored from is a hope, not a backup — do the test restore.

## 4. Protect `main`/`deploy` on GitHub and sign every promoted commit

**Why.** Every host builds and activates, as root, whatever `deploy` points at,
and comin now verifies that the commit is SSH-signed by the owner key in
`keys/allowed_signers` (`modules/nixos/comin.nix`). That blocks an unsigned
commit pushed with a leaked token, but only if the GitHub rules actually keep
`deploy`/`main` under the owner's control:

- The ruleset "Protect deploy branch" (created 2026-12-23) blocks deleting and
  force-pushing `deploy`, but anyone with write access (or a leaked token) can
  still fast-forward it directly and skip CI.
- `main` has one ruleset ("Copilot review for default branch": no deletion, no
  force-push) but no required status checks and no required signatures.
- Nothing covers `testing-*`. comin's implicit `testing-<host>` branch is now
  disabled in `modules/nixos/comin.nix` (`branches.testing.name = ""`), so it no
  longer deploys such a branch; the rulesets below still keep the refs closed.

**Do.** GitHub → repository → Settings → Rules → Rulesets → "Protect deploy
branch":

- Enable *Restrict updates* as well.
- The `promote` job pushes with the workflow's `GITHUB_TOKEN`, so the rule must
  still let GitHub Actions through (bypass list). Whether GitHub offers that
  for this repository has not been checked; if it does not, the job needs a
  different credential and the workflow has to change with it. Until then,
  leave *Restrict updates* off, or promotion stops working.

Consider, separately:

- A rule on `main` requiring the jobs of "Fleet checks" (`flake-check` and
  `build-servers (server-home-1)`) before a pull request can be merged. That
  makes the gate apply to the lock-update PR as well. Do **not** require pull
  requests for every change unless `just deploy`, which pushes to `main`
  directly, is changed to match.
- *Require signed commits* on `main` and `deploy` (defense in depth; comin
  already rejects unsigned commits). If GitHub does not yet know the signing
  keys as signing keys, add `~/.ssh/id_ed25519.pub` (owner) and
  `~/.ssh/id_ed25519_ai_signing.pub` (AI) under GitHub → Settings → SSH and GPG
  keys → New SSH key → *Signing Key*. Do **not** add GitHub's web-flow key or
  a bot key to `keys/allowed_signers`: it allows the owner's personal SSH key
  (`~/.ssh/id_ed25519`, same as `users/munkien/userkey.pub`) and the
  no-passphrase AI signing key (`ai-signing@munkien`), which is a Signing Key
  only and not the repo deploy key used for pushing.
- A ruleset on `testing-*` restricting creation/update to the owner even
  though comin no longer follows those refs.

**Merge lock-update PRs with a signed commit.** The auto-merge workflow has
been removed: GitHub's merge API creates a bot/web-flow merge commit, which is
unsigned from comin's point of view and therefore not deployed. Fetch
`automation/flake-update` locally and merge it into `main` with a signed merge,
rebase or cherry-pick (`git merge --no-ff -S automation/flake-update` or
rebase and commit), then push `main` so CI promotes the signed commit. Never
resolve this by trusting the web-flow key.

**Worked when.** From a workstation, `git push origin HEAD:deploy` is rejected;
`git log --show-signature -1 origin/main` shows a good SSH signature from the
key in `keys/allowed_signers`; and after the next ordinary push to `main` the
`promote` job is still green, `git ls-remote origin main deploy` shows the same
commit for both, and on the hosts `comin status` reports the selected commit
as `signed by munkien@gmail.com`.

## 5. Turn on the pinned Zigbee network identity (requires re-pairing)

**Why.** The Zigbee network key is not pinned yet: on server-home-1,
`/var/lib/zigbee2mqtt/configuration.yaml` has no `network_key`, and NixOS
rewrites that file from the Nix settings (`common/services/zigbee2mqtt.nix`)
at every start, so the network runs on Zigbee2MQTT's built-in default key.
`my.zigbee2mqtt.pinNetwork` is prepared but off by default. Turning it on
changes the network key, so every Zigbee device has to be re-paired.

**Do.**

1. Take a copy of `/var/lib/zigbee2mqtt` on server-home-1 first.
2. Generate 16 random bytes as a YAML list and add it to the secrets file
   (`agenix edit secrets/services/zigbee2mqtt-secrets.age`, next to
   `mqtt_password`):

   ```bash
   python3 -c 'import secrets; print([secrets.randbelow(256) for _ in range(16)])'
   ```

   ```yaml
   network_key: [1, 2, ...]   # the 16 numbers from the command
   ```

   Zigbee2MQTT only resolves the `!<file> <key>` form for `network_key`; it
   rejects it for `pan_id`/`ext_pan_id`. Those two are not secret (they are
   broadcast in beacons), so they are Nix options on the same setting.
3. In `hosts/server-home-1/default.nix`, turn it on (and optionally change
   the PAN IDs to a fresh identity; the defaults are Zigbee2MQTT's own):

   ```nix
   my.zigbee2mqtt.pinNetwork = {
     enable = true;
     # panId = 4660;                                   # 0x1234, decimal
     # extPanId = [1 2 3 4 5 6 7 8];
   };
   ```

   Then rekey, commit the secret and the host change, and `just deploy`.

4. Re-pair the devices. If old pairings survive, clear the coordinator and
   re-add them following Zigbee2MQTT's "change network key" instructions.

**Worked when:** after a restart, Zigbee2MQTT's log shows it forming the
network with the configured key and re-paired devices report in.

## 6. Check the CI runner after the next `sudo ci-runner on` (pc-anders)

**Why.** `modules/nixos/ci-runner.nix` changed in ways that only a real run
exercises: the Actions runner is pinned and its checksum verified in the image
build, a VM that dies young is restarted with a growing delay, and the image
success marker is written differently. None of it has been run since.

**Do.**

```bash
sudo ci-runner on
journalctl -fu ci-runner-image      # only if an image is (re)built
sudo ci-runner status
```

Then let one real job run on it.

**Worked when.**

- The image build passes the `sha256sum -c` of the runner tarball and ends
  with the image in place (`/scratch/ci-runner/image/base.qcow2`); a failed
  build keeps the old image.
- A runner registers with the organisation and takes the job, the VM powers
  off afterwards, and the next VM starts within a few seconds. The restart
  delay only grows (5 s, 13 s, 34 s, 1.5 min, 4 min, then every 10 min) when a
  VM dies within 60 s; a VM that lived 60 s resets it, and so does
  `ci-runner on`.
- `systemctl list-timers ci-runner-image-refresh.timer` shows the daily check
  that rebuilds an image older than a week while the runners are on.

**Recurring.** `my.ciRunner.runnerVersion` and `runnerSha256` (defaults in the
module) must be bumped when
[actions/runner](https://github.com/actions/runner/releases) releases: GitHub
stops sending jobs to runners that fall too far behind. The SHA-256 is in the
release notes; the image build fails on a mismatch.

## 7. Delete two stray state directories

**Why.** Leftovers that nothing reads:

- server-home-1: `/persist/var/lib/homeasisstant` (a typo) next to the real
  `/persist/var/lib/homeassistant`.
- both hosts: `/persist/var/lib/vector`, unused now that Vector is removed.
  The old Vector module was fleet-wide and briefly preserved this directory on
  every host, so check pc-anders and server-home-1 before deleting.

**Do.** Look first, then delete:

```bash
sudo ls -la /persist/var/lib/homeasisstant     # server-home-1
sudo rm -rf /persist/var/lib/homeasisstant

sudo ls -la /persist/var/lib/vector            # pc-anders and server-home-1
sudo rm -rf /persist/var/lib/vector
```

**Worked when.** The directories are gone and Home Assistant is still running
(`systemctl status homeassistant`).

## 8. Watch the first automatic lock update, close the old bot PR

**Why.** The nightly workflow (`.github/workflows/main.yml`) opens or refreshes
a pull request from `automation/flake-update` and dispatches Fleet checks on
it. Auto-merge is removed because a GitHub merge commit is unsigned and comin
rejects it, so a green pull request waits for you to merge it locally with a
signed commit. None of this has run since that change, so the first night is
the test.

**Do.** The morning after, check `gh run list --limit 10`. A red Fleet checks
run on `automation/flake-update` leaves the pull request open: fix it or wait
for the next night. If `check-flake-file` is red, the fix is in the README
under "`check-flake-file` and lockfile flattening". If the run is green, fetch
the branch and merge it into `main` with a signed commit, then push `main`.
If a branch rule blocks the push, run `gh workflow run checks.yml --ref main`
after the push, or merge with the rule satisfied.

The old bot pull request #32 (branch `update_flake_lock_action`) comes from the
previous workflow and can be closed, and its branch deleted:

```bash
gh pr close 32 --delete-branch
```

**Worked when.** `gh pr list` shows at most one open "Update Nix flake inputs"
pull request, from `automation/flake-update`.

## 9. Test manual rollback on the systemd-boot menu

**Why.** Automatic rollback is disabled because boot counting cannot coexist
with comin, so selecting an older generation from the systemd-boot menu is the
only fallback. VM boot tests are blocked by the hardcoded disk UUIDs in
`hosts/*/filesystem.nix`, and evaluation assertions only prove the menu limits
and timeout are configured. The actual selection path needs one real boot to
verify.

**Do.** On each host (`pc-anders` and `server-home-1`), at the machine's
keyboard and monitor — `server-home-1` is headless and has no remote boot-menu
access — after a few deploys so more than one generation exists:

1. Before rebooting, check that the menu has entries and a usable timeout:

   ```bash
   sudo ls /boot/loader/entries | wc -l        # should be > 1, up to 30
   sudo bootctl list                           # lists the retained generations
   sudo cat /boot/loader/loader.conf           # timeout 5
   readlink /run/current-system                # currently booted generation
   ```

2. Reboot, and at the systemd-boot menu use the arrow keys to pick the
   generation immediately before the default one, then press Enter.
3. After login, confirm the chosen generation actually booted:

   ```bash
   readlink /run/current-system
   nixos-rebuild list-generations              # marks the booted generation
   ```

   The `/run/current-system` path must be different from the one recorded in
   step 1 (or match the older entry listed by `bootctl list`), and
   `systemctl status systemd-bless-boot` must not be failed.
4. Reboot again without touching the menu to return to the default (newest)
   generation, then confirm `readlink /run/current-system` is back to the
   newest path from step 1 and the host is healthy.

**Worked when.** The menu lists the retained generations (up to 30), selecting
an older entry boots it, the next unselected boot returns to the newest
generation, and no boot or switch reports a failed `systemd-bless-boot` unit.

## 10. Verify bcachefs replication on the live pools

**Why.** CI can evaluate the declared replication policy in
`hosts/*/filesystem.nix`, but not whether the running bcachefs pool accepted it.
The server's activation script and pc-anders' delayed service apply the options
after boot; a typo or a target label with no matching device is otherwise
silent because the commands are wrapped in `|| true`.

**Do.** After the next deploy has applied the options on each host (on
`pc-anders`, wait for `bcachefs-infrastructure.timer` / the 120s post-boot
delay):

```bash
systemctl status bcachefs-infrastructure.service
sudo bcachefs fs usage -f replicas /mnt/bcachefs
```

Check that metadata/data replication matches the host's declared policy:
`pc-anders` metadata 2 on SSD, data 2 for `/home`, `/persist` and `/nix`, data
1 for `/scratch` and `/var/log`; `server-home-1` metadata 2, data 2 for
`/persist` and `/nix`, data 1 for `/media`. New writes and background reconcile
spread existing extents over time, so run the command after some normal use
rather than expecting every historical extent to change instantly.

**Worked when.** The infrastructure unit is clean (no failed status) and
`bcachefs fs usage -f replicas` shows the expected replica counts for both
metadata and data on each pool.
