# App and System Manager — macOS and Linux

The same tool as the Windows version, in a terminal so it runs on **any** macOS
(10.x through the current release) and **any** Linux distribution.

It is one file. Nothing to install — macOS ships no Python or GUI toolkit by default,
so a shell script is the only thing that genuinely works everywhere.

## Run it

```
bash appmanager.sh
```

Options:

```
bash appmanager.sh --dry-run     # shows every command it would run, changes nothing
bash appmanager.sh --advanced    # start with the risky options visible
bash appmanager.sh --help
```

Some actions need administrator rights. It uses `sudo` only where it must, and always
shows you the exact command first.

## The same three ratings as the Windows version

| | |
|---|---|
| **Safe** (green) | Go ahead. Either nothing important is lost, or it can be undone. |
| **Careful** (amber) | Read the explanation first. Usually permanent, but nothing breaks. |
| **Risky** (red) | Can break your system or another program. You get asked twice. |

**Beginner mode is on by default** and hides everything rated Risky. Press `b` to switch.
Press `d` for dry run — every action prints what it *would* do and changes nothing.

## What it covers

**1 — Show me what is installed**

| macOS | Linux |
|---|---|
| `/Applications` and `~/Applications` bundles | apt / dpkg |
| Homebrew casks | rpm / dnf / yum |
| Mac App Store (via `mas`) | pacman |
| MacPorts | Flatpak, Snap, AppImage |

On Debian and Ubuntu it separates what **you** chose to install from the dependencies
dragged in behind it — so the list you see is the software you actually picked, not
two thousand libraries. Essential and priority-required packages are marked Risky.

**2 — Tools I installed by typing** — its own section, because no app list ever shows
these: Homebrew formulae, npm globals, pip, pipx, gem, cargo, `go install` binaries,
.NET global tools and Composer. Each shows the exact removal command before you press
anything.

**Removing something clears its files too.** After the uninstall it looks for what the
program left behind — on macOS in `~/Library/Application Support`, `Caches`,
`Preferences`, `Containers`, `Saved Application State` and `LaunchAgents`; on Linux in
`~/.config`, `~/.local/share`, `~/.cache` and `~/.local/state` — and **moves** it to the
quarantine folder rather than deleting it. Names under four characters match nothing, and
system and personal folders (`/`, `/usr`, `/etc`, `/boot`, `~/Documents`, `~/Downloads`,
`~/Library`, `/Applications`) are refused outright.

**3 — Updates** — `softwareupdate`, Homebrew, `mas` on macOS; apt / dnf / pacman,
Flatpak and Snap on Linux; plus npm and pip everywhere.

**4 — Free up disk space** — caches, logs, saved window state, Xcode derived data and
iOS device support on macOS; `~/.cache`, package download caches, thumbnails and the
systemd journal on Linux. Everything is moved to quarantine, never deleted outright.

**5 — Speed up** — flushes the DNS cache, drops cached file data (`purge` on macOS,
`drop_caches` on Linux) and rebuilds the font cache. It also tells you plainly that this
does **not** make a healthy machine faster — that memory was already available to your
programs. It helps when something is misbehaving, not as routine maintenance.

**6 — What starts with my system** — LaunchAgents, LaunchDaemons and login items on
macOS; enabled systemd units, desktop autostart entries and your crontab on Linux, with
the command to stop each one.

**7 — Improve my privacy** — each entry says what stops working before you apply it:

- *macOS* — personalised Apple ads, Siri audio review, Siri Suggestions in Spotlight,
  the crash-reporter pop-up, location-service visibility, Handoff.
- *Linux* — GNOME usage statistics, recent-files history, desktop location services,
  Ubuntu's `whoopsie` crash reporting, the popularity-contest survey, Apport.

Every one has an undo: type `r` before the number.

**8 — Health check** — OS, kernel, uptime, disks (flags anything 90% full), memory,
processor, battery health against its design capacity, failed services, and SMART status
where `smartctl` is present. Reads only; changes nothing.

**9 — What this machine is made of** — `system_profiler` and `diskutil` on macOS;
`lscpu`, `dmidecode`, `lsblk`, `lspci` and `sensors` on Linux.

## Where things go

Next to the script, in `AppManager-Data/`:

- `Logs/` — every action, dated
- `Quarantine/` — everything moved rather than deleted; delete this folder yourself once
  you are happy nothing broke
- `Backups/` — kept for future use

## Compatibility notes

Written for **bash 3.2**, the version macOS still ships — no associative arrays, no
`mapfile`, nothing that needs bash 4. It degrades gracefully: any package manager that is
not installed is simply skipped, and the colour output turns itself off when the output is
not a terminal.
