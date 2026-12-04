# multiroom-speaker

Provision a Raspberry Pi as a **synchronized multi-room audio client** with a single
command. Run the tool on each Pi and it installs and configures everything needed for
that Pi to play music, in sync with every other room, driven by **Music Assistant**.

```bash
curl -sSL https://raw.githubusercontent.com/Mackro/multiroom-speaker/master/bootstrap.sh | bash
```

> You can also clone the repo and run `sudo ./bootstrap.sh` locally.
>
> **First run is interactive** (it may ask which audio HAT you have and where Music
> Assistant lives). Prompts always read directly from `/dev/tty`, so plain
> `curl | bash` works fine as long as you run it from a real interactive terminal
> (not cron, CI, or another fully non-interactive context).
>
> Re-runs are non-interactive, so `curl … | bash` is fine after the first setup.

---

## How the system fits together

```
                +--------------------------------------+
                |  Home Assistant OS box (always on)   |
                |                                      |
                |  Music Assistant add-on  -------.    |
                |   - Spotify (Premium)           |    |
                |   - Local / NAS library         |    |
                |   - Built-in Snapcast SERVER  <-'    |
                +------------------|-------------------+
                                   | (audio stream, LAN)
        .--------------------------+--------------------------.
        |                          |                          |
 +--------------+          +--------------+           +--------------+
 | Raspberry Pi |          | Raspberry Pi |           | Phone / PC   |
 | snapclient   |          | snapclient   |           | Snapdroid /  |
 | + DAC/AMP    |          | + jack       |           | Snapweb      |
 +--------------+          +--------------+           +--------------+
   Living room               Kitchen                    (optional)
```

- **Music Assistant (MA)** is the brain. It holds your Spotify Premium and local/NAS
  library and hosts the Snapcast **server**. It runs as a Home Assistant OS add-on on
  your existing HA box — **not** on the Pis.
- **This tool** turns each Raspberry Pi into a Snapcast **client** with the correct
  audio hardware configuration.
- **Control** is from your Android phone via the Home Assistant app / Music Assistant
  dashboard (choose source, which rooms play, per-room volume). Snapdroid is used for
  fine-tuning per-client latency. Optionally, you can also pick your speakers straight
  from the **Spotify app** via Spotify Connect (see
  [Optional: play from the Spotify app](#optional-play-from-the-spotify-app-spotify-connect)).

See [docs/DECISIONS.md](docs/DECISIONS.md) for the full rationale behind this design,
and [AGENTS.md](AGENTS.md) if you are an AI agent or developer extending the project.

---

## What the tool does on each Pi

1. Installs base packages and enables I2C (needed by HiFiBerry cards).
2. Detects the audio hardware (Pi model + HAT) and applies the correct device-tree
   overlay in `/boot/firmware/config.txt`. Falls back to an interactive menu if it
   can't be detected, and always lets you override. Makes that card the ALSA
   `default` device (`/etc/asound.conf`), so it is used instead of HDMI.
3. Installs and configures the Snapcast client (`snapclient`), pointing it at your
   Music Assistant host (auto-discovered via mDNS, or you are prompted once) and
   playing explicitly to your audio card (`-s plughw:CARD=<card>,DEV=0`).
4. Optionally sets the hostname / room name.
5. Saves your answers to `/etc/multiroom-speaker/config.yml` so **re-running the tool
   is non-interactive and only changes what is out of date** (idempotent).

### Supported audio hardware

| Hardware                                   | Overlay applied      |
| ------------------------------------------ | -------------------- |
| Built-in 3.5mm jack (Pi 4 / Pi 3 only)     | onboard (`vc4`)      |
| HiFiBerry DAC+ / DAC+ Pro / DAC2           | `hifiberry-dacplus`  |
| HiFiBerry DAC+ Zero / DAC+ Light / MiniAmp | `hifiberry-dac`      |
| HiFiBerry AMP2 / AMP+                       | `hifiberry-amp`      |
| HiFiBerry AMP4                              | `hifiberry-amp4`     |
| Other                                      | manual overlay entry |

> The Raspberry Pi **Zero W has no analog jack**, so it always needs a DAC or AMP HAT.

> **No PipeWire/PulseAudio needed.** snapclient plays straight to ALSA, so you don't
> need `pipewire-alsa`. If you installed it as a workaround, you can remove it again
> (`sudo apt remove pipewire-alsa`); the tool's `/etc/asound.conf` takes precedence anyway.

---

## Prerequisites

### On each Raspberry Pi

- **Raspberry Pi OS Lite (Bookworm, 64-bit recommended)** already flashed and booted.
- The Pi is **already on your network** with **SSH enabled**. The easiest way is to
  preset WiFi, hostname, SSH, and locale in **Raspberry Pi Imager** when writing the
  SD card. This tool does **not** manage WiFi credentials or flash the OS.

### On your Home Assistant box (one-time, done in the HA UI)

This tool provisions the **players**. The **source/server** is Music Assistant, which
you set up once in Home Assistant:

1. **Install the Music Assistant add-on**
   Home Assistant → *Settings → Add-ons → Add-on Store* → search **Music Assistant**
   → *Install* → *Start*. (Or use the one-click button on
   <https://www.music-assistant.io/installation/>.)
2. **Add the Snapcast player provider**
   In Music Assistant → *Settings → Providers → Add Provider → Snapcast*. This starts
   MA's **built-in Snapcast server**, which the Pis connect to. Leave it on the default
   built-in server. The stream name must remain `default`.
3. **Add the Spotify music provider**
   *Settings → Providers → Add Provider → Spotify* and complete the authentication.
   Requires a **Spotify Premium** account. (Spotify now expires refresh tokens roughly
   every 6 months, so you will need to re-authenticate occasionally.)
4. **Add your NAS / local music**
   *Settings → Providers → Add Provider →* **SMB** (for a NAS share) or **Filesystem**
   (for a locally-mounted folder). Point it at your music. MA reads it here, so the
   Pis do **not** need any NAS access themselves.
5. **Control from Android**
   Install the **Home Assistant** app and open the Music Assistant dashboard, or open
   `http://<HA-IP>:8095` in a browser. Choose the source, pick which rooms/players
   play, and set per-room volume. Install **Snapdroid** if you want to fine-tune
   per-client latency.

> Networking note: Home Assistant / Music Assistant and all Pi players must be on the
> **same flat LAN** (no VLAN separation), because discovery and streaming rely on mDNS.

### Optional: play from the Spotify app (Spotify Connect)

Searching Spotify inside Music Assistant can be slow. Music Assistant's
[Spotify Connect plugin](https://www.music-assistant.io/plugins/spotify-connect/)
makes your speakers show up in the **Spotify app's device picker** (the speaker icon),
next to devices such as your TV. You then browse and search in the Spotify app, and
the audio still goes through Music Assistant and its Snapcast server to the Pis, in
sync.

Nothing changes on the Pis. All of this is set up in Music Assistant:

1. **(Recommended) Create a group for whole-house playback**
   *Settings → Players → Add group player*, choose the **Sync group** type, give it a
   name (e.g. `Whole house`) and select your Snapcast players. A group is exposed to
   Spotify as one device, so all rooms play together. Skip this if you only want to
   pick individual rooms.
2. **Add the plugin**
   *Settings → Plugins → Add a plugin → Spotify Connect*. It only needs to be added once.
3. **Choose a playback engine**
   - **Spotify Soloist** (official, recommended by MA): the setup guides you through
     creating a personal API key on Spotify's developer site (needs a Premium account).
     MA downloads Soloist from Spotify's servers on your behalf. MA notes that
     Spotify's terms don't clearly allow this use, so it is at your own risk.
   - **go-librespot** (community): no API key needed, but it is intended for Premium
     accounts created **before December 2024** and can break when Spotify changes
     things.
4. **Select which players appear in Spotify**
   Open the plugin's settings and, under **Connected players**, tick each room and/or
   the group from step 1. Each one is advertised as its own Spotify Connect device.
   **Advertised device name** controls how they are named (default:
   `Player name | Music Assistant`).
5. **Play**
   Open the Spotify app on a phone/computer **on the same network**, start playing
   something, tap the speaker icon and choose the room or group.

Good to know:

- Picking another device in the Spotify app stops the MA player. Stopping playback in
  MA releases the device in Spotify.
- There can be a short delay between an action in the Spotify app and hearing it,
  because of buffering across the Snapcast clients.
- **Devices missing or stuck on "Connecting"?** Check that the phone is on the same
  network as Home Assistant. On Home Assistant OS, Soloist also announces itself on
  internal Docker networks the phone can't reach. Retry pairing from a different
  device (phone vs. computer). If streaming still misbehaves, set **Bind to** under
  MA's *Settings → Core → Streams* to the HA box's LAN IP.

---

## Re-running / updating

Just run the tool again on a Pi. It pulls the latest version of this repo, reuses your
saved answers, and applies only the changes that are needed. A clean re-run reports no
changes.

---

## Verifying a Pi after setup

```bash
# 1. Sound card present (after the reboot the tool may request)
aplay -l

# 2. Make noise directly (stop snapclient first; only one program can use the card)
sudo systemctl stop snapclient
speaker-test -c2 -twav -l1
sudo systemctl start snapclient
# or: aplay /usr/share/sounds/alsa/Front_Center.wav

# 3. Snapclient running and connected
systemctl is-active snapclient
journalctl -u snapclient -n 20 --no-pager
```

Then the client should appear in Music Assistant's Snapcast provider (and in
Snapweb / Snapdroid) and play in sync with your other rooms.

---

## Repository layout

```
bootstrap.sh              # Entry point: installs Ansible, pulls repo, runs the playbook locally
ansible/
  site.yml                # Main playbook (runs against localhost)
  inventory.ini           # Local inventory
  group_vars/all.yml      # Defaults (overridden by the saved per-host config)
  roles/
    common/               # Base packages, I2C
    audio_hardware/       # Detect card, apply device-tree overlay, ALSA config
    snapclient/           # Install + configure the Snapcast client
    identity/             # Optional hostname / room name
docs/
  DECISIONS.md            # Architecture Decision Records (why things are the way they are)
AGENTS.md                 # Orientation for future developers / AI agents
```
