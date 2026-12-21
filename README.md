# nixos-config

NixOS configuration for my laptop (GNOME, NixOS 26.05) that also serves Glance,
Immich, Jellyfin, Navidrome, Paperless-ngx, JobOps, Reactive Resume, Coder,
Open WebUI, Home Assistant, rmfakecloud and Nibomo to the home Wi-Fi and sends
PDFs to a reMarkable tablet. The laptop follows the `main` branch: push a change
here and the laptop applies it on its own within about 5 minutes.

```
flake.nix                      entry point: nixosConfigurations.laptop
hosts/laptop/configuration.nix everything about the laptop: desktop, user, packages, services
hosts/laptop/hardware-configuration.nix   disks and drivers, generated on the laptop
modules/git-deploy.nix         the timer that pulls new commits and switches to them
scripts/bootstrap.sh           moves an installed laptop onto this repo (safe to re-run)
.github/workflows/             checks every push; bumps nixpkgs weekly
```

## Laptop already has NixOS? Move it to the latest version

Whether it has a fresh install from the USB or an earlier try of this setup,
log in as `pawel`, connect to the internet, open a terminal and run:

```bash
nix-shell -p git gh curl --run 'bash <(curl -fsSL https://raw.githubusercontent.com/pawel-li/nixos-config/main/scripts/bootstrap.sh)'
```

It asks you to sign in to GitHub in the browser (use the account that owns
this repo), saves the laptop's hardware config here and switches the laptop to
the latest `main`. Reboot when it says Done. From then on the laptop updates
itself from GitHub and you don't need this command again. If an earlier run
stopped halfway, just run it again: it picks up where it stopped.

## Installing on the laptop

1. **Boot the USB.** In the laptop's BIOS/UEFI settings, turn off Secure Boot
   and make sure it boots in UEFI mode (not "Legacy" or "CSM"). Then power on
   and press the boot-menu key (usually F12, F2, F10 or Esc) and pick the USB.
2. **Run the installer** that opens on the desktop:
   - Location: Europe/Warsaw. Keyboard: Polish.
   - User: username **`pawel`** (the config declares this exact user).
   - Desktop: GNOME. Tick "Allow unfree software".
   - Partitions: "Erase disk". Encryption is optional and supported.
   - Install, then reboot and remove the USB.
3. **Hand the laptop over to this repo.** Log in, connect to Wi-Fi, open a
   terminal and run:

   ```bash
   nix-shell -p git gh curl --run 'bash <(curl -fsSL https://raw.githubusercontent.com/pawel-li/nixos-config/main/scripts/bootstrap.sh)'
   ```

   It asks you to sign in to GitHub in the browser, saves the laptop's
   hardware config to this repo, and switches the system to the flake.
   Reboot when it says Done.

## Services

Open them from any device on the home Wi-Fi (phone, Mac, the laptop itself).
They answer nothing else: not the internet, not a device on a network cable.
If the laptop ever joins another Wi-Fi network, they'd answer there too, so
it should stay at home.

Each service has its own name, such as <http://jobops.laptop.local>, which the
laptop announces on the Wi-Fi. Macs, iPhones and iPads find these names; so
does the laptop itself. Android phones, Windows PCs and other Linux machines
often find only `laptop.local`: on those, use the address with the port, such
as `http://laptop.local:3001`, which works everywhere except for Reactive
Resume and Nibomo.

| Service | Address | What for | First time |
| ------- | ------- | -------- | ---------- |
| Glance | <http://laptop.local> (or `:8080`) | start page: links to the others and shows if they're up | nothing to do |
| Immich | <http://immich.laptop.local> (or `laptop.local:2283`) | photos and videos, backed up from the phone | the page asks you to create the admin account; then install the Immich app on the phone and sign in with server `http://immich.laptop.local` (or `http://laptop.local:2283`) |
| Jellyfin | <http://jellyfin.laptop.local> (or `laptop.local:8096`) | films, series, music | the page walks you through creating the admin account; add `/home/pawel/Videos` and `/home/pawel/Music` as libraries |
| Navidrome | <http://navidrome.laptop.local> (or `laptop.local:4533`) | music | the page asks you to create the admin account |
| Paperless-ngx | <http://paperless.laptop.local> (or `laptop.local:28981`) | scanned documents and PDFs, searchable (Polish and English text) | on the laptop run `sudo paperless-manage createsuperuser` once and pick a username and password |
| JobOps | <http://jobops.laptop.local> (or `laptop.local:3001`) | job search: finds offers, scores them against your CV, writes a CV for each one and tracks your applications | the page asks you to create your account, pick an AI provider and upload your CV; see [JobOps](#jobops) |
| Reactive Resume | <http://resume.laptop.local> (only this one) | resume builder; JobOps can write its CVs into it | the page asks you to create your account; see [Reactive Resume](#reactive-resume) |
| Coder | <http://coder.laptop.local> (or `laptop.local:3000`) | development machines on the laptop that you or an AI agent start on demand | the page asks you to create the admin account; see [Coder](#coder) |
| Open WebUI | <http://openwebui.laptop.local> (or `laptop.local:8081`) | chat with AI models, on the laptop or online | the page asks you to create the admin account; see [Open WebUI](#open-webui) |
| Home Assistant | <http://homeassistant.laptop.local> (or `laptop.local:8123`) | smart home: lights, sensors, the vacuum, AC, automations | the page walks you through creating your account and your home's location; see [Home Assistant](#home-assistant) |
| Music Assistant | <http://music.laptop.local> (or `laptop.local:8095`) | Spotify & AirPlay/Snapcast music bridge for Home Assistant (plays on the laptop's speakers too) | open the page to create an account, add the Spotify music provider and Snapcast/AirPlay player providers, then connect it in Home Assistant |
| rmfakecloud | <http://rmfakecloud.laptop.local> (or `laptop.local:3004`) | the reMarkable tablet's cloud, on the laptop: syncs and backs up the tablet, takes new files | the first sign-in creates the admin account with the username and password you type; then set up the tablet, see [rmfakecloud](#rmfakecloud) |
| Nibomo | <https://app.nibomo.laptop.local> (only this one, HTTPS) | flashcards that come back just before you'd forget them, in the browser and the iPhone app | trust the laptop's certificate on the device, then sign in with any address ending in `@laptop.local`; see [Nibomo](#nibomo) |

Do the first-time steps right away: until Immich, Jellyfin, Navidrome, JobOps,
Coder, Open WebUI, Home Assistant and rmfakecloud have an admin account,
anyone on the Wi-Fi who opens the page can create it. Reactive Resume lets
anyone on the Wi-Fi sign up until you turn sign-ups off.

- **Music and videos:** copy them into `~/Music` and `~/Videos`. Navidrome and
  Jellyfin see only those two folders, read-only. Navidrome picks up new files
  within seconds; Jellyfin on its next library scan (or "Scan All Libraries"
  in its dashboard).
- **Photos:** the Immich app on the phone backs photos up to
  `/var/lib/immich`. To show the ones already in `~/Pictures` as well, add
  `/home/pawel/Pictures` in Immich under Administration → External Libraries;
  Immich sees only that folder, read-only.
- **Documents:** drag files onto the Paperless page, or use a Paperless app on
  the phone. Its files live in `/var/lib/paperless`.
- **A device can't open `laptop.local`** (some Android browsers): use the
  laptop's IP address instead, from GNOME Settings → Wi-Fi → the gear icon
  next to your network.

### JobOps

JobOps runs in Docker from the project's own image and moves to its
newest release every Monday. Its database and the CVs it writes live in
`/var/lib/job-ops/data`. Settings that can't be made on the page go in
`/var/lib/job-ops/env`, one `NAME=value` per line: edit it with
`sudoedit /var/lib/job-ops/env`, then run `sudo systemctl restart docker-job-ops`.

- **AI:** OpenRouter, OpenAI and Gemini take their API key right on the page.
  For Claude, add `ANTHROPIC_API_KEY=…` to the file, or use your Claude
  subscription: run `claude setup-token` wherever you have Claude Code (the
  Mac, say) and add `CLAUDE_CODE_OAUTH_TOKEN=…`. Then pick Claude CLI as the
  provider in JobOps.
- **Gmail** (JobOps then follows replies from recruiters and updates each
  application): create a Google OAuth client as the
  [Gmail guide](https://jobops.dakheera47.com/docs/getting-started/gmail-oauth-setup)
  shows, with redirect URI `http://localhost:3001/oauth/gmail/callback`. Add
  `GMAIL_OAUTH_CLIENT_ID=…` and `GMAIL_OAUTH_CLIENT_SECRET=…` to the file and
  restart. Then, on the laptop itself, open <http://localhost:3001>, go to
  Tracking Inbox and connect Gmail. Google takes a plain-http address only for
  `localhost`, so this one step has to happen on the laptop.
- **Reactive Resume:** JobOps already points at the one on the laptop, at
  `http://resume.laptop.local`. In Reactive Resume create an API key (your
  name at the bottom of the sidebar → Settings → AI & developer → API keys →
  New key), then paste it into JobOps' Reactive Resume settings. Leave the
  address field there empty, or put in `http://resume.laptop.local`: an
  address typed there wins over the one the laptop gives JobOps.

### Reactive Resume

Reactive Resume runs in Docker and moves to the newest 6.x release every
Monday. Its database is in the laptop's PostgreSQL and uploads live in
`/var/lib/reactive-resume/data`. The laptop wrote its secrets (database
password, sign-in keys) to `/var/lib/reactive-resume/env` the first time, and
settings go there too: edit it with `sudoedit /var/lib/reactive-resume/env`,
then run `sudo systemctl restart docker-reactive-resume`.

- **Turn sign-ups off** once your account exists: add
  `FLAG_DISABLE_SIGNUPS=true` to the file and restart. Your account keeps
  working.
- **Open it only at <http://resume.laptop.local>.** Signing in works at that
  exact address only (anywhere else it says "Invalid origin"), so it needs a
  device that finds the `.laptop.local` names, such as the Mac or an iPhone.
- **JobOps says Reactive Resume is unavailable:** on the laptop, check
  `curl http://resume.laptop.local/api/health`. It says `healthy` once
  Reactive Resume is up; its first start downloads 1.4 GB and takes a few
  minutes. If it doesn't answer, `journalctl -u reactive-resume-setup -u docker-reactive-resume`
  says why.
- It sends a verification email, which you don't need: the app works without
  it, and with no mail server set up the link only goes to the log
  (`journalctl -u docker-reactive-resume | grep verify-email`).

### Coder

Coder runs development machines ("workspaces") from templates, for you or
for an AI agent on the home Wi-Fi.

- **First workspace:** Templates → Create Template → Docker. Workspaces run in
  containers here on the laptop. The cloud templates (AWS, Google Cloud, …)
  won't work: a machine in the cloud has to reach Coder, and Coder answers
  only on the home Wi-Fi.
- **Agents:** on the Mac or the laptop, sign in once with
  `coder login http://coder.laptop.local`. Then the agent can use
  `coder create`, `coder ssh` and the rest. For Claude Code,
  `claude mcp add coder -- coder exp mcp server` gives it tools to create
  workspaces and run commands in them. Agents running in the cloud (Claude
  Code on the web, say) can't reach Coder.
- **Workspaces made before Coder moved to `coder.laptop.local`** keep the old
  address until you restart them (Stop, then Start, on the workspace's page).
- **Locked out:** set a new password from a terminal on the laptop (it asks
  for it twice):
  `sudo -u coder -H coder reset-password <username> --postgres-url 'user=coder database=coder host=/run/postgresql sslmode=disable'`.
  To see the usernames:
  `sudo -u coder psql -d coder -c "SELECT username, email, created_at FROM users WHERE NOT deleted;"`.
- **Version:** Coder is pinned to a release in `configuration.nix`, newer than
  the one nixpkgs has, together with the Terraform it builds workspaces with.
  The comment there says how to move it to a newer release. The weekly
  nixpkgs update doesn't touch it.

### reMarkable

Drop a PDF or EPUB into `~/reMarkable` on the laptop and it shows up on the
tablet a moment later. Sent files move to `~/reMarkable/Sent`. It goes through
reMarkable's free cloud sync, so you don't need a Connect subscription. Without
Connect, files you haven't opened in 50 days drop out of the cloud, but they
stay on the tablet. Once the tablet syncs with [rmfakecloud](#rmfakecloud)
instead, the folder can send there; see the last step there.

- **Sign in once:** in a terminal on the laptop run `rmapi`, open
  <https://my.remarkable.com/device/browser/connect>, log in and type the code
  it shows into the terminal. Then type `exit`. Files that were already waiting
  go out within the hour, or right away after
  `sudo systemctl restart remarkable-upload`.
- **A file stays in `~/reMarkable`:** `journalctl -u remarkable-upload` says
  why. A file isn't sent if the tablet already has a document with the same
  name. Rename the file and it goes out.
- **From the Mac or phone:** the free reMarkable apps
  (<https://remarkable.com/download>) take files too. With no app at all,
  connect the tablet by USB, turn on the USB web interface under Settings →
  Storage and open <http://10.11.99.1>. With the tablet on rmfakecloud,
  upload on rmfakecloud's page instead: the apps only know reMarkable's cloud.

### rmfakecloud

rmfakecloud is a cloud for the reMarkable tablet that runs on the laptop
instead of on reMarkable's servers. The tablet syncs its notebooks and
documents with it. Its page lists them, makes PDFs of them and takes new
files. It needs no Connect subscription and keeps every file, however long
ago you opened it. The tablet reaches it only on the home Wi-Fi: away from
home the tablet keeps working and syncs when it's back.

Until you install a small proxy on the tablet, the tablet keeps talking to
reMarkable's servers. Installing it takes SSH access to the tablet. A
reMarkable 1 or 2 has that already. A Paper Pro has it only in developer
mode, and turning that on wipes the tablet.

1. **Admin account:** open <http://rmfakecloud.laptop.local> and sign in with
   the username and password you want. The first sign-in creates the account.
2. **The laptop's address:** look up the laptop's IP address in GNOME
   Settings → Wi-Fi → the gear icon next to your network. The tablet can't
   use `laptop.local`. Set your router to always give the laptop this
   address (often called a DHCP reservation).
3. **Proxy on the tablet:** download `installer-rm12.sh` (reMarkable 1 or 2)
   or `installer-rmpro.sh` (Paper Pro) from
   <https://github.com/ddvk/rmfakecloud-proxy/releases>. Connect the tablet by
   USB. Its SSH password is under Settings → Help → Copyrights and licenses.
   Then, on a reMarkable 2 for example:

   ```bash
   scp installer-rm12.sh root@10.11.99.1:
   ssh root@10.11.99.1
   chmod +x installer-rm12.sh
   ./installer-rm12.sh install
   ```

   When it asks for your cloud URL, type
   `http://<the laptop's IP address>:3004`. The files on the tablet stay, and
   it uploads them to the laptop. On a Paper Pro, first do the extra step in the
   [proxy's README](https://github.com/ddvk/rmfakecloud-proxy#remarkable-paper-pro-and-remarkable-paper-pro-move),
   or the proxy is gone after a restart.
4. **Sign the tablet in:** on the tablet go to Settings → General → Account
   and set up the account. For the code it asks for, open Connect on
   rmfakecloud's page. To check, press Check sync under Settings → Storage.
5. **The `~/reMarkable` folder:** to have it send to rmfakecloud too, run
   `rmapi-fakecloud` in a terminal on the laptop. Type in a new code from
   Connect (it still points you to my.remarkable.com, but that code won't
   work here), then type `exit`. From then on the folder sends to
   rmfakecloud. Files already waiting go within the hour, or right away after
   `sudo systemctl restart remarkable-upload`.

- **After a tablet software update** the proxy is gone and the tablet signs
  out. Run `./installer-rm12.sh install` on the tablet again (the installer
  is still there; on a Paper Pro it's `installer-rmpro.sh`), then sign the
  tablet in again.
- **The laptop's address changed:** on the tablet run
  `./installer-rm12.sh setcloud http://<new address>:3004`.
- Its files live in `/var/lib/rmfakecloud`. Don't delete files there: the
  tablet deletes them too at its next sync.
- Turning handwriting into text and sending email from the tablet need
  accounts elsewhere (MyScript, a mail server) and aren't set up.

### Open WebUI

Open WebUI runs in Docker and moves to its newest release every Monday. Its
chats and settings live in `/var/lib/open-webui`. It has two kinds of models:

- **On the laptop**, through Ollama: download one under Admin Panel →
  Settings → Models (for example `llama3.2:3b` or `qwen3:8b`). The laptop has
  no graphics card for this, so the processor does the work: small models
  answer in seconds, big ones crawl. JobOps can use them too: pick Ollama in
  its AI settings, at `http://localhost:11434`.
- **Online** (OpenAI, OpenRouter, Anthropic, …): add the provider's API key
  under Admin Panel → Settings → Connections.

People who sign up after you can't use it until you approve them under Admin
Panel → Users.

### Home Assistant

Home Assistant finds many devices on the Wi-Fi by itself; they show up under
Settings → Devices & services. Install the Home Assistant app on your phone
and sign in with `http://homeassistant.laptop.local` (on an iPhone) or
`http://laptop.local:8123`. Like everything here it works only at home.

- **No add-ons:** this is Home Assistant on its own, without the Supervisor
  that add-ons need. Integrations work as usual.
- **An integration says a Python package is missing:** add the integration's
  name (the last part of its address on home-assistant.io, such as `hue` for
  `/integrations/hue`) to `extraComponents` in `configuration.nix`.
- Automations, scenes and scripts you make on the page are kept in
  `/var/lib/hass`; `configuration.yaml` comes from `configuration.nix`.

#### The Deebot vacuum, from a chat in Open WebUI

Type "posprzątaj łazienkę" in Open WebUI and the Ecovacs Deebot cleans only
the bathroom. The AI model does it through Home Assistant's MCP server, which
gives it Home Assistant's own tools, "clean an area" among them. The laptop
has everything this needs installed; set it up once on the pages:

1. **Add the Deebot.** In Home Assistant, Settings → Devices & services →
   Add integration → Ecovacs, and sign in with the email and password of
   the Ecovacs app. The Deebot needs to have mapped the home and have its
   rooms in the Ecovacs app.
2. **Give the rooms to Home Assistant.** Under Settings → Areas, labels &
   zones, create an area for each room the Deebot knows: Łazienka, Kuchnia,
   Salon, … For each one, add the other forms of the name as aliases
   (łazienkę, łazience) so the model's wording still finds it. Then open
   the Deebot's vacuum entity, click the cog, and under "Map vacuum segments
   to areas" pick the area for each of its rooms. If you redo the map or
   rename rooms in the Ecovacs app, Home Assistant opens a repair to redo
   this.
   To check it, run the `vacuum.clean_area` action under Developer tools →
   Actions with the area Łazienka: the Deebot should set off for the
   bathroom.
3. **Turn on the MCP server.** Settings → Devices & services → Add
   integration → Model Context Protocol Server, with the Assist API. The
   chat can control what's exposed to Assist (Settings → Voice assistants →
   Expose): vacuums, lights and switches are, by default; untick what the
   chat should leave alone. Then click your name at the bottom left →
   Security → Long-lived access tokens → Create token, call it Open WebUI and
   copy it.
4. **Connect Open WebUI.** Admin Panel → Settings → External Tools
   (Integrations in some versions) → +. Type: MCP (Streamable HTTP), URL:
   `http://127.0.0.1:8123/api/mcp`, Auth: Bearer, Key: the token. Save.
5. **Let the model use it.** Under Workspace → Models, edit the model you
   chat with and tick Home Assistant under Tools, so it's on in every chat
   (or turn it on in one chat under + → Tools). The model must be able to
   call tools: `qwen3:8b` on the laptop does, but on the processor it takes
   up to a minute to answer; an online model answers in seconds.

The token is kept in Open WebUI's settings, which only its admin sees. To
take the chat's access away, delete the token in Home Assistant.

#### Local voice assistant (Polish — "Hej Bob")

Speak directly to the laptop to control Home Assistant without opening an app
or sending audio to the cloud: say **"Hej Bob"**, wait for the soft chime, then
say e.g. **"Poodkurzaj mój pokój"**, **"Poodkurzaj mój pokój bez mopowania"**,
**"Posprzątaj cały dom"**, **"Posprzątaj cały dom bez sypialni"**, or a
compound/delayed command like **"Posprzątaj cały dom bez sypialni za godzinę i
włącz jazz playlistę na Spotify teraz"**.

Everything runs locally on the laptop: `wyoming-bob-wake` listens for
**"Hej Bob"** (using Silero VAD + Polish `faster-whisper tiny-int8`),
`wyoming-satellite` uses the laptop's microphone and speakers (even at the
login screen, with nobody logged in), `faster-whisper` (`small-int8`)
transcribes Polish speech, Home Assistant Assist runs simple commands instantly
and hands compound / delayed / multi-action commands to local Ollama
(`qwen3:4b-instruct`), and `Piper` (`pl_PL-gosia-medium`) speaks the reply
back.

- **Vac + mop by default:** Zgredek switches to `vacuum_and_mop` automatically
  on every cleaning command, and switches to `vacuum` (vac-only) only when you
  specify **"bez mopowania"** / **"tylko odkurz"** / **"samo odkurzanie"**.
- **Mapped rooms & aliases:** `Mój pokój` (*biuro*), `Kuchnia`, `Łazienka`,
  `Salon`, `Przedpokój` (*korytarz*, *hol*), and `Sypialnia` (*pokój kota*).
- **Cancel a delayed cleaning or AC command:** say **"Anuluj zaplanowane
  sprzątanie"** or **"Anuluj zaplanowaną klimatyzację"**.
- **Air conditioning (Gree):** say e.g. **"Włącz klimatyzację na wietrzenie"**,
  **"Wyłącz klimatyzację"**, or delayed/compound commands like **"Poodkurzaj w
  salonie, włącz klimatyzację na wietrzenie za 5 minut i włącz jazz teraz na
  Spotify"** (via `script.steruj_klimatyzacja`).
- **Spotify (via Music Assistant):** `services.music-assistant` runs at
  <http://music.laptop.local> with a local `snapclient` outputting to the
  laptop's speakers plus AirPlay support, connected to Home Assistant via the
  `music_assistant` integration so voice commands can search and play Spotify
  playlists directly via `script.odtworz_spotify` (and pause with **"Zatrzymaj
  muzykę"**).
- **Zgredek doesn't answer:** the Deebot drops off its Wi-Fi for minutes at a
  time (its own log shows 100% packet loss to the router with a strong
  signal), and Home Assistant then shows it as unavailable. Bob says so instead
  of "Zgredek rozpoczął": the script waits for Zgredek to come back, sends the
  job up to three times, checks that it set off (mop washing or cleaning), and
  if it never does, says it out loud on the laptop and leaves a notification in
  Home Assistant. Fewer drops: give the vacuum its own 2.4 GHz network or turn
  off Wi-Fi 6 / band steering for 2.4 GHz on the router.
- **"Nie mogę znaleźć … na Spotify":** Music Assistant's Spotify provider is
  signed out (its log says `Spotify playback authorization required`). Open
  <http://music.laptop.local> → Settings → Music providers → Spotify and sign
  in to Spotify again.
- **Spotify on the phone vs. Bob:** one Spotify account plays in one place at a
  time. When Bob starts music while the phone still holds the account, Music
  Assistant can lose the first start (`Spotify plays elsewhere now, stopping
  queue` in its log), so Bob starts it once more and takes the account over.
  Starting music on the phone while Bob plays moves the account to the phone and
  Bob stops; only a second Spotify account in Music Assistant avoids that.
- **"Na Macu" / "Nie widzę teraz odtwarzacza Mac":** the Mac plays through its
  AirPlay receiver. On the Mac: System Settings → General → AirDrop & Handoff
  → AirPlay Receiver on, *Allow AirPlay for: Anyone on the same network*.
  Music Assistant then finds it as **Mac mini (Mac)** but leaves Apple devices
  off until you enable it under Settings → Players (it becomes
  `media_player.mac_mini_mac` in Home Assistant). If the Mac asks for an
  AirPlay password, enter the same password in that player's settings.
- **AC in one room doesn't react:** a Gree unit that drops off the Wi-Fi shows
  as unavailable. Bob says so, waits up to 15 minutes for it to come back,
  then sends the command and says how it went (a newer command for that room
  replaces the waiting one; "anuluj klimatyzację" drops it). A DHCP
  reservation and a steady 2.4 GHz network on the router help.
- **"Bob" answers with a Google error (503, high demand):** Google's Gemini
  model is overloaded. Pick another one under Settings → Devices & services →
  Google Generative AI → Google AI Conversation (untick *recommended*); Bob
  uses `gemini-3.5-flash-lite`.
- **Check logs or tune volume:** `journalctl -fu wyoming-satellite` (or
  `wyoming-bob-wake`, `wyoming-faster-whisper-default`,
  `wyoming-piper-default`). Volume and mute follow PipeWire (`wpctl status` /
  GNOME volume keys).

### Nibomo

Nibomo is a flashcard app: it shows each card again just before you'd forget
it. It runs in Docker from Nibomo's own self-hosting setup, which the laptop
builds from a fixed release (`configuration.nix` says how to move it to a
newer one; the weekly updates don't). Nibomo works only over HTTPS, so its
names (`app`, `api`, `auth`, `mcp` and `media` under `nibomo.laptop.local`,
and `mail` for its sign-in codes) answer with a certificate from the
laptop's own certificate authority.
Devices that find only `laptop.local` (most Android phones, Windows) can't
use it.

1. **Trust the laptop's certificate authority on each device.** The laptop
   created it for itself, and it can vouch only for names under
   `laptop.local`: trusting it lets it vouch for no other website.
   - Mac: run this in a terminal (it asks for your password). Safari and
     Chrome trust it from then on. If Firefox still warns, import the file
     under Settings → Privacy & Security → View Certificates → Authorities.

     ```bash
     curl -fsSO http://laptop.local/laptop-ca.crt && sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain laptop-ca.crt
     ```

   - iPhone or iPad: open <http://laptop.local/laptop-ca.crt> in Safari and
     allow the download. In Settings, tap Profile Downloaded and install it.
     Then turn it on under Settings → General → About → Certificate Trust
     Settings.
   - Android, if it finds the `.laptop.local` names: install the file under
     Settings → Security → Encryption & credentials → Install a certificate →
     CA certificate. The browser accepts it; the Nibomo Android app doesn't,
     so it can't sync here.
2. **Sign in.** Nibomo starts by itself. The first time, the laptop builds
   its images, which takes several minutes (`journalctl -fu nibomo` shows how
   far it got). Once Glance shows Nibomo up, open
   <https://app.nibomo.laptop.local> and sign in with any address ending in
   `@laptop.local`, such as `me@laptop.local`. Nibomo emails a code to it,
   and the mail never leaves the laptop: it lands in the mailbox at
   <https://mail.nibomo.laptop.local>, where the code is in the subject.
   Use the same address on every device, so they share the same cards.
   Anyone on the home Wi-Fi can open that mailbox, and so sign in too.
3. **iPhone app:** install Nibomo from the App Store. In its settings, open
   Server, enter `https://nibomo.laptop.local` as the custom server, then
   sign in. It reaches the laptop only on the home Wi-Fi.

- **"The API is unavailable" although the page opens:** check step 1 on that
  device. A page let through a certificate warning works only at that one
  name, and Nibomo's page talks to `api.nibomo.laptop.local` too.
- **Importing cards:** a Nibomo package (a ZIP with `cards.json`) goes in
  under Library → Import → Import from Nibomo
  (<https://app.nibomo.laptop.local/library/import/nibomo>). A deck is a
  filter by tags: Library → Decks → New deck, with the tag the cards share.
- **Codes by real email** instead: set `SMTP_URL`, `SMTP_FROM` and
  `LOCAL_AUTH_ALLOWED_EMAILS` in `/var/lib/nibomo/env` (`sudoedit`), as
  Nibomo's
  [sign-in docs](https://github.com/kirill-markin/flashcards-open-source-app/blob/main/docs/self-hosting/sign-in.md)
  describe, and restart it with `sudo systemctl restart nibomo`.
- **AI chat** is off. To turn it on for every account, add
  `OPENAI_API_KEY=…` to `/var/lib/nibomo/env` and restart it.
- **Data:** cards are in Docker's volume `nibomo-selfhost_pgdata`, images in
  `nibomo-selfhost_objectdata`, its secrets in `/var/lib/nibomo/secrets`.
  Nibomo's backup guide
  ([backup-and-upgrade.md](https://github.com/kirill-markin/flashcards-open-source-app/blob/main/docs/self-hosting/backup-and-upgrade.md))
  applies with the same project name; its `infra/selfhost/.env` and
  `infra/selfhost/secrets` are `/var/lib/nibomo/env` and
  `/var/lib/nibomo/secrets` here.
- **The certificate authority** lives in `/var/lib/laptop-ca`. Keep its
  `ca.key` there: if it's lost, the laptop makes a new authority and every
  device has to trust that one instead.

### Adding a service

Every service in `hosts/laptop/configuration.nix` is meant for the home
Wi-Fi. When you add one, make it listen on every address, add its port to
`wifiTcpPorts` near the top of that file and its name and port to `webApps`
at the very top (that gives it `http://<name>.laptop.local`), then add it to
the Glance page.
Leave its `openFirewall` off: that would open the port on every network, cable
and IPv6 included. Anything not in the list stays blocked by the firewall.
Docker containers get the same treatment only with `networks = [ "host" ]`,
as JobOps has: a port published the usual Docker way gets past the firewall.
A service that needs HTTPS gets it like Nibomo: add its names to the
certificate the `laptop-ca` service signs, and give its nginx host
`forceSSL` with that certificate.

## Always on

The laptop never goes to sleep, so the services are reachable around the
clock: closing the lid does nothing, GNOME's automatic suspend is off (at the
login screen too), and suspend and hibernate are switched off altogether. No
one needs to be logged in. The screen still turns off when idle, and the power
button asks what to do. In a power cut it keeps running on battery and shuts
down cleanly when the battery is nearly empty; press the power button to start
it again.

Plugged in all the time, the battery sits at 100%, which wears it out faster.
If GNOME Settings → Power offers a charge limit ("Preserve Battery Health"),
turn it on.

## Day-to-day

- **Change something:** edit `hosts/laptop/configuration.nix` (from the Mac or
  from `~/nixos-config` on the laptop), commit, push. The laptop switches to it
  within about 5 minutes.
- **From the Mac:** `ssh pawel@laptop.local`, on the home Wi-Fi only and only
  with the Mac's key (`~/.ssh/id_ed25519`). Another computer needs its own
  public key added to `openssh.authorizedKeys.keys` first.
- **Apply right away:** `sudo systemctl start nixos-git-deploy`
- **See what happened:** `journalctl -u nixos-git-deploy`
- **Pause updates:** `sudo systemctl stop nixos-git-deploy.timer`
  (it comes back on the next reboot)

GitHub is the source of truth. A local `nixos-rebuild switch` of changes that
are not pushed gets replaced by `main` at the next check.

**If a push breaks the build,** the laptop keeps running its current system
and skips that commit. Push a fix and it moves on.

**If a push builds but the result is bad,** pick an older generation from the
boot menu to get going, then `git revert` the commit and push. Otherwise the
laptop switches back to the bad commit at the next check.

Kernel and driver updates take effect after a reboot. The laptop never reboots
on its own.

## Updates

`update-lock.yml` runs every Monday, moves nixpkgs to the newest
`nixos-26.05` commit (and Immich to the newest in NixOS unstable) and pushes
`flake.lock`, so the laptop gets security fixes without you doing anything. Run it by hand from the Actions tab any time.

When a new NixOS release is out (26.11 in late November), change
`nixos-26.05` in `flake.nix`, push, and the laptop
upgrades. Leave `system.stateVersion` as it is. With 26.11, also delete the
`nixpkgs-unstable` input and the `services.immich.package` line in
`flake.nix`: Immich only comes from unstable because 26.05's version has known
security holes.
