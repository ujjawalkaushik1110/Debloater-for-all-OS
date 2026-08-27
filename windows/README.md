# Windows 11 App and System Manager

One PowerShell + WPF window that shows **everything** installed on the PC, updates it,
and removes anything you point at — including Windows system apps.

## If you have never used a tool like this

Open it and stay on the **Start here** tab. There are six big buttons, each doing the safe
version of one job. Nothing is ever deleted or removed without showing you the list first
and asking — twice, if it could break something.

**Beginner mode is on by default.** The switch is top-right ("Show advanced options"). While
it is off, every option rated Risky is hidden from every list. Turn it on when you want the
full set.

**The colour code, used on every screen:**

| | |
|---|---|
| **Safe** (green) | Go ahead. Either nothing important is lost, or it can be undone. |
| **Careful** (amber) | Read the explanation first. Usually permanent, but nothing breaks. |
| **Risky** (red) | Can break Windows or an app you use. You get asked twice. |

**Click any row in any list** and a plain-English explanation of it appears in the bar along
the bottom — what the thing actually is, and what happens if you act on it.

Every change is backed up before it is made, into `AppManager-Data\Backups` next to the
program. Leftover folders are *moved* to `AppManager-Data\Quarantine`, not deleted, so you
can move them straight back if something stops working.

## Run it

Double-click **`Run-AppManager.bat`**. It asks for administrator rights (say yes — without
them you cannot see machine-wide apps, remove Store apps for all users, or change services).

If Windows blocks the .bat, right-click `WinAppManager.ps1` → Run with PowerShell, or run:

```
powershell -NoProfile -ExecutionPolicy Bypass -STA -File .\WinAppManager.ps1
```

## What each tab does

**My apps** — the real, complete inventory, not the short list Settings shows:

| Source | Where it comes from |
|---|---|
| Desktop | `HKLM` 64-bit + 32-bit uninstall keys, `HKCU` per-user keys, MSI products |
| Store | every MSIX/Appx package installed for all users |
| Store (provisioned) | Store apps that also re-install themselves for every new user |
| Store (staged only) | apps staged for future user profiles but not installed yet |
| Windows feature | optional features (`Get-WindowsOptionalFeature`) — tick **Include Windows features** |
| Windows capability | on-demand components (`Get-WindowsCapability`) — same checkbox |
| winget | anything winget tracks that the registry does not list |
| Chocolatey | `choco list` |
| Scoop | `~\scoop\apps` |
| npm global | `npm ls -g` |
| Python (pip) | `pip list` |
| .NET tool | `dotnet tool list --global` |
| PowerShell module | user and machine module folders |
| Cargo (Rust) | `~\.cargo\bin` |
| Go binary | `~\go\bin` |
| WSL distribution | `wsl --list` — removable, and treated as destructive |
| PATH executable | loose tools sitting in non-Windows folders on your PATH |

Search, filter by source (desktop / Store / Windows system / user-installed / risky /
Windows features), calculate real on-disk sizes, export the lot to CSV, tick what you want
gone, hit **Remove ticked apps**.

**Removing an app clears its files too.** After the uninstaller finishes, the tool finds the
folders that program left behind in Program Files, ProgramData and both AppData folders,
plus its Start Menu and Desktop shortcuts and any orphaned Apps & features entry, and clears
them out. By default they are **moved to quarantine**, so you can put them back; tick
**Delete for good** (advanced mode only) to delete them outright, behind a second confirmation.

The matcher refuses to touch anything a still-installed app claims, anything outside Program
Files / ProgramData / AppData, anything inside Windows, and your Documents, Desktop,
Downloads, Pictures and OneDrive folders. An app whose name is under four characters targets
nothing at all rather than guessing.

**Right-click any row** for Details (every field including the raw uninstall command),
Open install folder, Copy uninstall command, and Show registry entry in Regedit.

**Terminal tools** is on by default — every command-line package manager on the box is
swept and each tool is removable with the right command (`npm uninstall -g`,
`pip uninstall`, `choco uninstall`, `scoop uninstall`, `dotnet tool uninstall`,
`cargo uninstall`, `wsl --unregister`, `Uninstall-Module`, or deleting the binary).
Every one of these checks the tool's exit code, so a failure is reported as a failure
rather than a cheerful "Removed". Untick it for a faster refresh.

**Windows features** is off by default because it calls DISM, which takes 30–60 seconds.

## Progress

Every operation reports live: a determinate bar, the exact percentage, the item count
(`147 / 903`), elapsed time, and an estimate of the time remaining once there is enough
data to estimate from. The status line names the item being worked on right now, so a long
uninstall batch or a deep scan is never a blank spinner.

**Command-line tools** — its own tab, because Windows' own "Apps & features" list never
shows these. Anything installed by typing a command rather than running an installer:

| | |
|---|---|
| winget | `winget uninstall --id …` |
| Chocolatey | `choco uninstall … -y` |
| Scoop | `scoop uninstall …` |
| npm global | `npm uninstall -g …` |
| Python (pip) | `pip uninstall -y …` |
| pipx | `pipx uninstall …` |
| .NET tool | `dotnet tool uninstall --global …` |
| PowerShell module | `Uninstall-Module …` |
| Cargo (Rust) | `cargo uninstall …` |
| Go binary | deletes the built binary |
| WSL distribution | `wsl --unregister …` — destroys the whole Linux filesystem |
| PATH executable | deletes the loose file |

Filter by which manager installed it, search, and see **the exact command that will run** in
the last column before you press anything — plus a Copy button for it. Every one checks the
tool's exit code, so a failure is reported as a failure.

**Updates** — `winget upgrade` in a grid. Update selected, update everything, or trigger a
Microsoft Store update scan. Raw output shows in the black log pane so you can see what
actually happened. Update first, then delete — that was the order you asked for.

**Starts with Windows** — every Run/RunOnce registry entry, both Startup folders, all
Windows services, and every scheduled task that fires at logon or boot. Each row gets an
advice column. Disabling a registry startup entry writes a `.reg` backup first; disabling a
startup shortcut moves it to the backup folder instead of deleting it.

**My PC** — the deep hardware pass: manufacturer/model/form factor, motherboard, BIOS and
firmware mode, Secure Boot, TPM, CPU (cores, threads, clocks, cache, virtualisation, live
load), every memory module by slot with size/speed/type/manufacturer/part number and how
many slots are free, GPUs with VRAM and driver dates, monitors by name and year, physical
disks with bus type, health and **SMART counters** (temperature, power-on hours, wear,
read/write errors), volumes, network adapters with MAC/IP/DNS, **battery health** as a
percentage of design capacity, power plan, thermal sensors, audio and peripherals, any
device reporting an error code, and Windows licensing status.

Tick **Live monitor** for CPU, memory and disk-activity meters plus the five heaviest
processes, refreshed every 2 seconds.

**Privacy** — 25 tweaks, each with its real cost spelled out.

Telemetry level and the DiagTrack / dmwappushservice / CEIP-task machinery; advertising ID,
tailored experiences, suggested apps and Spotlight; web results in Start search; activity
history and Timeline; clipboard history and cross-device clipboard; inking and typing
personalisation; online speech; location; Windows Copilot and Recall; Delivery Optimization,
Wi-Fi Sense, LLMNR, Remote Assistance and Remote Registry; background apps and account-info
access; Edge telemetry; settings sync.

Every row shows **what it changes** and **what you lose** — not "improves privacy" but
"Maps cannot find you, Find My Device stops working, and the clock can no longer set your
time zone automatically." The tab reads the current state of each setting first, so you can
see what is already applied. Every affected key is exported to a `.reg` file before it is
touched, and **Revert** puts the Windows default back.

**Amber rows write a Group Policy key.** That is the *only* reason Windows starts saying
your PC is managed. 14 of the 25 tweaks avoid policy keys entirely — **Select non-policy
only** picks exactly those. Applying an amber row triggers a second confirmation that says
so plainly.

**"Managed by your organisation"** — "Some settings are managed by your organisation", diagnosed properly.

That message has three completely different causes and only one is fixable locally.
**Diagnose** checks all of them: domain join, Entra ID (Azure AD) join, work-or-school
account, MDM enrolment (by provider and UPN), every policy registry key that carries values,
the local `Registry.pol` files, and browser policies specifically. It then tells you which of
the three you have.

- **Genuinely managed** — domain, Entra ID or MDM. Clearing keys will not work; the
  management channel writes them straight back. The tool refuses, changes nothing, and points
  you at Settings › Accounts › Access work or school, or your administrator.
- **Leftover policies only** — what a debloat script, an old antivirus or a removed browser
  extension leaves behind. This is the fixable case: every policy root is exported to `.reg`,
  the keys are removed, `gpupdate /force` runs, and a **RESTORE-EVERYTHING.bat** is written
  next to the backups. Sign out and back in — the banner is cached until the next logon.
- **Nothing found** — no cause at all; sign out and back in.

Browser policies are cleared too, optionally: any Edge or Chrome policy is what makes
`edge://settings` show its own managed banner.

**Speed up** — the one-click cleaner, plus honest limits.

*About CPU cache:* L1/L2/L3 sit on the processor die and the hardware flushes them
thousands of times a second. There is no software switch for them and nothing to gain —
any tool that claims to "clean CPU cache" is clearing something else. What actually exists
on Windows, and what this tab clears:

| Target | What it really is |
|---|---|
| Standby list | the "Cached" number in Task Manager — file data RAM is holding *just in case* |
| Working sets | pages each process is holding but not actively touching |
| Modified page list | dirty pages that must be written to disk before they can be freed |
| File system cache | what the kernel keeps for file data |

These use the same native calls RAMMap uses (`NtSetSystemInformation` with
`SystemMemoryListInformation`, `EmptyWorkingSet`, `SetSystemFileCacheSize`) after taking
`SeProfileSingleProcessPrivilege` and `SeIncreaseQuotaPrivilege`. **FREE RAM NOW** runs all
four and shows you a before/after with the exact MB reclaimed.

*GPU caches* — 17 locations: DirectX shader cache (both), NVIDIA DXCache / GLCache /
ComputeCache / NV_Cache / NGX-DLSS, AMD DxCache / DxcCache / GLCache / VkCache, Intel
shader and GL caches, Steam shader pre-cache, Unreal derived data cache, Unity cache.
Plus **restart the display driver** — the Win+Ctrl+Shift+B reset, done properly by cycling
every display adapter. That one blanks the screen, so it is never pre-ticked.

*System caches* — DNS resolver, ARP table, NetBIOS names, icon and thumbnail cache (with
an Explorer restart), font cache (service stopped, cleared, restarted), prefetch, Microsoft
Store, Windows Update download cache (services stopped first), Delivery Optimization,
clipboard, every event log, and a full WinSxS component-store compaction.

Each row shows its measured size, exactly what will happen, and its result after running.
Anything disruptive or irreversible — driver restart, event logs, component store — is left
unticked and triggers a second confirmation.

**Health check** — OS edition, feature update, exact build, uptime, machine + BIOS, CPU,
RAM, every GPU, disk usage bars, physical-disk health, Defender/firewall/BitLocker state,
pending-reboot detection, last 5 hotfixes, and the last 24 hours of critical system events.
Buttons for `sfc /scannow`, `DISM /RestoreHealth` and `chkdsk`. Save the report to a text file.

**Free up space** — temp folders, Windows Update cache, prefetch, thumbnail cache, crash dumps,
error-reporting queue, Recycle Bin, Delivery Optimization, font and shader caches, the
Windows installer patch cache, `$WINDOWS.~BT`/`~WS` upgrade staging, `Windows.old`, memory
dumps and minidumps, servicing/DISM/upgrade logs, browser caches (Edge, Chrome, Brave,
Opera, Vivaldi, Firefox), app caches (Teams, Discord, Spotify, Steam shaders, npm, pip,
NuGet, Yarn, Gradle, Adobe), the temp folder of *every* user profile, and installers over
20 MB sitting unopened in Downloads for 90+ days — plus **leftovers**: folders in Program Files,
ProgramData and AppData that no installed app claims any more, and uninstall entries whose
program folder is gone. Leftover folders are **moved to quarantine**, not deleted, so you can
put them back. Also finds files over 100 MB anywhere on C: (those delete permanently, and
they are never pre-ticked).

It also finds everything that points at software that no longer exists: **dead shortcuts**
in the Start Menu and on the Desktop whose target file is gone, **services** registered
with a missing binary, **scheduled tasks** that run a program that no longer exists,
**empty folders** left in AppData, and orphaned uninstall entries.

A folder counts as "claimed" if any word in its name matches an installed app or publisher,
or if its squashed name appears inside one — so `7-Zip`, `VideoLAN`, `Notepad++` and the like
are left alone even though their folder names do not match their entry in Apps & Features.

**Select everything** ticks the lot. **Select safe only** ticks just the reversible and
cache-type rows and leaves every permanent deletion unticked. Every tab has select-all and
clear buttons.

## Safety model

Nothing is blocked. Anything on the machine can be removed or disabled.

Rows highlighted **yellow** are ones that can break Windows — shared runtimes (VC++, .NET),
drivers, servicing packages, core shell components, critical services. Selecting any of them
triggers a **second "ARE YOU SURE?" confirmation** that names them and says what they do, and
offers to create a system restore point first. Say yes and it proceeds.

## Undo

Everything reversible lives next to the script in `AppManager-Data\`:

- `Logs\` — dated log of every action taken
- `Backups\` — `.reg` exports of removed startup entries, moved startup shortcuts
- `Quarantine\` — leftover folders and exported registry keys, kept until you delete them

Uninstalling an app itself is not reversible — that is what the restore point prompt is for.

## Notes

- Store apps that Windows marks as inbox components can reappear after a big feature update.
  Removing them de-provisions as well, which stops them coming back for new user profiles.
- Apps whose uninstaller does not support a silent switch will show their own uninstall
  window. Click through it; the tool waits.
- The Updates tab needs winget (App Installer from the Store). If it is missing the tab says so.
