# Hyper-V Director Travel Fix

This package fixes repeated password prompts during travel between Overmap and
Hagga Basin in Funcom's official Dune: Awakening Hyper-V self-hosting server.

This is an unofficial, temporary community compatibility fix for the affected
Funcom Director image `2048594-0-shipping`. It is not affiliated with or
endorsed by Funcom.

This fix was developed and tested by
[RedBlink](https://github.com/Red-Blink), creator and maintainer of the
[Dune: Awakening Docker self-hosting project](https://github.com/Red-Blink/dune-awakening-selfhost-docker).

> **Important:** Run the Linux commands below inside the Hyper-V game-server
> VM. Do not run them in Windows Command Prompt or PowerShell.

## Before You Start

- The installer will safely stop and restart a running battlegroup.
- Connected players will be disconnected during that restart.
- Player data, world data, saves, and server settings are not changed.
- The first installation can take several minutes while the patch is built.

## Step 1: Open the Game-Server VM Shell

Use either method below. Option A is usually easiest.

### Option A: Use `battlegroup.bat`

1. Sign in to the Windows computer running Funcom's official Hyper-V server.
2. Open the folder containing `battlegroup.bat`.
3. Run `battlegroup.bat`.
4. Select option **15 - shell-vm**.
5. Wait until a Linux prompt appears, similar to:

```text
duneawakening:~$
```

You are now inside the Alpine Linux game-server VM. Continue with Step 2.

### Option B: Connect with SSH

If SSH access is enabled, open a terminal on another computer and run:

```bash
ssh <vm-username>@<vm-ip-address>
```

For example:

```bash
ssh dune@192.168.1.100
```

Replace the example username and IP address with the details for your VM. Enter
the VM password when asked. The password will not appear while you type it.

## Step 2: Download the Patch

Copy and run these commands inside the Alpine Linux VM:

```bash
cd ~
wget -O hyperv-director-travel-fix.tar.gz https://github.com/Red-Blink/dune-awakening-hyperv-director-travel-fix/archive/refs/heads/main.tar.gz
tar -xzf hyperv-director-travel-fix.tar.gz
cd dune-awakening-hyperv-director-travel-fix-main
chmod +x install.sh
```

This downloads only the patch source and installer from GitHub. It does not
download or redistribute Funcom game files.

If Alpine reports that `wget` is not installed, run this once and then repeat
the download command:

```bash
sudo apk add wget
```

## Step 3: Install the Patch

Run:

```bash
./install.sh install
```

Enter the VM password if `sudo` asks for it. Nothing will appear while the
password is being typed; this is normal.

The installer will:

1. Confirm that the server uses the affected Funcom Director version.
2. Stop the battlegroup if it is running.
3. Build a separate compatibility image locally on the VM.
4. Apply the compatibility image.
5. Restart the battlegroup if it was running before installation.

Do not close the shell while this is running. A successful installation ends
with messages similar to:

```text
Director travel fix installed successfully.
Starting the battlegroup with the patched Director...
Battlegroup restart requested successfully.
```

The game maps can take several additional minutes to become ready after the
battlegroup restart.

## Step 4: Check the Installation

From the patch directory, run:

```bash
./install.sh status
```

Look for:

```text
Travel fix: Installed
Shared travel authentication: Configured
```

If you entered through option **15 - shell-vm**, run `exit` when finished to
leave the VM shell and return to Windows:

```bash
exit
```

## Prefer a Docker Server with Admin Tools?

You can continue using Funcom's official Hyper-V server with this patch. There
is no requirement to switch.

For server owners who want a Docker-based setup with a full browser management
console, RedBlink also develops **Dune: Awakening Docker**. It includes:

- A browser-based setup wizard and administration console
- Live server status, readiness, logs, service controls, and game updates
- Player lookup, inventory, progression, journey, skill, and activity views
- Admin actions for items, XP, skill points, water, teleporting, vehicles,
  broadcasts, and player management
- Map, Sietch, Deep Desert, autoscaling, and memory-management tools
- Backups, restores, database tools, building blueprints, and care packages
- Interactive game settings without manually editing configuration files
- Community addons and additional server-owner workflows
- A public server directory with live status and optional managed listings

Learn more:

- [Dune: Awakening Docker on GitHub](https://github.com/Red-Blink/dune-awakening-selfhost-docker)
- [DuneDocker.app](https://dunedocker.app/)
- [Screenshots](https://github.com/Red-Blink/dune-awakening-selfhost-docker/blob/main/docs/screenshots.md)
- [Discord Community](https://discord.gg/duneawakeningdocker)

The Docker project is free, open source, community supported, and maintained
separately from this Hyper-V compatibility fix.

## Remove the Patch

Open the VM shell again using Step 1, then run:

```bash
battlegroup stop
cd ~/dune-awakening-hyperv-director-travel-fix-main
./install.sh remove
battlegroup start
```

Wait for `battlegroup stop` to finish before running the removal command.
Removal restores Funcom's original Director image and deletes the locally
generated compatibility image and patch authentication secret. Player and
world data are not changed.

## Common Problems

### `Permission denied` when running the installer

Run:

```bash
chmod +x install.sh
./install.sh install
```

### The installer says the Director version is unsupported

Do not force the installation. This patch supports only
`2048594-0-shipping`. A different version may already contain Funcom's fix or
may require a separately reviewed patch.

### The battlegroup is taking time to start

Hagga Basin can take several minutes to load, especially on a VM with limited
memory or CPU resources. The patch is installed once the installer reports
success, even while the maps are still initializing.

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
- It preserves the original Director image for restoration with
  `./install.sh remove`.
- A newer official Funcom Director image is not patched automatically.

The complete patch logic is included as readable source in this repository so
server owners can review exactly what changes before installation. This is an
optional community workaround for a specific affected version, not a modified
Funcom image distribution or a replacement for an official Funcom update.

## How It Works

The installer:

- Builds the corrected Director image locally from Funcom's image already on
  the VM. Funcom binaries are not downloaded from or distributed by this
  project.
- Changes only trusted travel authentication and redirected travel-completion
  behavior.
- Preserves the official Director's existing authentication configuration and
  shares it with the game maps. This keeps existing 90-day login tokens valid
  while fixing password-protected map travel.
- Supplies the legacy authentication variable names expected by the affected
  Funcom Director build.
- Preserves valid completion handling when the game routes a player through
  Overmap before sending them to the requested map.
- Refuses to patch another Director version.
- Uses a compatible image name that Funcom's normal update process replaces
  when a newer official release is installed.

## Distribution

This repository contains only the compatibility patch source and installer.
It does not contain or redistribute Funcom binaries, container images, game
files, credentials, or authentication secrets. The corrected Director image
is built locally on the user's VM from their authorized official image.

## License

The original compatibility tooling in this repository is available under the
MIT License. Funcom and Dune: Awakening materials remain the property of their
respective owners and are not covered by this license.
