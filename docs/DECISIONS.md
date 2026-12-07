# Architecture Decision Records

This log captures the decisions behind **multiroom-speaker** and *why* they were made,
for both humans and AI agents continuing the work. Newest decisions are appended at the
bottom. Each ADR is intentionally short.

Format: **Context → Decision → Consequences / trade-offs.**

---

## ADR-0001: Foundation — Music Assistant + Snapcast

**Context.** The goal is synchronized multi-room playback of Spotify (Premium) and a
local/NAS library, controllable from an Android phone (which rooms play, source, and
per-room volume). The inspiration article uses Mopidy + Iris + Snapcast. The user
already runs **Home Assistant OS** and has a **Spotify Premium** account. Candidates
considered: (A) Mopidy + Iris + Snapcast, (B) Music Assistant + Snapcast,
(C) Snapcast + librespot with native Spotify-app control, (D) fork an existing turnkey
project such as IoTSound/balenaSound.

**Decision.** Use **Music Assistant (MA) + Snapcast**.

**Consequences.**
- MA is actively maintained, integrates natively with the user's existing Home
  Assistant, and unifies Spotify + local/NAS into one library with one Android-friendly
  UI (HA app / MA dashboard).
- MA has a **built-in Snapcast server**, so multi-room sync needs no separate server
  software — Pis are pure clients (see ADR-0002).
- Spotify is controlled from the MA/HA UI, not the native Spotify app. Acceptable given
  the unified-control requirement. (Amended by ADR-0016: MA's Spotify Connect plugin
  optionally adds native Spotify-app control without changing this foundation.)
- (D) IoTSound/balenaSound is unmaintained and image/balenaCloud-based, not a
  "run a script on Raspberry Pi OS" tool — rejected.
- Mopidy (A) would also work and is closest to the article, but MA is a better fit given
  the pre-existing Home Assistant + the desire for a modern maintained stack.

---

## ADR-0002: Topology — MA is the brain/server; each Pi is a Snapcast client only

**Context.** Music Assistant runs its own built-in Snapcast server when its Snapcast
provider is enabled. Clients connect to `<MA_HOST>:1704/1705`. MA requires 64-bit and
a Pi 4+/2 GB and is intended to run on the always-on HA box.

**Decision.** Music Assistant runs on the **existing Home Assistant OS box** as an
add-on and acts as source + Snapcast **server**. Each Raspberry Pi runs only a Snapcast
**client** plus its audio-hardware configuration. **This tool provisions the Pi
clients** and does not install MA.

**Consequences.**
- The tool's scope is small and well-defined: audio hardware + `snapclient`.
- The NAS/local library is configured once **in MA**; the Pis need no NAS access.
- Installing/configuring the MA add-on and its providers is a documented **manual**
  prerequisite (README), not automated. Automating it via the HA API was rejected as
  fragile and out of scope for a per-Pi provisioner.
- HA/MA and all Pis must share one flat LAN (mDNS discovery + streaming).

---

## ADR-0003: Implementation — Ansible driven by a bootstrap script

**Context.** The tool must download/install/configure everything on the target Pi, be
re-runnable so that it only changes what is needed (idempotent), and be maintainable by
future humans/agents. Options: (A) single Bash script, (B) Ansible + bootstrap,
(C) Python CLI.

**Decision.** A tiny **`bootstrap.sh`** (invoked via `curl … | bash` or run locally)
installs Ansible + git if missing, pulls this repo, and runs an **Ansible** playbook
locally against `localhost` (`ansible-playbook -c local`).

**Consequences.**
- Ansible provides robust idempotency for free and is itself an established tool (fits
  the "prefer existing tools over DIY" requirement).
- Roles are readable and easy to extend (e.g. future AirPlay/Bluetooth roles).
- Slight bootstrap cost: Ansible must be installed on the Pi first (handled by
  `bootstrap.sh`, idempotently).
- The tool runs **per-Pi on the device itself**, matching "run on the target hardware".
  A central "provision all Pis" mode can be added later without changing the roles.

---

## ADR-0004: Pre-conditions — assume OS + network already set up

**Context.** The Pi must be online for the tool to download packages. Raspberry Pi
Imager can already preset WiFi, hostname, SSH, and locale when flashing the SD card.

**Decision.** The tool assumes **Raspberry Pi OS Lite (Bookworm)** is already flashed
and the Pi is **already on the network with SSH**. The tool owns only the audio stack
(overlay, ALSA, `snapclient`, service, optional hostname/room). It does **not** manage
WiFi credentials or flash the OS.

**Consequences.**
- Avoids re-implementing what Raspberry Pi Imager does well, and avoids handling WiFi
  secrets.
- Documented clearly as a prerequisite in the README.

---

## ADR-0005: Audio hardware — auto-detect with menu fallback and manual override

**Context.** Supported hardware includes the onboard 3.5 mm jack (Pi 4/3 only; the
Zero W has no jack) and several HiFiBerry DAC/AMP HATs. HATs with an EEPROM expose their
identity under `/proc/device-tree/hat/`; several HiFiBerry cards (e.g. DAC+ Zero/Light)
have **no** EEPROM and cannot be auto-detected reliably. Each card maps to a device-tree
overlay in `/boot/firmware/config.txt`.

**Decision.** **Auto-detect** the Pi model and HAT where possible (device-tree HAT
EEPROM + I2C probing); **fall back to an interactive menu** when detection is
inconclusive; always allow a **manual overlay override**. Supported mapping:

| Hardware                                   | Overlay             |
| ------------------------------------------ | ------------------- |
| Built-in 3.5mm jack (Pi 4 / Pi 3 only)     | onboard (`vc4`)     |
| HiFiBerry DAC+ / DAC+ Pro / DAC2           | `hifiberry-dacplus` |
| HiFiBerry DAC+ Zero / DAC+ Light / MiniAmp | `hifiberry-dac`     |
| HiFiBerry AMP2 / AMP+                       | `hifiberry-amp`     |
| HiFiBerry AMP4                              | `hifiberry-amp4`    |
| Other                                      | manual overlay      |

**Consequences.**
- Works hands-free for EEPROM HATs; still supports the common EEPROM-less HiFiBerry
  cards via the menu.
- The overlay choice is saved (ADR-0007), so re-runs are non-interactive.
- Applying/removing an overlay requires a **reboot**; the tool triggers/asks for one
  only when `config.txt` actually changed.
- Uses `/boot/firmware/config.txt` (Bookworm path), not the legacy `/boot/config.txt`.

---

## ADR-0006: Scope of v1 — Snapcast client only

**Context.** MA already delivers Spotify + local/NAS to all rooms in sync. Each Pi
*could* additionally run its own AirPlay (shairport-sync) and/or Bluetooth receiver for
direct casting to one speaker.

**Decision.** **v1 installs only the Snapcast client + audio hardware.** AirPlay and
Bluetooth per-Pi receivers are deferred to future optional roles.

**Consequences.**
- Keeps the first version small, reliable, and fully covering the stated needs.
- The Ansible role structure leaves room to add `airplay` / `bluetooth` roles later,
  toggled by variables.
- **Amended by ADR-0018:** an optional `bluetooth` role now exists, but as a bridge
  *into* Music Assistant (so rooms stay in sync), not as a direct per-Pi receiver.

---

## ADR-0007: Idempotent re-runs via a persisted config file

**Context.** The tool must be re-runnable and only change what is needed; first-run
answers (hardware, MA host, room name) should not be re-asked.

**Decision.** On first run the tool prompts for the few required inputs and writes them
to **`/etc/multiroom-speaker/config.yml`**. Ansible loads this file if present so
subsequent runs are non-interactive; each task is written to be idempotent.

**Consequences.**
- Re-running (or running a newer version) applies only outstanding changes; a clean
  re-run reports `changed=0`.
- Users can edit `/etc/multiroom-speaker/config.yml` to change settings, then re-run.

---

## ADR-0008: Snapclient version source — apt first, official .deb fallback

**Context.** Music Assistant's built-in Snapcast server requires clients compatible with
server ≥ 0.27. Debian **Bookworm** ships `snapclient` 0.27.x via apt, which is
compatible. Newer upstream `.deb` packages exist on the Snapcast GitHub releases.

**Decision.** Install `snapclient` from **apt** by default. If the apt version is older
than the required minimum, fall back to downloading the matching **official `.deb`** from
the Snapcast GitHub releases (canonical repo `snapcast/snapcast`; the older
`badaix/snapcast` URLs redirect there). Idempotency is enforced by comparing the
installed version before acting. The fallback download is **integrity-checked against a
pinned SHA256** recorded per architecture for the pinned fallback version + Debian
codename; when no matching digest is available (custom version/codename/arch) the check
is skipped with a warning rather than failing.

**Consequences.**
- Uses the distro package on Bookworm (simple, signed, auto-updating with apt).
- Still works on older bases via the `.deb` fallback.
- The pinned checksum protects the one non-apt download from tampering/corruption; it
  must be updated together with `ms_snapclient_fallback_version` (defaults to a known
  release, currently 0.35.0, with digests for arm64/armhf/amd64 on Bookworm).
- Avoids Snapcast server 0.30.0, which MA does not support (only relevant if an external
  server is ever used; not applicable to the built-in server).

---

## ADR-0009: MA host targeting — mDNS discovery with prompt fallback

**Context.** Each `snapclient` needs the address of the Music Assistant host. MA
advertises the Snapcast server over mDNS (`_snapcast._tcp`).

**Decision.** Try to **auto-discover** the MA/Snapcast host via mDNS (avahi). If
discovery fails or is ambiguous, **prompt** the user for the MA host/IP and save it
(ADR-0007).

**Consequences.**
- Zero-config in the common case; robust when mDNS is flaky (prompted value is
  persisted and reused).

---

## ADR-0010: Volume — software mixer by default

**Context.** Snapclient can control volume via a software mixer or a hardware ALSA
mixer control, which varies by card.

**Decision.** Default to the **software** mixer (works on every card). Allow opting into
a hardware mixer via configuration.

**Consequences.**
- Reliable out of the box across onboard/DAC/AMP hardware; power users can switch to the
  hardware mixer for the specific card if desired.

---

## ADR-0011: Public repository under the MIT License

**Context.** The repo will be published publicly so the `curl … | bash` install works
without authentication. It holds no secrets (per-install state lives in
`/etc/multiroom-speaker/config.yml`, outside the repo) and it *installs* rather than
*redistributes* third-party software (apt packages, the official snapclient `.deb`),
which raises no licensing issues. A license is needed so others know the terms and to
disclaim liability.

**Decision.** Publish publicly and license the project under the **MIT License** — the
most common choice for small provisioning tools, Ansible roles, and Snapcast-adjacent
projects.

**Consequences.**
- Permissive reuse with a clear liability disclaimer (important for a tool that runs as
  root and edits the boot config).
- Compatible with the licenses of everything it installs (it does not bundle them).
- Does not relicense any third-party software; those retain their own licenses (e.g.
  Snapcast is GPL-3.0 and is downloaded from upstream, not redistributed here).

---

## ADR-0012 (superseded by ADR-0013): Interactive prompts use a raw `read` from `/dev/tty`, not `ansible.builtin.pause`

**Context.** On real Raspberry Pi hardware, `ansible.builtin.pause` (used to prompt for
audio hardware selection, a manual overlay name, and the Music Assistant host) failed
with `[Errno 25] Inappropriate ioctl for device`. This is a known, still-open
ansible-core bug: `pause` performs raw `termios`/`tty` ioctl calls that fail in many
real terminal setups (SSH sessions, `become`, or non-standard TTYs), regardless of
whether input is actually redirected. It affects modern ansible-core versions and has
no reliable, general workaround upstream.

**Decision (superseded).** Do not use `ansible.builtin.pause` for interactive input.
Instead, print the prompt text with `ansible.builtin.debug`, then read the answer with
a plain `ansible.builtin.shell` task that runs
`read -r REPLY < /dev/tty && printf '%s' "$REPLY"` and register `.stdout`.

**Why this was superseded.** On the same hardware, this failed too, with a different
error: `/bin/bash: line 1: /dev/tty: No such device or address` (`ENXIO`, not
`ENOTTY`). Unlike `pause` (which runs as an action plugin directly on the controller),
`shell`/`command` tasks execute via the connection plugin's module subprocess, which
Ansible runs in its own detached session for process-group/timeout handling — that
subprocess has **no controlling terminal at all**, so `/dev/tty` cannot be opened at
any level (`become` or not). This confirmed no Ansible *task* (of any kind) can
reliably do interactive terminal I/O. See ADR-0013 for the actual fix.

---

## ADR-0013: All interactive prompting moved out of Ansible and into `bootstrap.sh`

**Context.** ADR-0012 and its predecessor both tried to make an Ansible task read
from the terminal, and both failed on real Raspberry Pi hardware for different,
fundamental reasons (see ADR-0012's "why superseded" note). The common thread: Ansible
task execution — whether an action plugin like `pause` or a module subprocess like
`shell` — cannot reliably access the real controlling terminal. `bootstrap.sh`,
however, runs as a plain shell script directly in the user's terminal (or with
`/dev/tty` available even under `curl | bash`), so it can prompt reliably.

**Decision.** Ansible tasks never prompt. Instead:
- A new lightweight playbook, `ansible/detect.yml`, runs first: it gathers facts,
  auto-detects the audio card, and tries mDNS discovery of the Snapcast server —
  read-only, no prompts, no system changes — then writes the results to a dotenv-style
  file (`ms_detect_output`, default `/run/multiroom-speaker-detect.env`).
- `bootstrap.sh` runs `detect.yml`, sources that file, and if anything is still
  unresolved (`NEED_CARD_PROMPT` / `MA_HOST_NEEDED`), prompts the user with plain bash
  `read -rp ... < /dev/tty`.
- `bootstrap.sh` then runs the main `ansible/site.yml` play, passing any answers it
  collected as `--extra-vars` (`ms_audio_card`, `ms_audio_overlay`, `ms_ma_host`).
- The role task files (`audio_hardware/tasks/prompt.yml`,
  `snapclient/tasks/discover.yml`) now only resolve persisted/auto-detected/extra-var
  values; if a value is still missing when they run, they `fail` with a message
  pointing back at `bootstrap.sh` instead of trying to prompt.

**Consequences.**
- Prompting is now done the same way as any other robust `curl | bash` installer
  (plain `read` in the top-level script), sidestepping Ansible's terminal-access
  limitations entirely.
- `bootstrap.sh` grew a detection/prompt/re-invoke phase; slightly more moving parts,
  but each piece (detect playbook, dotenv handoff, prompt, extra-vars) is simple and
  independently testable.
- Card-menu text and valid keys are rendered once by Ansible (from
  `ms_supported_cards` / `ms_card_menu_order` in `group_vars/all.yml`) and consumed by
  bash, so the two stay in sync without duplicating the catalogue in bash.
- Re-runs with a fully persisted config (`ms_audio_card` and `ms_ma_host` both set)
  never prompt, consistent with ADR-0007.

---

## ADR-0014: Don't start snapclient in the same run that requires a reboot

**Context.** On real hardware, the first run that both selects a DAC/AMP HAT (or
switches on/off onboard audio) and installs snapclient hit
`Job for snapclient.service failed because start of the service was attempted too
often` (systemd's start-limit). Cause: changing `ms_audio_overlay` edits
`/boot/firmware/config.txt`, but the new/removed ALSA device only exists after a
reboot (per ADR: this tool never reboots silently). The `snapclient` role, in the same
run, still tried to enable *and start* the service immediately; it crash-looped
against the not-yet-available audio device until systemd refused further attempts —
which then made the `ansible.builtin.systemd` restart task itself fail non-idempotently.

**Decision.** In `roles/snapclient/tasks/configure.yml` and
`roles/snapclient/handlers/main.yml`, split "enable" from "start/restart": the service
is always enabled, but starting/restarting is skipped whenever `ms_reboot_required` is
true for the current run (with a debug message telling the user to reboot). Before any
start/restart attempt, also run `systemctl reset-failed snapclient.service`
(best-effort, ignored if it fails) to clear any crash-loop state left over from a prior
attempt, so re-runs after the reboot succeed instead of being blocked by systemd's
start-limit memory.

**Consequences.**
- The overlay-changing run finishes cleanly with a clear "reboot required, snapclient
  will start automatically after reboot" message instead of a hard failure.
- `ms_reboot_required` is a same-run fact (not persisted to `config.yml`); if the user
  re-runs the tool again *without* rebooting after an overlay change, the guard no
  longer applies (no new change is detected) and a start could be attempted before the
  hardware is ready. The `reset-failed` step makes that recoverable, but the
  recommended flow is still: reboot when told to, then re-run if needed.

---

## ADR-0015: Explicitly resolve the ALSA output device instead of using "default"

**Context.** After ADR-0014's fix, snapclient still crash-looped (start-limit hit
again) on real hardware, this time with `(Alsa) Exception: Can't open default, error:
Unknown error 524`. Cause: `ms_soundcard` defaults to empty, so snapclient's `-s`
option was never set and it opened the ALSA `"default"` PCM. On a Raspberry Pi,
`"default"` is ambiguous — the Pi always exposes one or two `vc4-hdmi` (HDMI audio)
cards in addition to whichever analog jack/HAT card is active, and `"default"` can
resolve to an HDMI output. Opening an HDMI audio device fails (with an
unhelpful/non-standard error) when no display is attached or it doesn't support the
requested format, which is exactly the failure mode observed.

**Decision.** Add `roles/snapclient/tasks/resolve_soundcard.yml`, run from
`configure.yml` before the systemd unit is written. When `ms_soundcard` isn't already
set (persisted/manual override wins) and no reboot is pending (so the card is expected
to physically exist), it runs `aplay -l`, picks the first card line that is **not**
`vc4hdmi*`, extracts its ALSA card id, and sets
`ms_soundcard: "plughw:CARD=<id>,DEV=0"`. `plughw` (rather than `hw`) lets ALSA convert
rate/format/channels transparently, so it doesn't matter if the hardware's native
format differs from what snapclient streams. If no non-HDMI card is found, it logs a
warning and leaves snapclient on `"default"` (unchanged behavior, not a regression).

**Consequences.**
- Onboard jack and every supported HiFiBerry HAT now get an unambiguous, explicit ALSA
  target instead of relying on card ordering/`"default"` resolution.
- The resolved value is persisted in `config.yml` like any other answer (ADR-0007), so
  it's computed once and reused idempotently.
- Assumes at most one non-HDMI playback card is present at a time, which matches this
  tool's model (onboard audio is disabled in the boot config whenever a HAT overlay is
  set — see `apply_overlay.yml`). A user with additional third-party sound cards should
  set `ms_soundcard` manually in `/etc/multiroom-speaker/config.yml`.
- **Amended by ADR-0017:** the `aplay -l` lookup was skipped whenever a reboot was
  pending, which is always the case on a first run with a HAT, so `ms_soundcard` stayed
  empty. The card id now comes from the card catalogue first.


---

## ADR-0016: Optional Spotify-app control via MA's Spotify Connect plugin

**Context.** Searching/browsing Spotify inside the Music Assistant UI is noticeably
slower than in the native Spotify app. The user wants to pick the speakers from the
Spotify app's device picker (like a TV or other Spotify Connect device). ADR-0001
accepted MA/HA-only control. Two ways to get native Spotify-app control:
(A) Music Assistant's built-in **Spotify Connect plugin**, which advertises any MA
player or group as a Spotify Connect device (engine: official Spotify Soloist or
community go-librespot); (B) a per-Pi `librespot`/raspotify role.

**Decision.** Use **(A)** as an **optional, documented, manual MA setting** (README
"Optional: play from the Spotify app"). Recommend exposing an MA **sync group** of the
Snapcast players for whole-house playback. No changes to the Pi roles.

**Consequences.**
- Audio path is unchanged (Spotify → MA → built-in Snapcast server → snapclients), so
  multi-room sync is preserved; only control/browsing moves to the Spotify app.
- Stays within ADR-0002: configured in MA, not automated by this tool.
- (B) rejected: per-Pi librespot bypasses Snapcast, so rooms would not play in sync,
  and feeding librespot into MA's built-in server is outside this project's scope.
- Depends on MA/Spotify behavior outside our control: Soloist use is at the user's own
  risk per MA's docs, go-librespot may not work for newer accounts, and Soloist
  discovery can be flaky on Home Assistant OS because of internal Docker networks
  (documented troubleshooting in the README).

---

## ADR-0017: Known ALSA card ids per card + system-wide ALSA default

**Context.** On a Pi Zero 2 W with a HiFiBerry AMP, a fresh setup produced no sound:
neither `speaker-test` nor snapclient played anything until the user installed
`pipewire-alsa` and manually added `-s` to snapclient. Cause: the first run adds the HAT
overlay, so a reboot is pending, and ADR-0015's `aplay -l` lookup was skipped (the card
doesn't exist yet). `ms_soundcard` was persisted empty and everything used ALSA's
`"default"` — card 0, which is HDMI (`vc4hdmi`) on that Pi. `pipewire-alsa` only "fixed"
it by rerouting `"default"` through a per-user PipeWire session; that isn't available to
the `snapclient` system service, adds a heavyweight dependency, and can hold the device.

**Decision.**
- Each `ms_supported_cards` entry declares its `alsa_card_id` (the id shown by
  `aplay -l` once the overlay is active): `sndrpihifiberry` for all HiFiBerry cards
  (their drivers name the card `snd_rpi_hifiberry_*`, which ALSA truncates to 15 alnum
  chars), `Headphones` for the onboard jack. This is known before the reboot.
- New `audio_hardware/tasks/alsa.yml` sets `ms_alsa_card_id` from the catalogue; for
  `manual` cards it falls back to the first non-HDMI card in `aplay -l` (only when no
  reboot is pending — otherwise re-run after rebooting). When `aplay -l` runs and the
  expected id is missing, it warns.
- It writes `/etc/asound.conf` making `pcm.!default`/`ctl.!default` the selected card
  (via `plug`), so `speaker-test` and other ALSA tools work without `-D`. It takes
  precedence over `pipewire-alsa`'s `conf.d` default if that is installed.
- The snapclient role derives `ms_soundcard: plughw:CARD=<ms_alsa_card_id>,DEV=0` from
  it (a persisted/manual `ms_soundcard` still wins). Do **not** install `pipewire-alsa`.

**Consequences.**
- First runs with a known HAT get a correct `-s` and ALSA default before the reboot;
  existing installs with an empty `ms_soundcard` are fixed on the next re-run.
- Adding a new board requires its `alsa_card_id` (see AGENTS.md).
- Any pre-existing `/etc/asound.conf` is replaced (a backup is kept next to it).

---

## ADR-0018: Audiobooks from BookBeat — AirPlay Receiver, plus an optional Bluetooth → MA bridge

**Context.** The user wants to play audiobooks from the **BookBeat** app (iPhone and
Android) on the speakers. BookBeat has no Music Assistant provider (DRM-protected
streams; only an open feature request) and can output only to **AirPlay** (iOS) and
**Google Cast** (Android + iOS). MA cannot act as a Google Cast receiver. MA does offer
receiver plugins: **AirPlay Receiver** (any player or group as an AirPlay target),
**AriaCast Receiver** (Android app captures phone audio; early-stage, single sender, may
be blocked by apps that forbid audio capture), **VBAN Receiver** (raw UDP PCM, started by
hand), and — from MA 2.11 — **Sendspin Source** (Live Inputs with automatic playback on
a chosen player/group when a signal is detected). A per-Pi Bluetooth receiver playing
straight to its own speaker (ADR-0006's original idea) would not be in sync with the
other rooms.

**Decision.**
- **iOS:** document MA's AirPlay Receiver plugin (manual MA setting, no Pi changes).
- **Android:** add an optional, off-by-default `bluetooth` role (`ms_enable_bluetooth`)
  that makes a Pi a Bluetooth A2DP sink and forwards the audio to MA as a Sendspin
  source, so MA plays it on any group in sync:
  `bluealsa` (A2DP sink only) → `bluealsa-aplay` → ALSA loopback (`snd-aloop`,
  `ms_bt_playback`) → `sendspin source` capturing `ms_bt_capture` → MA.
  Both loopback ends are pinned to 48 kHz/S16/stereo (MA's Live Input format) via
  `plug` PCMs in `/etc/alsa/conf.d/60-multiroom-bt.conf`; PortAudio lists such PCMs by
  name, which is how `--audio-device ms_bt_capture` resolves.
- Document AriaCast as an experimental, no-Pi alternative for Android.
- Sendspin over VBAN: auto-start on signal, compressed (FLAC) transport, pairing/
  encryption, and an official Linux client; VBAN would need a sender built from source
  and a manual start in MA for every session. Chosen with the user, accepting that it
  needs MA ≥ 2.11 (release-candidate at the time).
- `sendspin source` is not in a PyPI release yet, so the role installs a **reviewed,
  pinned upstream git commit** (`ms_sendspin_commit`) with **uv** and a uv-managed
  Python 3.13 (sendspin needs ≥ 3.12; Bookworm ships 3.11) under
  `/opt/multiroom-speaker`. uv itself is a pinned release with a pinned SHA256 (as in
  ADR-0008). Idempotency: a marker file records the installed spec; uv only runs when it
  changes. The service runs as a systemd `DynamicUser` in the `audio` group; its state
  dir keeps the MA pairing.
- **Phone pairing** is closed by default. A small BlueZ agent (`multiroom-bt-agent`,
  NoInputNoOutput / "Just Works") accepts pairing only while the adapter is pairable,
  i.e. during a time-limited window opened by `sudo multiroom-bt-pair [seconds]`, and
  marks accepted devices trusted so they reconnect later.

**Consequences.**
- iPhone users need nothing from this repo; Android users get synced multi-room
  playback from any app, at ~1–3 s latency (fine for audiobooks), with the phone as
  remote.
- The bridge requires 64-bit Pi OS (numpy/av/uv Python only ship 64-bit ARM builds);
  the role fails clearly on 32-bit.
- Bluetooth and Wi-Fi share one radio on Pi 3 / Zero 2 W; a bridge on those may drop
  out. Ethernet or a USB dongle is recommended (README).
- The `Loopback` ALSA card is excluded from the "first non-HDMI card" fallback for
  `manual` audio cards (ADR-0017).
- The sendspin pin must be moved to a PyPI release once one ships `source` mode
  (`ms_sendspin_spec: "sendspin==X.Y.Z"`). MA accepts Sendspin pairing only during the
  first 5 minutes after the source starts (documented: restart the service first).
- Disabling the flag stops managing the bridge but does not uninstall it (documented
  manual `systemctl disable --now …`), consistent with the other roles.
- Untested on real Bluetooth hardware at the time of writing; validated in a Bookworm
  container (packages, units, uv/sendspin install, capture from `ms_bt_capture`,
  re-run idempotency) and against a mocked BlueZ D-Bus API (pairing agent logic).
