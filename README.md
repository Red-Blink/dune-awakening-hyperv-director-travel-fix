# Hyper-V Director Travel Fix

This package fixes repeated password prompts during trusted travel between
Overmap and Hagga Basin in Funcom's official Hyper-V self-hosting VM.

This is an unofficial, temporary community compatibility fix. It is not
affiliated with or endorsed by Funcom.

It is intentionally limited to the affected Funcom Director image:
`2048594-0-shipping`.

## Requirements

- Funcom's official Dune: Awakening Hyper-V self-hosting VM
- An installed battlegroup using Director image `2048594-0-shipping`
- Authorized access to Funcom's official container registry and images
- Internet access for the temporary .NET SDK build container

## Safety and Scope

This patch does not overwrite, republish, or replace files inside Funcom's
original container image. The official image remains installed and unchanged.
The installer creates a separate, locally generated compatibility image on the
server owner's own VM, then points that battlegroup at the local image.

The patch is deliberately narrow:

- It changes only the affected Director authentication and travel-completion
  methods shown in `Program.cs`.
- It does not modify player data, world data, saves, databases, game assets,
  server settings, passwords, or Funcom account credentials.
- It refuses to run against any Director version other than
  `2048594-0-shipping`.
- It preserves the original Director image for immediate restoration with
  `./install.sh remove`.
- A newer official Funcom Director image is not patched automatically.

The complete patch logic is included as readable source in this repository so
server owners can review exactly what changes before installation. This is an
optional community workaround for a specific affected version, not a modified
Funcom image distribution or a replacement for an official Funcom update.

The installer:

- Builds the corrected Director image locally from Funcom's image already on
  the VM. Funcom binaries are not downloaded from or distributed by this
  project.
- Changes only trusted travel authentication and redirected travel-completion
  behavior.
- Preserves the official Director's existing authentication configuration and
  shares it with the game maps. This keeps existing 90-day login tokens valid
  while fixing password-protected map travel. The values are stored privately
  on the VM, reused on reinstall, and never printed.
- Supplies the exact legacy authentication variable names expected by the
  affected Funcom Director build.
- Preserves valid completion handling when the game routes a player through
  Overmap before sending them to the requested map.
- Preserves existing login tokens during first installation instead of
  rotating the authentication configuration beneath connected players.
- Refuses to patch another Director version.
- Automatically stops and restarts a running battlegroup. A battlegroup that
  was already stopped remains stopped.
- Uses a compatible image name that Funcom's normal update command replaces
  automatically when a newer official release is installed.

## Install

Copy this directory to the official VM, then run:

```bash
chmod +x install.sh
./install.sh install
```

The first installation downloads a temporary public .NET SDK container used
to build the patch. It does not install development tools on the VM itself.
Installing while the battlegroup is running causes a controlled restart.

## Check Status

```bash
./install.sh status
```

## Remove

Stop the battlegroup, then run:

```bash
./install.sh remove
```

Removal restores the original official image and deletes the locally generated
compatibility image and package-owned authentication secret. Player and world
data are not changed.

## Distribution

This repository contains only the compatibility patch source and installer.
It does not contain or redistribute Funcom binaries, container images, game
files, credentials, or authentication secrets. The corrected Director image
is built locally on the user's VM from their authorized official image.

## License

The original compatibility tooling in this repository is available under the
MIT License. Funcom and Dune: Awakening materials remain the property of their
respective owners and are not covered by this license.
