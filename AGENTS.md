# AGENTS.md

Orientation for developers and AI agents working on **multiroom-speaker**. Read this
first, then [docs/DECISIONS.md](docs/DECISIONS.md) for the *why* behind every choice.

## What this project is

A **provisioning tool** that turns a Raspberry Pi into a synchronized multi-room audio
**client**. It is run *on each Pi*. The music source and Snapcast **server** live in
**Music Assistant** (a Home Assistant OS add-on) elsewhere — this repo does **not**
manage that. See ADR-0001 and ADR-0002.

## Mental model

```
bootstrap.sh  ->  installs ansible + git, pulls repo, runs ansible locally
      |
      v
ansible/site.yml (connection: local, become: true)
      |
      +-- role: common          # base packages, enable I2C
      +-- role: audio_hardware  # detect card -> device-tree overlay in /boot/firmware/config.txt + ALSA default (/etc/asound.conf)
      +-- role: snapclient      # install + configure snapclient, point at Music Assistant host
      +-- role: identity        # optional hostname / room name
      +-- role: bluetooth       # optional (ms_enable_bluetooth): Bluetooth -> MA bridge (ADR-0018)
```

User answers are persisted to `/etc/multiroom-speaker/config.yml` and re-loaded on
every run, so re-runs are non-interactive and idempotent (ADR-0007).

## Hard rules / invariants

- **Idempotency is non-negotiable.** Every change must be a no-op on re-run. A clean
  re-run must report `changed=0`. Never use shell commands that mutate state without a
  `creates:`/`changed_when:`/`when:` guard, and prefer native Ansible modules.
- **Bookworm paths.** The boot config is `/boot/firmware/config.txt`, *not* the legacy
  `/boot/config.txt`. Check for the firmware path and fall back only if needed.
- **Do not manage WiFi or flash the OS** (ADR-0004). The Pi is assumed online.
- **Do not install Music Assistant** here. It is a documented manual prerequisite.
- **Reboots** are only requested when `/boot/firmware/config.txt` actually changed
  (overlay add/remove). Use a handler + a clear message; do not reboot silently.
- **Secrets:** none should be needed on the Pi. If future roles need credentials, never
  hardcode them and never commit them; read from `/etc/multiroom-speaker/config.yml`
  with restrictive permissions.

## Conventions

- Ansible roles use standard layout (`tasks/`, `defaults/`, `templates/`, `handlers/`).
- Variables that a user may set live in `ansible/group_vars/all.yml` (defaults) and are
  overridden by the persisted `/etc/multiroom-speaker/config.yml`.
- Interactive prompts happen only on first run (when a value is missing from the saved
  config). Everything promptable must have a saved counterpart.
- Keep `bootstrap.sh` POSIX-ish bash, dependency-light, and safe to pipe from `curl`.

## How to extend

- **New DAC/AMP board:** add its detection signature in
  `ansible/roles/audio_hardware/tasks/detect.yml`, an `ms_supported_cards` entry
  (overlay + `alsa_card_id` as shown by `aplay -l`) in `group_vars/all.yml`, and the
  table in README + ADR-0005.
- **AirPlay per-Pi receiver (deferred, ADR-0006):** add a new role gated by a
  variable, and document it. Keep it optional. Prefer MA's receiver plugins (e.g. the
  AirPlay Receiver) when they cover the need, since they keep rooms in sync.
- **Bluetooth bridge (ADR-0018):** `roles/bluetooth` feeds Bluetooth audio into MA as a
  Sendspin source. When a PyPI release of `sendspin` includes `source` mode, switch
  `ms_sendspin_spec` to it; when bumping uv, update `ms_uv_sha256` too.
  The virtual `Loopback` ALSA card must never be chosen as an output device.
- **Central multi-Pi provisioning:** add an alternate inventory + SSH-based play; do not
  change the local-run roles.

## Verifying changes

There is no Pi in CI. At minimum run static checks on a dev machine:

```bash
ansible-playbook --syntax-check -i ansible/inventory.ini ansible/site.yml
ansible-lint            # if available
shellcheck bootstrap.sh # if available
```

Real validation happens on a Pi (see README "Verifying a Pi after setup"): `aplay -l`,
`speaker-test`, `systemctl is-active snapclient`, and the client appearing in Music
Assistant / Snapweb / Snapdroid and playing in sync.

## Pointers

- Decisions & rationale: [docs/DECISIONS.md](docs/DECISIONS.md)
- User-facing setup: [README.md](README.md)
- Music Assistant Snapcast provider docs:
  <https://www.music-assistant.io/player-support/snapcast/>
- Snapcast: <https://github.com/snapcast/snapcast> (formerly badaix/snapcast)
- HiFiBerry overlays: <https://www.hifiberry.com/docs/software/configuring-linux-3-18-x/>
