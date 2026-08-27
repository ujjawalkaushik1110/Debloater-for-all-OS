# Install guide — every operating system

There is no installer. The tool is a single file per platform; you download it and run it.
It writes nothing outside its own folder.

---

## Get the files

**With git** (any OS):

```bash
git clone https://github.com/ujjawalkaushik1110/Debloater-for-all-OS.git
```

**Without git:** click the green **Code** button on GitHub → **Download ZIP** → unzip it.

---

## Windows 10 and 11

**Requirements:** Windows PowerShell 5.1, which is built into every Windows 10 and 11.
Nothing to install.

**Run it:** open the `windows` folder and double-click `Run-AppManager.bat`. Approve the
administrator prompt.

### If Windows blocks it

Files downloaded from the internet are marked as untrusted. Fix it one of these ways:

**Right-click method** — right-click `WinAppManager.ps1` → **Properties** → tick **Unblock**
at the bottom → **OK**. Do the same for `Run-AppManager.bat`.

**PowerShell method** — open PowerShell in that folder and run:

```powershell
Get-ChildItem -Recurse | Unblock-File
```

**Or bypass for this run only** (does not change any system setting):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -STA -File .\WinAppManager.ps1
```

### "Running scripts is disabled on this system"

That is the execution policy. The `-ExecutionPolicy Bypass` above avoids it for one run
without changing anything permanently. If you would rather allow scripts generally, run
PowerShell as administrator once:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

### Running without administrator

It still works, but you will not see machine-wide programs, cannot remove Store apps for
other users, cannot change services, and cannot clear system caches. The title bar says
**[LIMITED]** so you always know which mode you are in.

### Windows Server / LTSC / N editions

Works the same. On editions without the Microsoft Store, the Store tabs simply come back
empty. If `winget` is missing, the Updates tab tells you so and points you at App Installer.

---

## macOS — every version

**Requirements:** none. macOS has shipped `bash` since forever, and the script is written for
**bash 3.2** — the version macOS still includes — so it runs on Big Sur, Monterey, Ventura,
Sonoma, Sequoia and anything older too.

```bash
cd Debloater-for-all-OS/macos-linux
bash appmanager.sh
```

You can also make it directly runnable:

```bash
chmod +x appmanager.sh
./appmanager.sh
```

### "appmanager.sh cannot be opened because it is from an unidentified developer"

That only happens if you double-click it in Finder. Run it from Terminal with
`bash appmanager.sh` and Gatekeeper does not apply. If you want to clear the quarantine flag:

```bash
xattr -d com.apple.quarantine appmanager.sh
```

### Administrator rights

Some actions (flushing DNS, purging memory, MacPorts) need `sudo`. The script asks only when
it must, and always prints the exact command first. Nothing needs `sudo` just to look around.

### Optional extras

These are not required — the script skips whatever is missing:

| Tool | What it adds | Install |
|---|---|---|
| Homebrew | formulae and casks appear in the lists | [brew.sh](https://brew.sh) |
| `mas` | Mac App Store apps appear | `brew install mas` |
| `smartctl` | real disk health readings | `brew install smartmontools` |

---

## Linux — every distribution

**Requirements:** `bash`. That is it.

```bash
cd Debloater-for-all-OS/macos-linux
bash appmanager.sh
```

Package managers are detected automatically. You do not configure anything.

| Family | Detected |
|---|---|
| Debian, Ubuntu, Mint, Pop!_OS, Kali, Raspberry Pi OS | `apt` / `dpkg` |
| Fedora, RHEL, CentOS, Rocky, Alma | `dnf` / `yum` / `rpm` |
| Arch, Manjaro, EndeavourOS | `pacman` |
| openSUSE | `rpm` |
| Alpine | `apk` packages via `rpm`/generic paths |
| Any | Flatpak, Snap, AppImage |

### If your shell is not bash

Some systems default to `dash`, `zsh` or `fish`. Always start it with `bash` explicitly:

```bash
bash appmanager.sh
```

If bash is genuinely absent (very minimal containers), install it:

```bash
sudo apt install bash      # Debian/Ubuntu
sudo dnf install bash      # Fedora/RHEL
sudo pacman -S bash        # Arch
sudo apk add bash          # Alpine
```

### Administrator rights

System package removal, journal trimming and dropping caches need root. The script uses
`sudo` only where required. To do everything without repeated prompts:

```bash
sudo bash appmanager.sh
```

### Optional extras

| Tool | What it adds | Install |
|---|---|---|
| `smartmontools` | disk health (SMART) | `sudo apt install smartmontools` |
| `lm-sensors` | temperature readings | `sudo apt install lm-sensors` |
| `dmidecode` | memory module details | `sudo apt install dmidecode` |

---

## Running it safely the first time

The macOS and Linux version has a **dry run**. Every action prints the command it *would*
run and changes nothing:

```bash
bash appmanager.sh --dry-run
```

Other options:

```bash
bash appmanager.sh --advanced    # start with risky options visible
bash appmanager.sh --help
```

On Windows, everything destructive asks twice and names exactly what it will affect, and
leftover folders are moved to quarantine rather than deleted.

---

## Where it puts things

Beside the script, in `AppManager-Data/`:

| Folder | What is in it |
|---|---|
| `Logs/` | every action, with a date |
| `Quarantine/` | everything moved instead of deleted — delete this yourself once you are happy |
| `Backups/` | registry exports (Windows) taken before any change |

## Removing the tool

Delete the folder. Nothing is installed, no registry keys are added, no services or startup
entries are created.

---

## Pushing your own copy to GitHub

Run `push-to-github.bat` (Windows) or `bash push-to-github.sh` (macOS/Linux). It sets up
everything and asks only for your GitHub username.

### "Author identity unknown" / "src refspec main does not match any"

Git will not record a commit until it knows who you are, and with no commit there is nothing
to push — which is why the second error follows the first. Tell git who you are once:

```bash
git config --global user.name  "ujjawalkaushik1110"
git config --global user.email "ujjawalkaushik1110@users.noreply.github.com"
```

That `@users.noreply.github.com` address is a real one GitHub provides so your personal email
stays private while commits still link to your account. Then run the push script again.

### GitHub rejects your password

It is not your password it wants. GitHub stopped accepting account passwords over git in
2021 — you need a **Personal Access Token**:

1. Go to <https://github.com/settings/tokens>
2. **Generate new token (classic)**
3. Tick the **repo** checkbox
4. Copy the token and paste it when git asks for the *password*

### "failed to push some refs" after the repo already has commits

Someone (or GitHub's "add a README" button) committed to the repo already. Pull first:

```bash
git pull --rebase origin main
git push -u origin main
```

## Troubleshooting

| Problem | Fix |
|---|---|
| Windows: nothing happens on double-click | Right-click the `.bat` → Run as administrator |
| Windows: window opens then closes | Run it from PowerShell to see the error message |
| Windows: "not digitally signed" | Use `-ExecutionPolicy Bypass` as shown above |
| macOS: "permission denied" | Use `bash appmanager.sh`, not `./appmanager.sh` |
| Linux: "syntax error near unexpected token" | Your shell is not bash — use `bash appmanager.sh` |
| Lists are empty | You are not running as administrator/root |
| Something broke after cleanup | Open `AppManager-Data/Quarantine/` and move the folder back |
