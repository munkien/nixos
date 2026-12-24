# Sikkerhedsreview: NixOS-flåden (`/home/munkien/nixos`)

Reviewet på HEAD `fb37683` (main, rent working tree), 2026-12-23. Ingen filer er ændret under reviewet.

---

## 1. Kort resumé

Hvert fund er tjekket af tre uafhængige verifiers. Severity nedenfor er verifiernes konsensus (flertal eller median af deres `adjusted_severity`), så den er ofte lavere end finderens oprindelige bud.

| Severity | Antal |
|---|---|
| Kritisk | 0 |
| Høj | 1 |
| Medium | 7 |
| Lav | 11 |
| Info | 2 |
| **Bekræftet i alt** | **21** |
| Afvist | 4 |

**Vigtigste pointer:**
- **Paseo-daemonen på `server-home-1` er det eneste høj-fund.** Den lytter uden password på `0.0.0.0:6767`, og porten er åben på alle interfaces. Den giver uautentificeret kodekørsel som `munkien`, og passwordless sudo gør det til root på den host, der har alle agenix-secrets.
- **Den største klynge medium-fund handler om deploy-kæden.** comin aktiverer alt på `deploy` og `testing-<host>` som root uden signaturtjek. Samtidig kører det natlige flake-update-job frisk upstream-kode, mens et skrivetoken ligger i `.git/config`.
- **Flere fund forstærker hinanden.** Passwordless sudo, `tailscale0` som trusted interface, rootful podman-socket og `trusted-users = @wheel` gør, at næsten enhver kodekørsel som `munkien` bliver root på begge hosts.

**Tre handlinger med størst effekt:**
1. Bind Paseo til loopback eller Tailscale og kræv et password.
2. Slå commit-signaturtjek til i comin, og beskyt `deploy`, `main` og `testing-*` med rulesets.
3. Giv Zigbee2MQTT-frontenden auth (`auth_token`), bind den til loopback og læg den bag Caddy og Authelia.

---

## 2. Bekræftede fund

### HØJ

#### H1. Paseo agent-daemon lytter på 0.0.0.0:6767 uden password, og porten er åben på alle interfaces (uautentificeret RCE som munkien, derefter root)
- **Fil:** `hosts/server-home-1/default.nix:54` (listen), `:97` (`paseo.ports = [6767]`). Relateret: `modules/nixos/services.nix:117`, `modules/home/paseo.nix`.
- **Severity:** Høj. Finder sagde kritisk, alle tre verifiers sagde høj.
- **Evidens:**
  - `listen = "0.0.0.0:6767";` og `paseo.ports = [6767];`.
  - `services.nix:117` lægger alle `my.services.*.ports` i den globale `networking.firewall.allowedTCPPorts`. Det gælder alle interfaces og både IPv4 og IPv6.
  - `modules/home/paseo.nix` sætter kun `PASEO_HOME`, `PASEO_LISTEN` og `PASEO_HOSTNAMES`. Der er ingen `PASEO_PASSWORD` og ingen `EnvironmentFile`.
  - I paseo 0.21.3 (`session-admission-auth.js`) giver manglende `passwordHash` owner-adgang med `authMethod: "unprotected"`.
  - Host-allowlisten accepterer altid IP-literals, og en request helt uden `Host`-header springer checket over.
  - Kommentaren i linje 48-51 kalder LAN-eksponeringen "a deliberate choice" men erkender, at allowlisten "is not authentication".
  - `wheelNeedsPassword = false` og `linger = true` gør adgangen root-ækvivalent og holder daemonen kørende fra boot.
- **Trusselsscenarie:**
  - Enhver der kan nå TCP 6767, bliver lukket ind som owner uden credentials. Det gælder LAN- og IoT-enheder, et kompromitteret kamera, et gæstenet uden isolation, alle tailnet-peers og muligvis internettet via IPv6 eller et port-forward.
  - Derfra kan angriberen starte agents og terminaler som `munkien` og køre `sudo` uden password.
  - Resultatet er root på serveren med agenix-identiteten og alle secrets: Authelia, Cloudflare-token, MQTT, kameraer og host-SSH-nøglen.
  - Den eneste mulige mitigering er et password sat i hånden i `~/.paseo`. Repoet hverken deklarerer eller verificerer det.
- **Anbefalet fix:**
  ```nix
  # hosts/server-home-1/default.nix
  my.user.paseo = {
    enable = true;
    listen = "127.0.0.1:6767";   # brug relay, `tailscale serve` eller en SSH-tunnel
    # ...
  };
  # Fjern: paseo.ports = [6767];
  # tailscale0 er allerede trusted. Ønskes LAN-adgang, så scope det til et interface:
  # networking.firewall.interfaces.<lan-if>.allowedTCPPorts = [6767];

  # Password fra agenix (fil med PASEO_PASSWORD=..., owner munkien, mode 0400)
  age.secrets.paseo-env = { rekeyFile = ./secrets/paseo-env.age; owner = "munkien"; mode = "0400"; };

  # modules/home/paseo.nix
  systemd.user.services.paseo.Service.EnvironmentFile = osConfig.age.secrets.paseo-env.path;
  ```
  Tilføj også en fleet-assertion, fx i `flake-parts/tests.nix` eller i paseo-modulet:
  ```nix
  assertions = [{
    assertion = (lib.hasPrefix "127.0.0.1" cfg.listen) || cfg.passwordFile != null;
    message = "my.user.paseo.listen er ikke loopback; et passwordFile (agenix) er påkrævet.";
  }];
  ```

---

### MEDIUM

#### M1. Zigbee2MQTT 2.x-frontenden på 0.0.0.0:8321 har ingen `auth_token`, og porten er åben i den globale firewall (uautentificeret enhedskontrol og JS-kodekørsel)
- **Fil:** `common/services/zigbee2mqtt.nix:31`. Port åbnes i `hosts/server-home-1/default.nix:100`.
- **Severity:** Medium. Verifiers sagde høj, medium og medium.
- **Evidens:**
  - `frontend = { port = 8321; };`. Den evaluerede `settings.frontend` er præcis `{"port":8321}`, uden `auth_token` og uden `host`.
  - Pakken er zigbee2mqtt 2.14.3.
  - `zigbee2mqtt.ports = [8321]` lægger porten i den globale `allowedTCPPorts`.
  - Der findes ingen Caddy- eller Authelia-vhost til Z2M.
- **Trusselsscenarie:**
  - En LAN- eller tailnet-klient får hele UI'et og WebSocket-API'et uden login. Den kan styre alle Zigbee-enheder (relæer, sirener, alarmsensorer), slå `permit_join` til, fjerne eller re-parre enheder og skubbe OTA-opdateringer.
  - Den kan ændre `mqtt.server` til en broker, angriberen kontrollerer, og dermed lække MQTT-passwordet.
  - I 2.x kan den gemme external converters og extensions (`bridge/request/converter/save`, `extension/save`). Det er JavaScript, som Z2M kører som `zigbee2mqtt`-brugeren.
  - Den MQTT-konto har `write homeassistant/#`, så angriberen kan spoofe HA-discovery (se L3).
  - Det mindsker skaden, at unit'en er hærdet med tom `CapabilityBoundingSet`, `ProtectSystem=strict` og `PrivateUsers`.
- **Anbefalet fix:**
  ```nix
  # common/services/zigbee2mqtt.nix
  services.zigbee2mqtt.settings.frontend = {
    enabled = true;
    host = "127.0.0.1";
    port = 8321;
    auth_token = "!${config.age.secrets.zigbee2mqtt-secrets.path} frontend_token";
  };
  # hosts/server-home-1/default.nix: fjern zigbee2mqtt.ports = [8321] og publicér bag Authelia
  my.services.zigbee2mqtt = { hostname = "z2m.munkie.dk"; proxyPort = 8321; };
  ```
  Tilføj nøglen `frontend_token` i agenix-YAML'en, ved siden af `mqtt_password`.

#### M2. comin aktiverer alt på de refs, den følger, som root uden signaturtjek, og følger stadig den implicitte `testing-<hostname>`-branch
- **Fil:** `modules/nixos/comin.nix:106`
- **Severity:** Medium. Alle tre verifiers sagde medium.
- **Evidens:**
  - Remote: `url = "https://github.com/munkien/nixos.git"; branches.main.name = "deploy";`.
  - Evalueret config på begge hosts: `gpgPublicKeyPaths = []`, `sshAllowedSignersPath = null`, `branches.testing = { name = "testing-<host>"; operation = "test"; }` og `poller.period = 60`.
  - Testen i `flake-parts/tests.nix` dækker kun `branches.main`.
  - Ifølge en verifiers `gh api`-tjek har `main` ingen branch protection. Ruleset'et på `deploy` blokerer kun deletion og non-fast-forward. Intet ruleset dækker `testing-*`.
- **Trusselsscenarie:**
  - Den der kan oprette eller flytte en ref i det offentlige repo, får root på begge hosts inden for ca. 60 sekunder. Det kræver en stjålet GitHub-session eller PAT, et lækket token, et `contents: write` GITHUB_TOKEN i et workflow, der kører frisk inputkode (M3), eller en kompromitteret action.
  - En push til `testing-server-home-1` omgår hele main → CI → deploy-gaten.
  - Gaten beviser kun, at CI er grøn, ikke hvem der har skrevet commit'en.
- **Anbefalet fix:**
  ```nix
  services.comin = {
    remotes = [{
      name = "origin";
      url = "https://github.com/munkien/nixos.git";
      branches.main.name = "deploy";
      # Peg testing på en ref, som et ruleset kun lader dig selv oprette:
      branches.testing.name = "testing-${config.networking.hostName}";
    }];
    # Kun dine egne nøgler, og ALDRIG GitHubs web-flow-nøgle:
    sshAllowedSignersPath = ./keys/allowed_signers;   # eller gpgPublicKeyPaths = [ ./keys/munkien.asc ];
  };
  ```
  Opret også rulesets på `main`, `deploy` og `testing-*`, så kun ejeren og promote-jobbet kan oprette eller opdatere dem, og kræv status checks på `main`.

  **Forbehold:** bot-commits ("chore(flake): update inputs") og squash-merges fra GitHubs UI bliver signeret med web-flow-nøglen. De skal merges lokalt med en signeret merge eller rebase.

#### M3. Natligt flake-update-job kører frisk opdateret upstream-kode, mens et `contents: write`-token ligger i `.git/config`
- **Fil:** `.github/workflows/main.yml:38`
- **Severity:** Medium. Alle tre verifiers sagde medium.
- **Evidens:**
  - Jobbet har `contents: write`, `pull-requests: write` og `actions: write`.
  - `actions/checkout` bruger default `persist-credentials: true`.
  - Linje 38-39 kører `nix flake update` og derefter `nix run .#write-flake`. Det sidste er kode fra det netop opdaterede `flake-file`-input (`github:vic/flake-file` på branch-HEAD), og den kører uden for sandboxen.
  - Flere inputs med én maintainer følger branch-HEAD: paseo, nixi, antigravity-nix, claude-desktop-linux-flake, BedrockOnLinux og stable-diffusion-webui-nix.
  - Auto-merge er fjernet, og actions er SHA-pinnede. Det tidligere fund holder derfor ikke længere i sin oprindelige form.
- **Trusselsscenarie:**
  - Et kompromitteret input læser tokenet og pusher direkte til `deploy` (fast-forward er tilladt) eller til `testing-<host>`. comin aktiverer det som root inden for ca. et minut, og den menneskelige PR-review springes over.
  - `flake-file` er normalt kun en kodegenerator, hvis output når repoet som et reviewbart diff. Tokenet er det, der gør en kompromittering af det input til root på flåden.
  - Bemærk: en push til `main` med GITHUB_TOKEN trigger ikke push-workflows. Direkte push til `deploy` eller `testing-*` er derfor den reelle vej.
- **Anbefalet fix:** Del jobbet i to:
  ```yaml
  jobs:
    update:
      permissions: { contents: read }
      steps:
        - uses: actions/checkout@<sha>
          with: { persist-credentials: false }
        - run: |
            nix flake update
            nix run .#write-flake
        - uses: actions/upload-artifact@<sha>
          with: { name: flake, path: "flake.lock\nflake.nix" }
    open-pr:
      needs: update
      permissions: { contents: write, pull-requests: write }
      steps:
        # Kør INGEN repo- eller input-kode her: hent artifact, commit, push branch, gh pr create
  ```
  Tilføj rulesets, så GITHUB_TOKEN ikke kan pushe til `main`, `deploy` eller `testing-*`. `promote`-jobbet i `checks.yml` skal have en bypass på `deploy`. Overvej også at pinne inputs med lav tillid og holde dem uden for den automatiske opdatering.

#### M4. Internet-eksponeret Home Assistant kører som rootful `--privileged`-container med host-netværk og host-D-Bus
- **Fil:** `common/services/homeassistant.nix:157`
- **Severity:** Medium. Alle tre verifiers sagde medium.
- **Evidens:**
  - `networks = ["host"];` (155), `podmanArgs = ["--privileged"];` (157), `"/run/dbus:/run/dbus:ro"` (150).
  - Image `ghcr.io/home-assistant/home-assistant:stable` med `autoUpdate = "registry"` (130/140).
  - Publiceret som `ha.munkie.dk` via Caddy med Authelia. Port 8123 er ikke åben i firewallen.
  - `server-home-1` har hverken Bluetooth eller USB-passthrough til HA. Zigbee kører via Z2M og MQTT.
- **Trusselsscenarie:**
  - Kodekørsel i HA kan komme fra en HACS- eller custom-integration, en sårbar integration der parser LAN- eller IoT-input (mDNS/SSDP), `shell_command` eller et kompromitteret image.
  - Den kode kører som root med alle capabilities og alle devices. Det er et trivielt escape: mount host-disken, eller kald systemd over D-Bus. En `:ro`-bind forhindrer ikke metodekald.
  - Host-netværket giver adgang til alle loopback-tjenester: Caddy admin (M5), Authelia :9091, Frigate :5000 og Omadas MongoDB.
- **Anbefalet fix:**
  ```nix
  virtualisation.quadlet.containers.homeassistant.containerConfig = {
    # fjern podmanArgs = ["--privileged"];
    # fjern "/run/dbus:/run/dbus:ro" fra volumes (ingen Bluetooth på serveren)
    addCapabilities = [ "NET_ADMIN" "NET_RAW" ];   # kun hvis discovery/DHCP-sniffing kræver det
    noNewPrivileges = true;
    # devices = [ "/dev/ttyUSB0" ];               # kun hvis HA selv skal bruge et serielt device
  };
  ```
  At binde HA til 127.0.0.1 (`http.server_host`) er valgfrit. Det kan bryde LAN-discovery og direkte LAN-klienter.

#### M5. Caddys uautentificerede admin-API på localhost:2019 lader enhver proces i host-netns omskrive proxyen eller læse Cloudflare-tokenet
- **Fil:** `common/services/caddy.nix:13`
- **Severity:** Medium. Alle tre verifiers sagde medium.
- **Evidens:**
  - `globalConfig` indeholder kun `acme_dns cloudflare {env.CLOUDFLARE_API_TOKEN}`. Der er ingen `admin`-direktiv, `enableReload = true`, og `ExecReload` bruger admin-API'et.
  - Containere i host-netns: `omada` (tredjepartsimage), `matterjs-server` (`:stable` med auto-update) og `homeassistant`.
  - Native service-brugere i samme netns: zigbee2mqtt, mosquitto, ebusd og glances.
  - De tidligere problemer med `{$VAR}`-plaintext og `debug` er rettet.
- **Trusselsscenarie:**
  - En kompromitteret Omada- eller matter-container eller en service-bruger sender `POST /load`. Den kan fjerne `forward_auth` fra `ha`/`frigate.munkie.dk` eller publicere Paseo eller andre interne tjenester.
  - Den kan også tilføje `respond {env.CLOUDFLARE_API_TOKEN}`, fordi placeholders bliver resolvet ved kørsel, og dermed lække DNS-tokenet.
  - Eller den kan tilføje en `file_server`, der som caddy-brugeren udleverer `/run/agenix/caddy-env` og ACME-nøglerne.
  - Caddys Host/Origin-check stopper kun browser-DNS-rebinding.
- **Anbefalet fix:**
  ```nix
  services.caddy.globalConfig = ''
    admin unix//run/caddy/admin.sock|0600
    acme_dns cloudflare {env.CLOUDFLARE_API_TOKEN}
  '';
  systemd.services.caddy.serviceConfig.RuntimeDirectory = "caddy";
  ```
  `caddy reload` læser adressen fra den adapterede config. Alternativt `admin off` sammen med `services.caddy.enableReload = false;`.

#### M6. Forge WebUI kører en uautentificeret Gradio 4.40.0 på loopback med extension-install fra UI'et slået til (CVE-2024-47084 null-origin og DNS-rebinding fører til RCE)
- **Fil:** `packages/image-generation.nix:111` (wrapper, linje 87-119). Launcher: `modules/home/image-generation.nix:99`.
- **Severity:** Medium. Alle tre verifiers sagde medium. Ændringen er ikke længere "staged"; den er committed i `fb37683`.
- **Evidens:**
  - Wrapperen tilføjer kun `--data-dir` og `--gradio-allowed-path`. Den startes med `forge-webui --autolaunch`.
  - Forge sætter `disable_extension_access = webui_is_non_local and not enable_insecure_extension_access`. Her er værdien `False`.
  - `install_extension_from_url` kører `git clone` på en vilkårlig URL og derefter `run_extension_installer`, som kører repoets `install.py`.
  - Gradio 4.40.0 har `"null"` i `localhost_aliases` og ingen Host-allowlist.
  - `wheelNeedsPassword = false`.
- **Trusselsscenarie:** Mens Forge kører på 127.0.0.1:7860, kan en fjendtlig side via et sandboxed iframe (`Origin: null`) eller DNS-rebinding læse `/config` og styre queue-API'et. Den installerer en extension fra angriberens repo og får dermed kodekørsel som `munkien`, og med passwordless sudo root. Angrebet virker kun mens Forge kører, og Chromes Local Network Access-beskyttelse kan delvist blokere det.
- **Anbefalet fix:**
  ```nix
  # i forge-webui-wrapperen
  --add-flags "--server-name 127.0.0.1"          # stadig loopback, men slår extension-install/update fra
  --add-flags "--gradio-auth-path ${authFile}"   # fra agenix, eller mindst --api-auth
  ```
  Bump gradio til 4.44.1 eller nyere, hvis Forge-pinnen tillader det. Installér extensions deklarativt.

#### M7. `/persist` på pc-anders er world-writable (0777, munkien, uden sticky bit), og tilstanden er ikke deklareret
- **Fil:** `modules/nixos/preservation.nix:15` (bind mount i `hosts/pc-anders/filesystem.nix:56`)
- **Severity:** Medium. Alle tre verifiers sagde medium.
- **Evidens:**
  - Live: `drwxrwxrwx munkien users /persist`.
  - Den eneste tmpfiles-regel i nærheden er `d /persist/etc/ssh 0755 root root`, som kommer fra `configureParent`. Intet sætter mode eller owner på `/persist` selv.
  - `/persist` indeholder SSH-host-nøgler (symlinket ind i `/etc/ssh` og brugt som agenix-identitet), `machine-id` og `var/lib/{nixos,tailscale,comin}` samt journalen.
  - Uden sticky bit kan enhver UID omdøbe `/persist/etc` og `/persist/var`. Rename inden for samme forælder kræver kun skriveret til forælderen.
  - En realistisk angriber er `qbittorrent`: dens unit har `ProtectSystem=full`, `PrivateUsers=false` og ingen `InaccessiblePaths`. `ollama` og `avahi` er ikke realistiske, fordi de har `ProtectSystem=strict`.
- **Trusselsscenarie:** En kompromitteret qBittorrent-proces omdøber `/persist/etc` og `/persist/var` og planter sit eget træ. Ved næste sshd-start eller boot bruger sshd en host-nøgle, angriberen kender (MITM og impersonation). Tailscale-state, uid/gid-maps, comin-state (BindPaths, en mulig vej til root via deploy-pipelinen) og journalen bliver monteret som root-betroet state. Et byttet agenix-identity giver primært DoS, ikke læk.
- **Anbefalet fix:**
  ```bash
  sudo chown root:root /persist && sudo chmod 0755 /persist
  ```
  ```nix
  systemd.tmpfiles.rules = [
    "d /persist 0755 root root -"
    "z /persist 0755 root root -"
  ];
  # og evt. hold qBittorrent væk fra /persist:
  systemd.services.qbittorrent.serviceConfig.InaccessiblePaths = [ "/persist" "/run/agenix" ];
  ```
  Flyt brugerdata til et underbibliotek ejet af munkien. Tilføj et flake-check, der kræver root-ejet 0755 på `/persist` og `/persist/etc`.

---

### LAV

#### L1. Passwordless sudo for wheel, wheel som Nix `trusted-users` og medlemskab af rootful docker/podman-grupper: enhver kodekørsel som munkien er root uden prompt
- **Fil:** `modules/nixos/environment.nix:2`
- **Severity:** Lav. Verifiers sagde medium, lav og lav.
- **Evidens:**
  - `security.sudo.wheelNeedsPassword = false;` gælder hele flåden.
  - `modules/nixos/nix.nix:37` har `trusted-users = ["root" "@wheel"]`.
  - `users/munkien/default.nix:27` har `extraGroups = [... "wheel" "podman" "docker" "kvm"]`.
  - `common/services/podman.nix:27` har `dockerSocket.enable = true`.
  - `--ssh` i Tailscale (L2).
- **Trusselsscenarie:** Kodekørsel i Paseo, LLM-agents (prompt injection), npm-plugins, Firefox, ComfyUI eller Forge-nodes bliver til root via `sudo -n`, `docker run --privileged -v /:/host` eller trusted-user-rettigheder (egne substituters, usignerede store-paths). Fundet kæder direkte med H1. Det giver ingen ny adgang i sig selv, men fjerner den sidste barriere, især på serveren.
- **Anbefalet fix:**
  ```nix
  # mindst på server-home-1
  security.sudo.wheelNeedsPassword = true;
  security.sudo.extraRules = [{
    groups = [ "wheel" ];
    commands = [{ command = "/run/current-system/sw/bin/ci-runner"; options = [ "NOPASSWD" ]; }];
  }];
  nix.settings.trusted-users = [ "root" ];
  # server: containerne er root-quadlets
  virtualisation.podman.dockerSocket.enable = lib.mkForce false;
  users.users.munkien.extraGroups = lib.mkForce [ "networkmanager" "wheel" "kvm" ];
  ```
  På desktoppen hjælper et sudo-password alene kun lidt, når socket-gruppen og `trusted-users` består. Foretræk rootless podman.

#### L2. `tailscale0` er et fuldt betroet interface med Tailscale SSH og en delt auth-key, så tailnet-noder går uden om firewall og Authelia
- **Fil:** `modules/nixos/tailscale.nix:21` (`--ssh` i linje 12)
- **Severity:** Lav. Alle tre verifiers sagde lav.
- **Evidens:**
  - `trustedInterfaces = ["tailscale0"]` og `extraUpFlags = ["--ssh" "--accept-dns=true"]` på begge hosts.
  - Én fælles `secrets/common/tailscale.age` (0400, root).
  - HA lytter på `0.0.0.0:8123` i host-netns, og matterjs-WebSocket'en på 5580 har ingen auth. Begge er kun nåbare over tailnet, ikke over LAN.
  - Host-kommentaren påstår, at HA kun kan nås via Caddy og Authelia. Det passer ikke for tailnettet.
- **Trusselsscenarie:** En kompromitteret egen tailnet-enhed (laptop, telefon) når HA direkte uden Authelia-2FA (men stadig med HA-login), og den når Matter-controllerens API, hvor man kan commissione falske controllere på låse og stik. Den når også alle dev-porte på pc-anders. Med `--ssh` og passwordless sudo er én tailnet-identitet root på begge maskiner.

  Begrænsninger: delte noder er i karantæne som standard, og ACL'en og SSH-policyen ligger uden for repoet og kunne ikke verificeres.
- **Anbefalet fix:**
  ```nix
  networking.firewall.trustedInterfaces = lib.mkForce [ ];
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 22 443 /* + eksplicitte tjenester */ ];
  services.tailscale.extraUpFlags = [ "--accept-dns=true" ];   # dropper --ssh, eller commit en ACL med action "check", users ["munkien"]
  ```
  Bind matterjs-server og HA til 127.0.0.1 hvor muligt. Brug engangs-auth-keys med tags pr. host, og revokér den delte nøgle.

#### L3. Mosquitto lytter i plaintext på alle interfaces med 1883 åben, og alle bridge-konti kan skrive `homeassistant/#`
- **Fil:** `common/services/mosquitto.nix:22`
- **Severity:** Lav. Alle tre verifiers sagde lav.
- **Evidens:**
  - Listeneren har ingen `address` og ingen TLS. `mosquitto.ports = [1883]` er globalt.
  - Alle deklarerede klienter kører på hosten.
  - ebusd, zigbee2mqtt, frigate og ialarm2mqtt har alle `write homeassistant/#` (linje 39/47/56/64), og ingen er nægtet `homeassistant/status`.
  - Påstandene om brute force og cleartext er svage: passwords er tilfældige agenix-secrets, og der er ingen LAN-klienter.
- **Trusselsscenarie:** Én kompromitteret bridge-konto (fx via M1) publicerer en retained `homeassistant/alarm_control_panel/<ialarm>/config`, der peger alarmens state- og command-topics om. HA viser så "armed", selvom alarmen ikke er det, eller arm-kommandoer forsvinder. Kontoen kan også forfalske `homeassistant/status`.
- **Anbefalet fix:**
  ```nix
  # Frigate publicerer ikke MQTT-discovery; fjern dens write homeassistant/#.
  # Begræns ebusd/ialarm til egne node-ids, fx:
  acl = [ "write homeassistant/+/ialarm/#" "readwrite ialarm2mqtt/#" ];
  # Bind til loopback + podman-gateway (sørg for, at bridgen findes før mosquitto starter):
  listeners = [{ address = "127.0.0.1"; port = 1883; ... }];
  # Fjern mosquitto.ports = [1883], hvis der reelt ikke er LAN-klienter.
  ```
  Z2M bruger IEEE-adressen som node-id, så den kan reelt ikke afgrænses pr. namespace uden et separat discovery-prefix.

#### L4. Glances web-/REST-API er eksponeret uden auth på alle interfaces (61208)
- **Fil:** `common/services/glances.nix:4`
- **Severity:** Lav. Alle tre verifiers sagde lav.
- **Evidens:** `services.glances = { enable = true; openFirewall = true; };`. Den evaluerede `ExecStart` er `glances --port 61208 --webserver`, uden `--password` og uden `--bind`. Glances ligger ikke bag Caddy eller Authelia. Læk af ebusd-passwordet via argv er rettet (`EBUSD_MQTTPASS`).
- **Trusselsscenarie:** Rekognoscering fra LAN eller tailnet: proceslister med fulde kommandolinjer, sockets, containere og mounts. Hvis en secret senere havner i argv, lækker den med det samme. Den permissive CORS-default kan muligvis lade en webside i en LAN-browser læse data.
- **Anbefalet fix:**
  ```nix
  services.glances = { enable = true; openFirewall = false; extraArgs = [ "--webserver" "--bind" "127.0.0.1" ]; };
  my.services.glances = { hostname = "glances.munkie.dk"; proxyPort = 61208; };   # bag Authelia
  ```

#### L5. Root-passwordets hash er committed i det offentlige repo
- **Fil:** `modules/nixos/system.nix:86`
- **Severity:** Lav. Alle tre verifiers sagde lav.
- **Evidens:**
  - `users.root.hashedPassword = "$y$jFT$G4A4...";` med `mutableUsers = false`. Hashen gælder begge hosts, og repoet er offentligt.
  - Hashen ligger i historikken siden `0ada178`.
  - README siger, at alle konti bruger `hashedPasswordFile`. Det passer ikke for root.
- **Trusselsscenarie:** Offline-cracking af yescrypt-hashen uden rate limit. Et svagt eller genbrugt password giver root via `su` fra en lokal service-uid, på konsollen eller i emergency-shell, og alle steder hvor passwordet er genbrugt. SSH-root-login og password-auth er slået fra.
- **Anbefalet fix:**
  ```nix
  users.users.root.hashedPasswordFile = config.age.secrets.root-password.path;
  # (alternativt "!" for at låse root; det spærrer dog emergency/rescue-shell på tmpfs-root-hosts)
  ```
  Rotér passwordet i alle tilfælde, fordi den gamle hash ligger i git-historikken permanent. Ret også README.

#### L6. Ingen diskkryptering på nogen host, så SSH-host-nøglen (agenix-identitet) og al service-state ligger i plaintext
- **Fil:** `modules/nixos/agenix.nix:27`
- **Severity:** Lav. Verifiers sagde medium, lav og lav.
- **Evidens:**
  - `age.identityPaths = ["/persist/etc/ssh/ssh_host_ed25519_key"]`.
  - Der er ingen `boot.initrd.luks`, TPM eller initrd-SSH nogen steder i repoet. lsblk på pc-anders viser bcachefs direkte på rå diske.
  - Native bcachefs-kryptering kan ikke udelukkes fra repoet alene, fordi superblokken kræver root at læse. For den headless server er den dog meget usandsynlig, da der ikke findes nogen remote unlock.
  - Host-nøglen er ikke "master identity"; det er brugerens egen nøgle. Kun de secrets, der er rekeyet til den pågældende host, er eksponeret.
- **Trusselsscenarie:** Tyveri eller bortskaffelse af en host eller en pool-disk giver offline adgang til host-nøglen. Med `replicas=2` har én disk ofte en fuld kopi. Nøglen dekrypterer hostens agenix-secrets (Authelia, Cloudflare, Tailscale, MQTT, runner-token, Wi-Fi-PSK) og eksponerer HA/Frigate-data og Tailscale-node-nøglen.
- **Anbefalet fix:** LUKS pr. member-device med systemd-initrd og TPM2-unlock til serveren (native bcachefs-kryptering har ingen TPM-vej):
  ```nix
  boot.initrd.systemd.enable = true;
  boot.initrd.luks.devices."pool0" = { device = "/dev/disk/by-uuid/..."; crypttabExtraOpts = [ "tpm2-device=auto" ]; };
  # eller remote unlock: boot.initrd.network.ssh = { enable = true; ... };
  ```
  Kræver reformatering. Ret mindst README-linjen om "built-in encryption".

#### L7. ComfyUI Desktop (Electron) startes med Chromium-sandboxen slået fra
- **Fil:** `packages/image-generation.nix:236`
- **Severity:** Lav. Alle tre verifiers sagde lav.
- **Evidens:**
  - `exec ${comfyuiDesktopUnwrapped}/bin/comfyui-desktop --no-sandbox "$@"`.
  - Pinnet til 1.3.0 med `autoUpdate = false` og `autoInstallUpdates = false`, så Electron får ingen sikkerhedsrettelser.
  - Note: `browserPartition = "shared"` står på den lokale installation, ikke på Cloud-entry'en.
- **Trusselsscenarie:** En renderer-exploit i det upatchede Electron via workflow-JSON, PNG-workflows eller Comfy Cloud-indhold kører direkte som `munkien`, og med passwordless sudo som root, uden at angriberen behøver et sandbox-escape.
- **Anbefalet fix:** Fjern `--no-sandbox` og test opstart. NixOS tillader user namespaces, så namespace-sandboxen burde virke under `appimageTools.wrapType2`. Ellers løs den underliggende årsag (SUID-helper eller `security.chromiumSuidSandbox`) i stedet for at slå sandboxen fra. Bump `comfyDesktopVersion` jævnligt.

#### L8. CI-runnerens tillidsgrænser: runner-gruppens scope bliver ikke verificeret, og mint-unit'ens GitHub-token kører under samme UID som QEMU-VM'erne
- **Fil:** `modules/nixos/ci-runner.nix:223` (`register()`). Finderen angav linje 201, som er forkert. Units: linje 396 og 609.
- **Severity:** Lav. Alle tre verifiers sagde lav.
- **Evidens:**
  - `register()` matcher kun gruppen på navn: `select(.name == $g) | .id`.
  - Både `ci-runner-mint@` (med `LoadCredential = ["token:..."]`) og `ci-runner@` (QEMU) kører med `User = "ci-runner"`. Med `count = 2` overlapper de.
  - `ProtectProc=invisible` skjuler ikke processer med samme UID.
  - Live var `/run/credentials/ci-runner-mint@1.service` læsbar for `ci-runner` via ACL.
- **Trusselsscenarie:** Efter et QEMU/KVM-guest-escape til uid `ci-runner` læser angriberen org-tokenet ("Self-hosted runners: read/write") og kan registrere falske runners eller ændre runner-grupper. Det giver adgang til andre repos' jobs og secrets. Hvis gruppen "lokal" udvides til offentlige repos, kører fork-PR'er på workstationen, uden at hosten opdager det.
- **Anbefalet fix:**
  ```bash
  # i register(): afvis forkert scope
  jq -er --arg g "$group" '.runner_groups[] | select(.name == $g
        and .allows_public_repositories == false and .visibility == "selected") | .id'
  ```
  ```nix
  systemd.services."ci-runner-mint@".serviceConfig = {
    User = lib.mkForce "ci-runner-mint";      # eller DynamicUser = true
    Group = "ci-runner";                      # jitconfig skrives gruppe-læsbar til /run/ci-runner/%i
  };
  ```

#### L9. Proton WireGuard-privatnøglen ejes af den netværkseksponerede qbittorrent-konto
- **Fil:** `modules/nixos/proton-vpn.nix:106`
- **Severity:** Lav. Alle tre verifiers sagde lav.
- **Evidens:** `age.secrets.proton-wg = { ...; mode = "0400"; owner = torrentUser; };`. Den eneste bruger er `wg-quick`'s `privateKeyFile` (linje 208), som kører som root. qbittorrent-unit'en skjuler ikke `/run/agenix`.
- **Trusselsscenarie:** En kompromitteret qBittorrent (via peers, trackers, torrent-parsing eller WebUI) eksfiltrerer nøglen. Angriberen kan derefter udgive sig for brugerens Proton-peer hvor som helst, også efter at qBittorrent er patchet, indtil nøglen roteres.
- **Anbefalet fix:**
  ```nix
  age.secrets.proton-wg = { rekeyFile = ...; mode = "0400"; };   # fjern owner -> root:root
  systemd.services.qbittorrent.serviceConfig.InaccessiblePaths = [ "/run/agenix" "/run/agenix.d" ];
  ```

#### L10. Huller i den fysiske boot-hærdning: systemd-boot-editoren er slået til (default), Secure Boot er slået fra, og `kernel.sysrq = 1`
- **Fil:** `modules/nixos/boot.nix:10` (sysrq i linje 78)
- **Severity:** Lav. Verifiers sagde lav, info (afvist) og lav.
- **Evidens:** `editor` evaluerer til `true` på begge hosts. Der er ingen lanzaboote, og `bootctl` viser Secure Boot disabled. `"kernel.sysrq" = 1` gælder hele flåden. ESP-fmasken på pc-anders er allerede rettet til 0077.
- **Trusselsscenarie:** Fra konsollen giver `e` og `init=/bin/sh` en root-shell uden password, hurtigere end med et boot-medie. Uden Secure Boot opdages implantater i kernel eller initrd ikke. Fuld SysRq giver DoS og task-dumps, men ikke hukommelsesdumps. Effekten er begrænset, så længe diskene er ukrypterede (L6).
- **Anbefalet fix:**
  ```nix
  boot.loader.systemd-boot.editor = false;
  boot.kernel.sysctl."kernel.sysrq" = 176;   # sync + remount-ro + reboot; 0 på serveren
  ```
  Sæt et firmware-password, og indfør lanzaboote med TPM2-bundet LUKS sammen med L6.

#### L11. Root- og auth-gateway-containere følger flydende tags (`:stable`, `:latest`) med daglig automatisk registry-opdatering og ingen digest- eller signaturpinning
- **Fil:** `common/services/authelia.nix:91`
- **Severity:** Lav. Verifiers sagde medium, lav og lav.
- **Evidens:**
  - `authelia/authelia:latest` med `autoUpdate = "registry"`.
  - HA (130/140), Frigate (60/63) og matterjs-server (11/14) bruger `:stable` med `registry`.
  - `podman.nix:34` kører auto-update dagligt med `Persistent=true`.
  - Der er ingen signaturverifikation i `policy.json`.
- **Trusselsscenarie:** Et kompromitteret publisher-konto, et kapret tag eller en dårlig major-release bliver trukket og genstartet automatisk inden for 24 timer. Et ondsindet HA-image er host-root, fordi HA er privileged (M4), og et ondsindet Authelia-image svækker auth på alle vhosts. Authelia `:latest` kan krydse major-versioner. Det er primært en tilgængelighedsrisiko, fordi Authelia fejler lukket.
- **Anbefalet fix:**
  ```nix
  image = "docker.io/authelia/authelia:4.39";   # minimum: major/minor i stedet for :latest
  # bedst: image = "ghcr.io/home-assistant/home-assistant:2026.12.3@sha256:...", bumpet via Renovate
  ```
  Overvej det native `services.authelia.instances` (pinnet via flake.lock) og sigstore-verifikation i `/etc/containers/policy.json`. Vær opmærksom på, at kommentarerne viser, at auto-update til HA er et bevidst valg efter et crash-loop; uden auto-update skal opdateringer ske aktivt.

---

### INFO

#### I1. Firefox-profilen slår krav om add-on-signaturer fra uden en install-allowlist og sætter en pref for `ext+container`
- **Fil:** `modules/home/firefox.nix:22` (`ext+container` i linje 19)
- **Severity:** Info. Verifiers sagde info (afvist), info og lav. Fundet er bekræftet af 2 af 3.
- **Evidens:** `"xpinstall.signatures.required" = false;`. `ExtensionSettings` har ingen `"*"`-default. `"network.protocol-handler.external.ext+container" = true;`.
- **Forbehold:**
  - Det er usikkert, om pref'en faktisk undertrykker prompten. `network.protocol-handler.external-default` er allerede `true`, og prompten styres af `security.external_protocol_requires_permission`.
  - Installation fra et website kræver stadig flere bekræftelser fra brugeren.
  - Sideloading som `munkien` krydser ingen privilegiegrænse.
  - open-url-in-container 1.0.3 har ingen signed-URL-mulighed.
- **Trusselsscenarie:** Social engineering til at installere en usigneret XPI, der kan læse alle sider og Proton Pass-autofill. Hvis prompten reelt er slået fra, kan en side åbne angriber-valgte GET-URL'er i arbejdscontainerne ("Arbejde", "Midtfyns Festival"), dvs. top-level CSRF.
- **Anbefalet fix:**
  ```nix
  policies.ExtensionSettings = {
    "*" = { installation_mode = "blocked"; };
    "{09c2ee9a-e0e2-4e58-bd16-3905fbb3cdf8}" = { installation_mode = "force_installed"; install_url = "file://..."; };
  };
  ```
  Signér det patchede add-on som unlisted (`web-ext sign --channel=unlisted`), og genindfør `xpinstall.signatures.required = true`. Fjern `ext+container`-pref'en; bookmarks virker uden den, fordi de har system-principal.

#### I2. Provisioneringen af CI-base-imaget stoler på uverificerede downloads: Chrome-.deb installeres direkte, og Ubuntus SHA256SUMS bliver ikke GPG-verificeret
- **Fil:** `modules/nixos/ci-runner.nix:84`
- **Severity:** Info. Verifiers sagde lav, info (afvist) og info. Fundet er bekræftet af 2 af 3.
- **Evidens:**
  - Linje 84-88 henter og installerer `google-chrome-stable_current_amd64.deb` uden hash eller signatur.
  - Linje 264-270 henter `SHA256SUMS` fra samme origin som imaget, og `SHA256SUMS.gpg` bliver ignoreret.
  - Alt hentes over HTTPS fra leverandørernes egne domæner.
  - Runner-tarballen er nu pinnet via `runnerSha256`.
- **Trusselsscenarie:** Kun ved kompromittering af Googles eller Canonicals egen download-infrastruktur kan det ugentlige base-image backdoores. Det eksponerer jobs' secrets og tokens; hosten forbliver isoleret af VM'en.
- **Anbefalet fix:** Kør `gpg --verify SHA256SUMS.gpg SHA256SUMS` mod en pinnet Ubuntu cloud-image-nøgle. Installér Chrome fra Googles signerede apt-repo med et pinnet keyring. At pinne `_current.deb` på hash vil bryde de ugentlige rebuilds. Pin docker-images, fx `azure-cosmos-emulator`, på digest.

---

## 3. Afviste fund

- **Globale "LAN only"-firewallåbninger (`modules/nixos/services.nix:117`):** afvist af 2 af 3 verifiers (info). Fakta er korrekte (ingen interface-scoping), men truslen kræver en router-fejlkonfiguration uden for repoet (port-forward, UPnP eller ufiltreret indgående IPv6). Delpåstandene om Ollama `openFirewall` og UDP 123 er faktuelt forkerte, for ingen af dem er åbne. Konkrete problemer med enkelte tjenester er dækket af H1, M1, L3 og L4.
- **24-timers ssh-agent-identitet uden bekræftelse kan pushe til deploy-repoet (`modules/home/ssh.nix:9`):** afvist af 2 af 3. Forudsætningen (kodekørsel som `munkien`) er allerede root via passwordless sudo (L1). Samme nøgle står i `authorized_keys` på alle hosts, og `gh` CLI er en separat push-kanal. `confirm` stopper ikke en root-ækvivalent angriber.
- **qBittorrent lækker DNS uden om tunnelen via nscd (`modules/nixos/proton-vpn.nix:199`):** afvist af 3 af 3. Unit'en har `RestrictAddressFamilies = AF_INET AF_INET6 AF_NETLINK` uden AF_UNIX, så den kan ikke nå `/run/nscd/socket`. glibc falder tilbage til opslag i processen som uid 200, og dem fanger uid-routingen og iptables-killswitchen.
- **Omada med host-netværk eksponerer MongoDB på loopback og admin-UI over HTTP (`common/services/omada.nix:27`):** afvist af 2 af 3. MongoDB kræver lokal kodekørsel, som i de nævnte eksempler (privileged HA) allerede er root. Port 8088 redirecter til HTTPS på 8043. Det foreslåede bridge-netværk ville bryde L2-discovery på UDP 29810.

---

## 4. Dækning

**Reviewede områder:**
- server-host (`server-home-1`), desktop-host (`pc-anders`)
- reverse-proxy (Caddy, Authelia), network-services, home-automation (HA, Z2M, Mosquitto, Matter, ebusd, Frigate, Omada)
- containers (podman, quadlet, auto-update), agenix og secrets
- ssh-access og Tailscale, nix-daemon, flake-supply-chain (inputs, GitHub Actions, comin)
- ci-runner (QEMU-runner, mint, base-image), boot-storage (systemd-boot, bcachefs, preservation, `/persist`)
- desktop-modules, home-modules, Firefox og extensions
- image-generation (ComfyUI Desktop, Forge). Det blev reviewet som staged, men er nu committed i `fb37683`.
- Tværgående gennemgange: secrets-in-store, network-exposure, privilege og docs-vs-config.

**Droppet ved deduplikering** (rettet i det nuværende træ, slået sammen med et andet fund, eller droppet):
- Frigate-containeren kører `--privileged`. Rettet: `f8c0d05` fjernede `--privileged` og bruger devices og `PERFMON`.
- World-writable 1777 Frigate `/dev/shm` lækker RTSP-credentials. Rettet: nu container-privat `shmSize = "1g"`.
- ebusd-MQTT-password sendt på kommandolinjen. Rettet: sendes nu via miljøvariablen `EBUSD_MQTTPASS`.
- ebusd raw-command-port 8888 nåbar fra tailnet uden `--localhost`. Rettet: `--localhost` gives nu.
- Cloudflare API-token indlejret i Caddy-config via `{$VAR}`. Rettet: nu `{env.CLOUDFLARE_API_TOKEN}`. Den resterende admin-API-risiko er beholdt som M5.
- Natlig flake.lock-auto-merge med mutable `@main`-actions. Rettet: auto-merge er fjernet, actions er SHA-pinnede, og deploy-branchen er gated af checks. Den resterende risiko ved skrivetoken under opdatering er beholdt som M3.
- CI-runner-state under world-writable `/scratch` uden sticky bit. Mitigeret: `/scratch` er nu deklareret 1777 via tmpfiles. Kun `munkien`, der allerede er root-ækvivalent, kan stadig omdøbe.
- `/persist/ollama` oprettet 0777. Rettet: nu 0755 root:root.
- pc-anders ESP monteret med `fmask=0022`. Rettet: nu `fmask=0077`.
- Actions-runner-tarball hentet fra `releases/latest` uden hash. Rettet: `runnerSha256` er pinnet.
- `just lock` kører et upinnet flake-file-arkiv. Recipe'en findes ikke længere.
- `just push` stager alle untracked filer og pusher til deploy-branchen. Erstattet af `just deploy`, der afviser dirty trees. `just test` kører stadig `git add .`; mindre problem.
- matterjs-server med uautentificeret WebSocket på host-netværk. Slået sammen med `tailscale0`-fundet (L2).
- Home Assistant :8123 nåbar over tailnet uden Authelia. Slået sammen med `tailscale0`-fundet (L2).
- Én genbrugelig Tailscale auth-key delt af begge hosts. Slået sammen med `tailscale0`-fundet (L2).
- Gatus-statusside serveret uden auth på LAN (info). Slået sammen med det globale firewall-fund, som blev afvist.
- Ollama-port 11434 åbnet, selvom den kun lytter på loopback (info). Slået sammen med det globale firewall-fund. En verifier fandt, at porten reelt ikke er åben.
- UDP 123 åbnet i hele flåden, selvom chrony kun er klient (info). Slået sammen med det globale firewall-fund. En verifier fandt, at porten reelt ikke er åben.
- Mosh UDP 60000-61000 åben på alle interfaces. Slået sammen med det globale firewall-fund.
- Game server-porte permanent åbne på alle interfaces. Slået sammen med det globale firewall-fund.
- Avahi publicerer workstation på alle interfaces inkl. IoT-Wi-Fi. Slået sammen med det globale firewall-fund.
- Docker-kompatibel podman-socket slået til, og brugeren er i podman/docker-grupperne. Slået sammen med passwordless sudo-fundet (L1).
- Alle bridge-MQTT-konti kan skrive `homeassistant/#`. Slået sammen med Mosquitto-fundet (L3).
- Firefox `ext+container`-protokolprompt undertrykt. Slået sammen med Firefox-signaturfundet (I1).
- Runner-gruppen tjekkes ikke for offentlige repos, og mint-tokenet har samme UID. Slået sammen til ét CI-tillidsgrænse-fund (L8).
- fail2ban-jailen for Caddy banner kun TCP, mens Caddy serverer HTTP/3 på UDP 443. Droppet.
- cups-browsed tilføjer automatisk printere annonceret over mDNS. Droppet.
- Klipper-udklipsholderhistorik gemmes på disk. Droppet.
- `SSH-AUTO-LOAD.md` giver forældet eller usikker vejledning (kun dokumentation). Droppet.

**Bemærk:**
- Flere items blev slået sammen med det globale firewall-fund, som siden blev afvist. De er derfor ikke rapporteret særskilt. Mosh, gaming-porte og Avahi på alle interfaces kan stadig være relevante som defense-in-depth, fx med `networking.firewall.interfaces.<if>.allowedUDPPorts`.
- Følgende kunne ikke verificeres fra repoet: Tailscale-ACL'en og SSH-policyen, om auth-keyen er genbrugelig, et eventuelt manuelt Paseo-password i `~/.paseo` på serveren, native bcachefs-kryptering, og router-konfigurationen (port-forwards og IPv6-inbound).

