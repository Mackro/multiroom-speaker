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
> Assistant lives). If you pipe the script, use process substitution so the prompts can
> reach your keyboard:
>
> ```bash
> bash <(curl -sSL https://raw.githubusercontent.com/Mackro/multiroom-speaker/master/bootstrap.sh)
> ```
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
  fine-tuning per-client latency.

See [docs/DECISIONS.md](docs/DECISIONS.md) for the full rationale behind this design,
and [AGENTS.md](AGENTS.md) if you are an AI agent or developer extending the project.

---

## What the tool does on each Pi

1. Installs base packages and enables I2C (needed by HiFiBerry cards).
2. Detects the audio hardware (Pi model + HAT) and applies the correct device-tree
   overlay in `/boot/firmware/config.txt`. Falls back to an interactive menu if it
   can't be detected, and always lets you override.
3. Installs and configures the Snapcast client (`snapclient`), pointing it at your
   Music Assistant host (auto-discovered via mDNS, or you are prompted once).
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

# 2. Make noise directly
speaker-test -c2 -twav -l1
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
