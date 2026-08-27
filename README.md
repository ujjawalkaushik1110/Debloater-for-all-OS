# Debloater for all OS

One tool, three platforms. See **everything** installed on your machine, update it, remove
what you do not want — and clear out the files it leaves behind.

Every action tells you in plain English what it does and **what stops working if you do it**.
Nothing is deleted without showing you the list first and asking.

| | Windows | macOS | Linux |
|---|:---:|:---:|:---:|
| Supported | 10 / 11 | any version, 10.x → current | any distribution |
| Interface | window (WPF) | terminal | terminal |
| Needs installing | nothing | nothing | nothing |
| File | `windows/WinAppManager.ps1` | `macos-linux/appmanager.sh` | `macos-linux/appmanager.sh` |

---

## Install

### Windows

1. Download or clone this repository.
2. Open the `windows` folder.
3. Double-click **`Run-AppManager.bat`**.
4. Say **Yes** to the administrator prompt.

That is the whole install. There is nothing to set up.

If Windows blocks it, right-click `Run-AppManager.bat` → **Properties** → tick **Unblock** →
OK. Or run this in PowerShell instead:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -STA -File .\WinAppManager.ps1
```

> **Why administrator?** Without it you cannot see machine-wide programs, remove Store apps
> for all users, or change services. The tool still runs without it, just with less visible.

### macOS

Open **Terminal** (press `Cmd + Space`, type `Terminal`) and paste:

```bash
cd ~/Downloads
git clone https://github.com/ujjawalkaushik1110/Debloater-for-all-OS.git
cd Debloater-for-all-OS/macos-linux
bash appmanager.sh
```

No Homebrew, no Python, nothing to install — macOS ships everything it needs.

If you do not have `git`, download the ZIP from the green **Code** button, unzip it, then:

```bash
cd ~/Downloads/Debloater-for-all-OS-main/macos-linux
bash appmanager.sh
```

### Linux

Open a terminal and paste:

```bash
git clone https://github.com/ujjawalkaushik1110/Debloater-for-all-OS.git
cd Debloater-for-all-OS/macos-linux
bash appmanager.sh
```

Works on Debian, Ubuntu, Mint, Fedora, RHEL, CentOS, Rocky, Alma, Arch, Manjaro, openSUSE,
Alpine and anything else with a shell. Whichever package managers you have are used
automatically; the ones you do not have are skipped.

---

## First run

Start on **Start here** (Windows) or the **main menu** (macOS/Linux) and pick one thing.

**Beginner mode is on by default.** It hides every option rated Risky. Turn it off with the
switch at the top right on Windows, or by pressing `b` in the terminal version.

**The colour code, used everywhere:**

| | |
|---|---|
| 🟢 **Safe** | Go ahead. Either nothing important is lost, or it can be undone. |
| 🟡 **Careful** | Read the explanation first. Usually permanent, but nothing breaks. |
| 🔴 **Risky** | Can break your system or another program. You get asked twice. |

**Try it safely first.** The macOS/Linux version has a dry run — press `d`, or start it with
`bash appmanager.sh --dry-run`. Every action prints the command it *would* run and changes
nothing.

---

## What it does

**Sees everything.** Not just the short list your system settings shows:

- **Windows** — 64-bit and 32-bit registry entries, per-user installs, MSI products, every
  Microsoft Store / MSIX package, provisioned system apps, and optional Windows features.
- **macOS** — `/Applications` and `~/Applications` bundles, Homebrew casks, Mac App Store
  purchases, MacPorts.
- **Linux** — apt/dpkg, rpm/dnf/yum, pacman, Flatpak, Snap and AppImages. On Debian and
  Ubuntu it separates what **you** chose to install from the dependencies dragged in behind
  it, so you see your software rather than two thousand libraries.

**Command-line tools get their own section**, because no app list ever shows them: winget,
Chocolatey, Scoop, Homebrew formulae, npm globals, pip, pipx, gem, cargo, `go install`
binaries, .NET global tools, PowerShell modules, Composer and WSL distributions. The exact
removal command is shown before you press anything.

**Removing an app clears its files too.** After the uninstaller runs, the tool finds the
folders, shortcuts and settings that program left behind and clears them out — **moved to a
quarantine folder**, not deleted, so you can put them back. It refuses to touch anything
another installed app claims, anything in system folders, or your documents.

**Also included:** updates for every package manager · what starts with your system ·
junk and leftover cleanup · cache and memory clearing · a health check · a full hardware
report · privacy settings, each with its real cost spelled out · and on Windows, a proper
diagnosis of the *"Some settings are managed by your organisation"* message.

---

## Safety

- Everything the tool changes is **backed up first**, into `AppManager-Data/` next to the program.
- Leftover folders are **moved to quarantine**, never deleted outright, unless you explicitly
  ask for a permanent delete.
- Anything that can break something asks you **twice**, and names exactly what it will affect.
- Every action is written to a dated log in `AppManager-Data/Logs/`.
- Windows offers to create a **System Restore point** before removing system components.

If something goes wrong, open `AppManager-Data/Quarantine/` and move the folder back where it
came from. On Windows, policy changes come with a `RESTORE-EVERYTHING.bat` that undoes them
in one click.

---

## Uninstalling the tool itself

Delete the folder. It installs nothing, writes nothing to your registry, and adds no services
or startup entries. The only thing it creates is the `AppManager-Data` folder beside itself.

---

## Documentation

- [Full install guide, every OS and edge case](docs/INSTALL.md)
- [Windows version — what each tab does](windows/README.md)
- [macOS and Linux version — what each menu does](macos-linux/README.md)

## License

MIT — see [LICENSE](LICENSE).
