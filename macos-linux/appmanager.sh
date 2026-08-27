#!/usr/bin/env bash
# =============================================================================
#  App and System Manager  -  macOS and Linux
# -----------------------------------------------------------------------------
#  The same tool as the Windows version, in a terminal so it runs anywhere:
#  every macOS from 10.x to the current release, and any Linux distribution.
#  Written for bash 3.2 because that is what macOS still ships.
#
#  Nothing needs installing. Run it with:   bash appmanager.sh
# =============================================================================
set -u

VERSION="1.0"
APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA_DIR="$APP_DIR/AppManager-Data"
LOG_DIR="$DATA_DIR/Logs"
QUAR_DIR="$DATA_DIR/Quarantine"
BACKUP_DIR="$DATA_DIR/Backups"
mkdir -p "$LOG_DIR" "$QUAR_DIR" "$BACKUP_DIR" 2>/dev/null
LOG_FILE="$LOG_DIR/appmanager_$(date +%Y-%m-%d).log"

BEGINNER=1          # 1 = hide risky options, same default as the Windows version
DRYRUN=0            # 1 = show what would happen, change nothing

# ---------------------------------------------------------------- appearance
if [ -t 1 ] && [ "$(tput colors 2>/dev/null || echo 0)" -ge 8 ]; then
  B=$'\033[1m'; D=$'\033[2m'; R=$'\033[0m'
  RED=$'\033[38;5;203m'; GRN=$'\033[38;5;71m'; YEL=$'\033[38;5;179m'
  BLU=$'\033[38;5;75m';  CYN=$'\033[38;5;80m'; GRY=$'\033[38;5;245m'
  WHT=$'\033[38;5;255m'; MAG=$'\033[38;5;176m'
  BG=$'\033[48;5;24m'
else
  B=""; D=""; R=""; RED=""; GRN=""; YEL=""; BLU=""; CYN=""; GRY=""; WHT=""; MAG=""; BG=""
fi

COLS=$(tput cols 2>/dev/null || echo 80)
[ "$COLS" -lt 60 ] && COLS=80
[ "$COLS" -gt 120 ] && COLS=120

log() { printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "${2:-INFO}" "$1" >> "$LOG_FILE" 2>/dev/null; }

repeat_ch() { # repeat_ch <char> <count>
  local i=0 out=""
  while [ $i -lt "$2" ]; do out="$out$1"; i=$((i+1)); done
  printf '%s' "$out"
}

hr()  { printf '%s%s%s\n' "$GRY" "$(repeat_ch '─' "$COLS")" "$R"; }
pad() { printf '%-*s' "$2" "$1"; }

banner() {
  local title="$1" sub="${2:-}"
  clear 2>/dev/null
  printf '%s%s%s\n' "$BLU$B" "$(repeat_ch '━' "$COLS")" "$R"
  printf '%s  %s%s\n' "$WHT$B" "$title" "$R"
  [ -n "$sub" ] && printf '%s  %s%s\n' "$GRY" "$sub" "$R"
  printf '%s%s%s\n' "$BLU$B" "$(repeat_ch '━' "$COLS")" "$R"
}

section() { printf '\n%s%s%s\n%s\n' "$CYN$B" "$1" "$R" "$(repeat_ch '─' "$COLS")"; }

# Safe / Careful / Risky - the same three ratings as the Windows version
badge() {
  case "$1" in
    Safe)    printf '%s%-8s%s' "$GRN$B" "Safe" "$R" ;;
    Careful) printf '%s%-8s%s' "$YEL$B" "Careful" "$R" ;;
    Risky)   printf '%s%-8s%s' "$RED$B" "Risky" "$R" ;;
    *)       printf '%-8s' "$1" ;;
  esac
}

info()  { printf '%s  i %s%s\n' "$BLU" "$1" "$R"; }
good()  { printf '%s  + %s%s\n' "$GRN" "$1" "$R"; }
warn()  { printf '%s  ! %s%s\n' "$YEL" "$1" "$R"; }
oops()  { printf '%s  x %s%s\n' "$RED" "$1" "$R"; }
plain() { printf '%s    %s%s\n' "$GRY" "$1" "$R"; }

pause() { printf '\n%s  Press Enter to go back...%s' "$GRY" "$R"; read -r _ || true; }

ask() { # ask "question"  -> 0 = yes
  local a=""
  printf '\n%s  %s%s %s[y/N]%s ' "$YEL$B" "$1" "$R" "$GRY" "$R"
  read -r a || return 1
  case "$a" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

ask_twice() { # for anything that can break things
  ask "$1" || return 1
  printf '\n%s  ARE YOU SURE?%s\n' "$RED$B" "$R"
  printf '%s  %s%s\n' "$RED" "$2" "$R"
  ask "Go ahead anyway?" || return 1
  return 0
}

run() { # run a command, honouring dry-run
  if [ "$DRYRUN" -eq 1 ]; then
    printf '%s    would run: %s%s\n' "$MAG" "$*" "$R"
    return 0
  fi
  log "RUN: $*"
  "$@"
}

have() { command -v "$1" >/dev/null 2>&1; }

# ------------------------------------------------------------- what am I on?
OS="$(uname -s 2>/dev/null || echo unknown)"
case "$OS" in
  Darwin) PLATFORM="macos" ;;
  Linux)  PLATFORM="linux" ;;
  *)      PLATFORM="other" ;;
esac

OS_NAME="unknown"; OS_VER=""
if [ "$PLATFORM" = "macos" ]; then
  OS_NAME="macOS"
  OS_VER="$(sw_vers -productVersion 2>/dev/null || echo '')"
elif [ "$PLATFORM" = "linux" ]; then
  if [ -r /etc/os-release ]; then
    OS_NAME="$(. /etc/os-release 2>/dev/null; printf '%s' "${NAME:-Linux}")"
    OS_VER="$(. /etc/os-release 2>/dev/null; printf '%s' "${VERSION_ID:-}")"
  else
    OS_NAME="Linux"
  fi
fi

SUDO=""
if [ "$(id -u 2>/dev/null || echo 1000)" != "0" ] && have sudo; then SUDO="sudo"; fi

human_kb() { # kilobytes -> human
  local k="${1:-0}"
  if [ "$k" -ge 1048576 ] 2>/dev/null; then printf '%s GB' "$(echo "$k" | awk '{printf "%.1f", $1/1048576}')"
  elif [ "$k" -ge 1024 ] 2>/dev/null; then printf '%s MB' "$(echo "$k" | awk '{printf "%.0f", $1/1024}')"
  else printf '%s KB' "$k"; fi
}

dir_kb() { du -sk "$1" 2>/dev/null | awk '{print $1}' | head -1; }

# =============================================================================
#  INVENTORY
#  Every row is one line:  SAFETY|MANAGER|NAME|VERSION|SIZE_KB|LOCATION|CMD|PLAIN
# =============================================================================
TMPD="${TMPDIR:-/tmp}/appmgr.$$"
mkdir -p "$TMPD"
trap 'rm -rf "$TMPD" 2>/dev/null' EXIT INT TERM
APPS_FILE="$TMPD/apps"; CLI_FILE="$TMPD/cli"

# names that keep the machine running - never suggested for removal
CORE_RE='^(kernel|linux-image|linux-headers|glibc|libc6|libc-bin|systemd|systemd-sysv|coreutils|bash|dash|sh|dpkg|apt|apt-utils|rpm|dnf|yum|pacman|busybox|util-linux|login|passwd|sudo|openssl|libssl|ca-certificates|e2fsprogs|grub|grub2|grub-common|initramfs-tools|udev|zlib|ncurses|readline|perl-base|python3-minimal|gcc|libgcc|libstdc)'

add_row() { # add_row safety manager name version sizekb location cmd plain
  printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" "${5:-0}" "$6" "$7" "$8"
}

rate_system_pkg() {
  local n; n="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$n" in
    *-dev|*-doc) printf 'Safe' ; return ;;
  esac
  if printf '%s' "$n" | grep -Eq "$CORE_RE"; then printf 'Risky'; else printf 'Careful'; fi
}

scan_apps() {
  : > "$APPS_FILE"
  printf '%s  Reading installed applications' "$GRY"

  if [ "$PLATFORM" = "macos" ]; then
    for base in /Applications "$HOME/Applications" /Applications/Utilities; do
      [ -d "$base" ] || continue
      for app in "$base"/*.app; do
        [ -d "$app" ] || continue
        local nm ver kb
        nm="$(basename "$app" .app)"
        ver="$(defaults read "$app/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo '')"
        kb="$(dir_kb "$app")"
        add_row "Safe" "app-bundle" "$nm" "$ver" "${kb:-0}" "$app" "move-to-quarantine" \
          "A Mac application bundle. Removing it means moving the .app to quarantine - that is exactly how uninstalling works on macOS." >> "$APPS_FILE"
      done
    done
    printf '.'
    if have brew; then
      brew list --cask 2>/dev/null | while read -r c; do
        [ -n "$c" ] || continue
        add_row "Safe" "brew-cask" "$c" "" 0 "" "brew uninstall --cask $c" \
          "A graphical app installed with Homebrew. Homebrew removes it cleanly." >> "$APPS_FILE"
      done
    fi
    printf '.'
    if have mas; then
      mas list 2>/dev/null | while read -r id rest; do
        [ -n "$id" ] || continue
        add_row "Safe" "mas" "$(printf '%s' "$rest" | sed 's/ *([^)]*)$//')" \
          "$(printf '%s' "$rest" | sed -n 's/.*(\([^)]*\))$/\1/p')" 0 "" "move-to-quarantine" \
          "Installed from the Mac App Store. The App Store has no uninstall command, so its .app is moved to quarantine." >> "$APPS_FILE"
      done
    fi
    if have port; then
      port installed 2>/dev/null | sed -n 's/^  \([^ ]*\) *\(@[^ ]*\).*/\1|\2/p' | while IFS='|' read -r n v; do
        [ -n "$n" ] || continue
        add_row "Careful" "macports" "$n" "$v" 0 "" "sudo port uninstall $n" \
          "A MacPorts package. Other ports may depend on it." >> "$APPS_FILE"
      done
    fi

  elif [ "$PLATFORM" = "linux" ]; then
    if have dpkg-query; then
      # packages YOU chose to install, as opposed to dependencies dragged in with them
      apt-mark showmanual 2>/dev/null | sort > "$TMPD/manual" || : > "$TMPD/manual"
      dpkg-query -W -f='${Package}\t${Version}\t${Installed-Size}\t${Essential}\t${Priority}\n' 2>/dev/null |
      while IFS="$(printf '\t')" read -r n v sz ess pri; do
        [ -n "$n" ] || continue
        local sf msg
        if grep -qxF "$n" "$TMPD/manual" 2>/dev/null; then
          sf="Safe"
          msg="Something you chose to install. Removing it leaves its dependencies behind - 'apt autoremove' tidies those up afterwards."
        else
          sf="Careful"
          msg="A dependency pulled in by something else you installed. Removing it directly can break whatever asked for it - apt will list what else would go first."
        fi
        case "$(rate_system_pkg "$n")" in Risky) sf="Risky"; msg="Part of the core system. Removing it can leave the machine unable to boot." ;; esac
        [ "$ess" = "yes" ] && { sf="Risky"; msg="Marked Essential by the distribution - the system is not expected to work without it."; }
        case "$pri" in required|important) sf="Risky"; msg="Priority '$pri' - the distribution treats this as part of the base system." ;; esac
        add_row "$sf" "apt" "$n" "$v" "${sz:-0}" "" "$SUDO apt-get remove --purge -y $n" \
          "$msg" >> "$APPS_FILE"
      done
    fi
    printf '.'
    if have rpm; then
      rpm -qa --qf '%{NAME}\t%{VERSION}\t%{SIZE}\n' 2>/dev/null |
      while IFS="$(printf '\t')" read -r n v sz; do
        [ -n "$n" ] || continue
        add_row "$(rate_system_pkg "$n")" "rpm" "$n" "$v" "$((${sz:-0}/1024))" "" \
          "$SUDO $(have dnf && echo dnf || echo yum) remove -y $n" \
          "A system package. Removing it may pull out anything that depends on it." >> "$APPS_FILE"
      done
    fi
    if have pacman; then
      pacman -Q 2>/dev/null | while read -r n v; do
        [ -n "$n" ] || continue
        add_row "$(rate_system_pkg "$n")" "pacman" "$n" "$v" 0 "" "$SUDO pacman -Rns --noconfirm $n" \
          "An Arch package. -Rns also removes its dependencies and configuration." >> "$APPS_FILE"
      done
    fi
    printf '.'
    if have flatpak; then
      flatpak list --app --columns=name,application,version 2>/dev/null |
      while IFS="$(printf '\t')" read -r n id v; do
        [ -n "$id" ] || continue
        add_row "Safe" "flatpak" "$n" "$v" 0 "$id" "flatpak uninstall -y $id" \
          "A Flatpak app. It runs in its own sandbox, so removing it affects nothing else." >> "$APPS_FILE"
      done
    fi
    if have snap; then
      snap list 2>/dev/null | tail -n +2 | while read -r n v rest; do
        [ -n "$n" ] || continue
        case "$n" in core|core18|core20|core22|core24|snapd|bare)
          add_row "Risky" "snap" "$n" "$v" 0 "" "$SUDO snap remove $n" \
            "A snap runtime that other snaps are built on. Removing it breaks every snap that needs it." >> "$APPS_FILE" ;;
        *)
          add_row "Safe" "snap" "$n" "$v" 0 "" "$SUDO snap remove $n" \
            "A snap app, sandboxed from the rest of the system." >> "$APPS_FILE" ;;
        esac
      done
    fi
    for d in "$HOME/Applications" "$HOME/.local/bin" /opt; do
      [ -d "$d" ] || continue
      for f in "$d"/*.AppImage "$d"/*.appimage; do
        [ -f "$f" ] || continue
        add_row "Safe" "appimage" "$(basename "$f")" "" "$(( $(wc -c < "$f" 2>/dev/null || echo 0) / 1024 ))" "$f" "delete-file" \
          "A self-contained AppImage - a single file. Deleting the file is the whole uninstall." >> "$APPS_FILE"
      done
    done
  fi
  printf ' done%s\n' "$R"
}

scan_cli() {
  : > "$CLI_FILE"
  printf '%s  Looking through your package managers' "$GRY"

  if have brew; then
    brew list --formula 2>/dev/null | while read -r f; do
      [ -n "$f" ] || continue
      local sf="Safe"
      case "$f" in git|python*|node|openssl*|ca-certificates|curl|coreutils) sf="Careful" ;; esac
      add_row "$sf" "brew" "$f" "" 0 "" "brew uninstall $f" \
        "A command-line program installed with Homebrew. Other Homebrew packages may depend on it - brew will refuse and tell you if so." >> "$CLI_FILE"
    done
  fi
  printf '.'
  if have npm; then
    npm ls -g --depth=0 --parseable 2>/dev/null | tail -n +2 | while read -r p; do
      [ -n "$p" ] || continue
      local n; n="$(basename "$p")"
      [ "$n" = "npm" ] && continue
      add_row "Safe" "npm" "$n" "" "$(dir_kb "$p")" "$p" "npm uninstall -g $n" \
        "A global npm tool. Only affects your terminal." >> "$CLI_FILE"
    done
  fi
  printf '.'
  for pipbin in pip3 pip; do
    have "$pipbin" || continue
    "$pipbin" list --format=freeze --disable-pip-version-check 2>/dev/null | while IFS='=' read -r n rest; do
      [ -n "$n" ] || continue
      case "$n" in pip|setuptools|wheel) continue ;; esac
      add_row "Careful" "$pipbin" "$n" "$(printf '%s' "$rest" | tr -d '=')" 0 "" "$pipbin uninstall -y $n" \
        "A Python package. Other Python programs may need it." >> "$CLI_FILE"
    done
    break
  done
  if have pipx; then
    pipx list --short 2>/dev/null | while read -r n v; do
      [ -n "$n" ] || continue
      add_row "Safe" "pipx" "$n" "$v" 0 "" "pipx uninstall $n" \
        "A Python app in its own isolated environment. Removing it affects nothing else." >> "$CLI_FILE"
    done
  fi
  printf '.'
  if have gem; then
    gem list --no-versions 2>/dev/null | grep -v '^\*' | while read -r n; do
      [ -n "$n" ] || continue
      add_row "Careful" "gem" "$n" "" 0 "" "gem uninstall -x $n" \
        "A Ruby gem. Other gems may depend on it." >> "$CLI_FILE"
    done
  fi
  if have cargo; then
    cargo install --list 2>/dev/null | grep -E '^[a-zA-Z0-9_-]+ v' | while read -r n v; do
      [ -n "$n" ] || continue
      add_row "Safe" "cargo" "$n" "$v" 0 "" "cargo uninstall $n" \
        "A Rust tool built with cargo. Only affects your terminal." >> "$CLI_FILE"
    done
  fi
  printf '.'
  gobin="${GOBIN:-$HOME/go/bin}"
  if [ -d "$gobin" ]; then
    for f in "$gobin"/*; do
      [ -f "$f" ] && [ -x "$f" ] || continue
      add_row "Safe" "gofile" "$(basename "$f")" "" "$(( $(wc -c < "$f" 2>/dev/null || echo 0) / 1024 ))" "$f" "delete-file" \
        "A Go program installed with 'go install'. It is one file." >> "$CLI_FILE"
    done
  fi
  if have dotnet; then
    dotnet tool list --global 2>/dev/null | tail -n +3 | while read -r n v rest; do
      [ -n "$n" ] || continue
      add_row "Safe" "dotnet" "$n" "$v" 0 "" "dotnet tool uninstall --global $n" \
        "A .NET global tool. Only affects your terminal." >> "$CLI_FILE"
    done
  fi
  if have composer; then
    composer global show 2>/dev/null | while read -r n v rest; do
      [ -n "$n" ] || continue
      add_row "Safe" "composer" "$n" "$v" 0 "" "composer global remove $n" \
        "A global PHP package." >> "$CLI_FILE"
    done
  fi
  printf ' done%s\n' "$R"
}

# =============================================================================
#  LISTING AND PICKING
# =============================================================================
VIEW="$TMPD/view"

show_list() { # show_list <file> <title> [filter]
  local file="$1" title="$2" filt="${3:-}"
  : > "$VIEW"
  section "$title"
  printf '  %s%-4s %-8s %-12s %-34s %-10s %s%s\n' "$B" "#" "Safe?" "Installed by" "Name" "Size" "Version" "$R"
  hr
  local i=0 k="" safety mgr name ver kb loc cmd plainx
  while IFS='|' read -r safety mgr name ver kb loc cmd plainx; do
    [ -n "$name" ] || continue
    [ "$BEGINNER" -eq 1 ] && [ "$safety" = "Risky" ] && continue
    if [ -n "$filt" ]; then
      printf '%s %s' "$name" "$mgr" | grep -qi -- "$filt" || continue
    fi
    i=$((i+1))
    printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$safety" "$mgr" "$name" "$ver" "$kb" "$loc" "$cmd" "$plainx" >> "$VIEW"
    printf '  %-4s %s %-12s %-34s %-10s %s\n' "$i" "$(badge "$safety")" \
      "$(printf '%.12s' "$mgr")" "$(printf '%.34s' "$name")" "$(human_kb "${kb:-0}")" "$(printf '%.14s' "$ver")"
    [ $((i % 25)) -eq 0 ] && { printf '%s  -- %s shown, Enter for more, q to stop --%s' "$GRY" "$i" "$R"; k=""; read -r k </dev/tty 2>/dev/null || k=""; [ "$k" = "q" ] && break; }
  done < "$file"
  hr
  if [ "$i" -eq 0 ]; then
    warn "Nothing to show here."
    [ "$BEGINNER" -eq 1 ] && plain "Beginner mode is hiding anything rated Risky. Menu option 'b' turns it off."
  else
    printf '%s  %s item(s). ' "$GRY" "$i"
    [ "$BEGINNER" -eq 1 ] && printf 'Risky items are hidden - press b in the main menu to show them.'
    printf '%s\n' "$R"
  fi
  return 0
}

explain_row() { # explain_row <n>
  local ln; ln="$(sed -n "${1}p" "$VIEW" 2>/dev/null)"
  [ -n "$ln" ] || { oops "No such number."; return 1; }
  local safety mgr name ver kb loc cmd plainx
  IFS='|' read -r safety mgr name ver kb loc cmd plainx <<EOF
$ln
EOF
  section "$name"
  printf '  %-16s %s\n' "Rating:"       "$(badge "$safety")"
  printf '  %-16s %s\n' "Installed by:" "$mgr"
  printf '  %-16s %s\n' "Version:"      "${ver:-unknown}"
  printf '  %-16s %s\n' "Size:"         "$(human_kb "${kb:-0}")"
  [ -n "$loc" ] && printf '  %-16s %s\n' "Lives in:" "$loc"
  printf '  %-16s %s%s%s\n' "Removed by:" "$CYN" "$cmd" "$R"
  printf '\n  %s%s%s\n' "$WHT" "$plainx" "$R"
}

expand_pick() { # "1 3 5-7 all" -> line numbers
  local total; total="$(wc -l < "$VIEW" 2>/dev/null | tr -d ' ')"
  local out="" tok a b i
  for tok in $1; do
    case "$tok" in
      all|ALL) i=1; while [ "$i" -le "$total" ]; do out="$out $i"; i=$((i+1)); done ;;
      *-*) a="${tok%%-*}"; b="${tok##*-}"
           [ -n "$a" ] && [ -n "$b" ] || continue
           case "$a" in *[!0-9]*) continue ;; esac
           case "$b" in *[!0-9]*) continue ;; esac
           i="$a"; while [ "$i" -le "$b" ] && [ "$i" -le "$total" ]; do out="$out $i"; i=$((i+1)); done ;;
      *) case "$tok" in *[!0-9]*) continue ;; esac
         [ "$tok" -ge 1 ] 2>/dev/null && [ "$tok" -le "$total" ] && out="$out $tok" ;;
    esac
  done
  printf '%s' "$out"
}

# =============================================================================
#  REMOVING THINGS
# =============================================================================
norm() { printf '%s' "$1" | tr -cd '[:alnum:]' | tr '[:upper:]' '[:lower:]'; }

leftover_dirs() { # leftover_dirs <name>
  local key; key="$(norm "$1")"
  [ ${#key} -ge 4 ] || return 0          # too short to match safely
  local roots=""
  if [ "$PLATFORM" = "macos" ]; then
    roots="$HOME/Library/Application Support $HOME/Library/Caches $HOME/Library/Preferences
           $HOME/Library/Logs $HOME/Library/Containers $HOME/Library/HTTPStorages
           $HOME/Library/Saved Application State $HOME/Library/LaunchAgents"
  else
    roots="$HOME/.config $HOME/.local/share $HOME/.cache $HOME/.local/state"
  fi
  local r d dn
  for r in $roots; do
    [ -d "$r" ] || continue
    for d in "$r"/*; do
      [ -e "$d" ] || continue
      dn="$(norm "$(basename "$d")")"
      [ ${#dn} -ge 4 ] || continue
      case "$dn" in
        "$key"|*"$key"*) printf '%s\n' "$d" ;;
      esac
    done
  done
}

quarantine_path() { # quarantine_path <path>
  local p="$1" dest
  case "${p%/}" in
    "$HOME"|""|"/"|"/usr"|"/etc"|"/var"|"/bin"|"/sbin"|"/lib"|"/opt"|"/boot"|"/System"|"/Library"|"/Applications"|\
    "$HOME/Library"|"$HOME/Documents"|"$HOME/Desktop"|"$HOME/Downloads"|"$HOME/Pictures"|"$HOME/Music"|"$HOME/Movies"|"$HOME/Videos")
      oops "Refusing to touch $p - that is a system or personal folder"; return 1 ;;
  esac
  [ -e "$p" ] || { warn "already gone: $p"; return 1; }
  dest="$QUAR_DIR/$(basename "$p")__$(date +%Y%m%d-%H%M%S)"
  if [ "$DRYRUN" -eq 1 ]; then printf '%s    would move %s -> quarantine%s\n' "$MAG" "$p" "$R"; return 0; fi
  if mv "$p" "$dest" 2>/dev/null || $SUDO mv "$p" "$dest" 2>/dev/null; then
    good "moved to quarantine: $p"; log "QUARANTINE $p -> $dest"; return 0
  fi
  oops "could not move $p"; return 1
}

remove_one() { # remove_one <viewline> <deep 0|1>
  local safety mgr name ver kb loc cmd plainx
  IFS='|' read -r safety mgr name ver kb loc cmd plainx <<EOF
$1
EOF
  printf '\n%s  %s%s\n' "$B$WHT" "$name" "$R"
  case "$cmd" in
    move-to-quarantine)
      [ -n "$loc" ] && quarantine_path "$loc" || warn "no location recorded" ;;
    delete-file)
      if [ -n "$loc" ] && [ -f "$loc" ]; then quarantine_path "$loc"; else warn "file already gone"; fi ;;
    *)
      if [ "$DRYRUN" -eq 1 ]; then printf '%s    would run: %s%s\n' "$MAG" "$cmd" "$R"
      else
        log "UNINSTALL $name : $cmd"
        if sh -c "$cmd" >>"$LOG_FILE" 2>&1; then good "removed with: $cmd"
        else oops "that command reported a problem - see $LOG_FILE"; fi
      fi ;;
  esac

  [ "$2" -eq 1 ] || return 0
  local found=0 d
  for d in $(leftover_dirs "$name"); do
    found=$((found+1))
    quarantine_path "$d"
  done
  [ "$found" -eq 0 ] && plain "no leftover settings or caches found"
  return 0
}

# =============================================================================
#  UPDATES
# =============================================================================
screen_updates() {
  banner "Updates" "What has a newer version available"
  if [ "$PLATFORM" = "macos" ]; then
    section "macOS system updates";  softwareupdate -l 2>&1 | sed 's/^/  /' | head -30
    have brew && { section "Homebrew"; brew outdated 2>/dev/null | sed 's/^/  /' | head -40; }
    have mas  && { section "Mac App Store"; mas outdated 2>/dev/null | sed 's/^/  /' | head -30; }
  else
    if have apt; then section "System packages (apt)"; apt list --upgradable 2>/dev/null | tail -n +2 | sed 's/^/  /' | head -40
    elif have dnf; then section "System packages (dnf)"; dnf check-update 2>/dev/null | sed 's/^/  /' | head -40
    elif have pacman; then section "System packages (pacman)"; pacman -Qu 2>/dev/null | sed 's/^/  /' | head -40; fi
    have flatpak && { section "Flatpak"; flatpak remote-ls --updates 2>/dev/null | sed 's/^/  /' | head -25; }
    have snap && { section "Snap"; snap refresh --list 2>/dev/null | sed 's/^/  /' | head -25; }
  fi
  have npm && { section "npm global tools"; npm outdated -g --depth=0 2>/dev/null | sed 's/^/  /' | head -20; }
  for pb in pip3 pip; do have "$pb" && { section "Python packages"; "$pb" list --outdated --disable-pip-version-check 2>/dev/null | sed 's/^/  /' | head -20; break; }; done

  if ask "Install everything that has an update?"; then
    if [ "$PLATFORM" = "macos" ]; then
      run softwareupdate -ia
      have brew && { run brew update; run brew upgrade; }
      have mas && run mas upgrade
    else
      if have apt; then run $SUDO apt-get update && run $SUDO apt-get upgrade -y
      elif have dnf; then run $SUDO dnf upgrade -y
      elif have pacman; then run $SUDO pacman -Syu --noconfirm; fi
      have flatpak && run flatpak update -y
      have snap && run $SUDO snap refresh
    fi
    good "Updates finished."
  fi
  pause
}

# =============================================================================
#  WHAT STARTS WITH THE SYSTEM
# =============================================================================
screen_startup() {
  banner "Starts with your system" "Programs and services that launch on their own"
  if [ "$PLATFORM" = "macos" ]; then
    for d in "$HOME/Library/LaunchAgents" /Library/LaunchAgents /Library/LaunchDaemons; do
      [ -d "$d" ] || continue
      section "$d"
      for f in "$d"/*.plist; do
        [ -f "$f" ] || continue
        case "$(basename "$f")" in
          com.apple.*) printf '  %s %s %s(part of macOS)%s\n' "$(badge Risky)" "$(basename "$f" .plist)" "$GRY" "$R" ;;
          *)           printf '  %s %s\n' "$(badge Safe)" "$(basename "$f" .plist)" ;;
        esac
      done
    done
    plain "To stop one:  launchctl unload -w <path to the plist>"
    plain "Login items live in System Settings > General > Login Items."
  else
    section "Enabled services (systemd)"
    if have systemctl; then
      systemctl list-unit-files --state=enabled --no-pager --no-legend 2>/dev/null | head -40 |
      while read -r unit state rest; do
        case "$unit" in
          systemd-*|dbus*|getty*|network*|ssh*|cron*|systemd*) printf '  %s %s\n' "$(badge Risky)" "$unit" ;;
          *) printf '  %s %s\n' "$(badge Careful)" "$unit" ;;
        esac
      done
      plain "To stop one:  $SUDO systemctl disable --now <unit>"
    else
      warn "systemd is not in use on this system."
    fi
    section "Desktop autostart"
    for d in "$HOME/.config/autostart" /etc/xdg/autostart; do
      [ -d "$d" ] || continue
      for f in "$d"/*.desktop; do
        [ -f "$f" ] || continue
        printf '  %s %-40s %s%s%s\n' "$(badge Safe)" "$(basename "$f" .desktop)" "$GRY" "$d" "$R"
      done
    done
    plain "To stop one, delete or edit its .desktop file in ~/.config/autostart."
    section "Your cron jobs"
    crontab -l 2>/dev/null | grep -v '^#' | sed 's/^/  /' | head -20 || plain "none"
  fi
  pause
}

# =============================================================================
#  FREE UP SPACE
# =============================================================================
clean_target() { # clean_target <label> <path> <safety> <explanation>
  [ -d "$2" ] || return 0
  local kb; kb="$(dir_kb "$2")"
  [ -n "$kb" ] && [ "$kb" -gt 1024 ] 2>/dev/null || return 0
  printf '  %s %-34s %-10s %s\n' "$(badge "$3")" "$(printf '%.34s' "$1")" "$(human_kb "$kb")" "$2"
  printf '%s|%s|%s|%s\n' "$3" "$1" "$2" "$4" >> "$TMPD/clean"
}

screen_cleanup() {
  banner "Free up space" "Caches and files left behind by programs you removed"
  : > "$TMPD/clean"
  section "Found"
  if [ "$PLATFORM" = "macos" ]; then
    clean_target "Your app caches"        "$HOME/Library/Caches"            Safe    "Apps rebuild these automatically. Never contains your documents."
    clean_target "Your app logs"          "$HOME/Library/Logs"              Safe    "Diagnostic logs written by apps."
    clean_target "Saved window positions" "$HOME/Library/Saved Application State" Safe "Apps forget which windows were open. Nothing else changes."
    clean_target "Xcode derived data"     "$HOME/Library/Developer/Xcode/DerivedData" Safe "Xcode build output. Rebuilt on your next build."
    clean_target "iOS device support"     "$HOME/Library/Developer/Xcode/iOS DeviceSupport" Careful "Debug symbols per iOS version. Re-downloaded when you next attach that device."
    clean_target "Trash"                  "$HOME/.Trash"                    Careful "Everything you have deleted but not emptied. Gone for good afterwards."
  else
    clean_target "Your cache folder"      "$HOME/.cache"                    Safe    "Programs rebuild these automatically. Never contains your documents."
    clean_target "Thumbnail cache"        "$HOME/.cache/thumbnails"         Safe    "Picture previews. Rebuilt as you browse folders."
    clean_target "Package download cache" "/var/cache/apt/archives"         Safe    "Downloaded .deb files already installed. Re-downloaded if ever needed."
    clean_target "DNF cache"              "/var/cache/dnf"                  Safe    "Downloaded packages already installed."
    clean_target "Pacman cache"           "/var/cache/pacman/pkg"           Safe    "Downloaded packages already installed."
    clean_target "Systemd journal"        "/var/log/journal"                Careful "System logs. Useful when something goes wrong - keep if you are troubleshooting."
    clean_target "Trash"                  "$HOME/.local/share/Trash"        Careful "Everything you have deleted but not emptied. Gone for good afterwards."
  fi
  hr
  [ -s "$TMPD/clean" ] || { warn "Nothing worth clearing - your system is already tidy."; pause; return; }
  local total; total=0
  while IFS='|' read -r sf lbl pth exp; do
    local k; k="$(dir_kb "$pth")"; total=$((total + ${k:-0}))
  done < "$TMPD/clean"
  info "About $(human_kb "$total") could be freed."
  plain "Everything here is MOVED to $QUAR_DIR, not deleted - you can put it back."

  if ask "Clear the Safe ones now?"; then
    while IFS='|' read -r sf lbl pth exp; do
      [ "$sf" = "Safe" ] || continue
      if [ "$DRYRUN" -eq 1 ]; then printf '%s    would empty %s%s\n' "$MAG" "$pth" "$R"; continue; fi
      local n=0
      for item in "$pth"/*; do [ -e "$item" ] || continue; rm -rf "$item" 2>/dev/null && n=$((n+1)); done
      good "cleared $n item(s) from $lbl"
      log "CLEANED $pth ($n items)"
    done < "$TMPD/clean"
  fi
  if [ "$BEGINNER" -eq 0 ]; then
    have brew && ask "Also run 'brew cleanup'?" && run brew cleanup
    have flatpak && ask "Also remove unused Flatpak runtimes?" && run flatpak uninstall --unused -y
    have journalctl && ask "Also trim the systemd journal to 200 MB?" && run $SUDO journalctl --vacuum-size=200M
  fi
  pause
}

# =============================================================================
#  SPEED UP  (memory and system caches)
# =============================================================================
screen_speedup() {
  banner "Speed up" "Free cached memory and clear system caches"
  section "Memory right now"
  if [ "$PLATFORM" = "macos" ]; then
    vm_stat 2>/dev/null | head -8 | sed 's/^/  /'
    plain "On macOS, 'inactive' and 'speculative' pages are cache - macOS frees them automatically when a program needs the memory."
  else
    free -h 2>/dev/null | sed 's/^/  /'
    plain "The 'buff/cache' column is disk cache. Linux frees it automatically the moment a program needs the memory."
  fi
  section "What can actually be done"
  printf '  %s %-34s %s\n' "$(badge Safe)"    "Flush the DNS cache"        "Fixes sites that resolve to the wrong address."
  printf '  %s %-34s %s\n' "$(badge Safe)"    "Drop cached file data"      "Frees cache immediately. The system would have done it on demand anyway."
  [ "$PLATFORM" = "linux" ] && printf '  %s %-34s %s\n' "$(badge Safe)" "Rebuild the font cache" "Fixes fonts that will not appear."
  hr
  plain "Neither of these makes a healthy machine faster - the memory was already available."
  plain "They help when something is misbehaving, not as routine maintenance."

  if ask "Flush the DNS cache?"; then
    if [ "$PLATFORM" = "macos" ]; then
      run $SUDO dscacheutil -flushcache
      run $SUDO killall -HUP mDNSResponder
    else
      have resolvectl && run $SUDO resolvectl flush-caches
      have systemd-resolve && run $SUDO systemd-resolve --flush-caches
    fi
    good "DNS cache flushed."
  fi
  if ask "Drop cached file data?"; then
    if [ "$PLATFORM" = "macos" ]; then
      run $SUDO purge && good "macOS page cache purged."
    else
      sync
      if [ "$DRYRUN" -eq 1 ]; then printf '%s    would drop caches%s\n' "$MAG" "$R"
      elif printf '3' | $SUDO tee /proc/sys/vm/drop_caches >/dev/null 2>&1; then good "Page cache dropped."
      else oops "That needs root - run this script with sudo to do it."; fi
    fi
  fi
  if [ "$PLATFORM" = "linux" ] && have fc-cache && ask "Rebuild the font cache?"; then
    run fc-cache -f && good "Font cache rebuilt."
  fi
  pause
}

# =============================================================================
#  HEALTH AND HARDWARE
# =============================================================================
screen_health() {
  banner "Health check" "Reads only - nothing here changes anything"
  section "System"
  printf '  %-22s %s %s\n' "Operating system:" "$OS_NAME" "$OS_VER"
  printf '  %-22s %s\n' "Kernel:"  "$(uname -r 2>/dev/null)"
  printf '  %-22s %s\n' "Machine:" "$(uname -m 2>/dev/null)"
  printf '  %-22s %s\n' "Hostname:" "$(hostname 2>/dev/null)"
  printf '  %-22s %s\n' "Uptime:"  "$(uptime 2>/dev/null | sed 's/^ *//')"

  section "Disks"
  df -h 2>/dev/null | awk 'NR==1 || /^\/dev|^\/System/ {print "  " $0}' | head -12
  df -h 2>/dev/null | awk '/^\/dev|^\/System/ { gsub(/%/,"",$5); if ($5+0 >= 90) print "  !! " $6 " is " $5 "% full" }'

  section "Memory"
  if [ "$PLATFORM" = "macos" ]; then
    printf '  %-22s %s\n' "Installed:" "$(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1073741824 )) GB"
    have memory_pressure && memory_pressure 2>/dev/null | tail -3 | sed 's/^/  /'
  else
    free -h 2>/dev/null | sed 's/^/  /'
  fi

  section "Processor"
  if [ "$PLATFORM" = "macos" ]; then
    printf '  %-22s %s\n' "CPU:"    "$(sysctl -n machdep.cpu.brand_string 2>/dev/null)"
    printf '  %-22s %s\n' "Cores:"  "$(sysctl -n hw.ncpu 2>/dev/null)"
  else
    lscpu 2>/dev/null | grep -E '^(Model name|CPU\(s\)|Thread|Core|Architecture)' | sed 's/^/  /'
  fi

  section "Battery"
  if [ "$PLATFORM" = "macos" ]; then
    pmset -g batt 2>/dev/null | sed 's/^/  /' || plain "no battery"
  else
    local bfound=0
    for b in /sys/class/power_supply/BAT*; do
      [ -d "$b" ] || continue; bfound=1
      printf '  %-22s %s%%\n' "Charge:" "$(cat "$b/capacity" 2>/dev/null)"
      printf '  %-22s %s\n'  "Status:" "$(cat "$b/status" 2>/dev/null)"
      if [ -r "$b/charge_full" ] && [ -r "$b/charge_full_design" ]; then
        local cf cd
        cf="$(cat "$b/charge_full")"; cd="$(cat "$b/charge_full_design")"
        [ "${cd:-0}" -gt 0 ] 2>/dev/null && printf '  %-22s %s%%\n' "Battery health:" "$(( cf * 100 / cd ))"
      fi
    done
    [ "$bfound" -eq 0 ] && plain "no battery - desktop or always on mains"
  fi

  section "Problems"
  local probs=0
  if [ "$PLATFORM" = "linux" ] && have systemctl; then
    local failed; failed="$(systemctl --failed --no-legend --no-pager 2>/dev/null | wc -l | tr -d ' ')"
    if [ "${failed:-0}" -gt 0 ]; then
      oops "$failed service(s) have failed:"; systemctl --failed --no-legend --no-pager 2>/dev/null | sed 's/^/      /' | head -10
      probs=1
    fi
  fi
  if have smartctl; then
    for disk in /dev/sd? /dev/nvme?n1 /dev/disk0; do
      [ -e "$disk" ] || continue
      local h; h="$($SUDO smartctl -H "$disk" 2>/dev/null | grep -iE 'overall-health|SMART Health' | head -1)"
      [ -n "$h" ] && printf '  %s: %s\n' "$disk" "$h"
    done
  else
    plain "Install smartmontools for disk health readings (smartctl)."
  fi
  [ "$probs" -eq 0 ] && good "Nothing obviously wrong."
  pause
}

screen_hardware() {
  banner "My PC" "What this machine is made of"
  if [ "$PLATFORM" = "macos" ]; then
    section "Overview";  system_profiler SPHardwareDataType 2>/dev/null | sed 's/^/  /' | head -25
    section "Graphics";  system_profiler SPDisplaysDataType 2>/dev/null | sed 's/^/  /' | head -25
    section "Storage";   diskutil list 2>/dev/null | sed 's/^/  /' | head -30
    section "Network";   networksetup -listallhardwareports 2>/dev/null | sed 's/^/  /' | head -20
  else
    section "Overview"
    for f in /sys/devices/virtual/dmi/id/sys_vendor /sys/devices/virtual/dmi/id/product_name /sys/devices/virtual/dmi/id/bios_version; do
      [ -r "$f" ] && printf '  %-16s %s\n' "$(basename "$f"):" "$(cat "$f" 2>/dev/null)"
    done
    section "Processor"; lscpu 2>/dev/null | sed 's/^/  /' | head -20
    section "Memory";    { have dmidecode && $SUDO dmidecode -t memory 2>/dev/null | grep -E 'Size:|Speed:|Manufacturer:|Part Number:' | sed 's/^/  /' | head -24; } || free -h | sed 's/^/  /'
    section "Graphics";  { have lspci && lspci 2>/dev/null | grep -iE 'vga|3d|display' | sed 's/^/  /'; } || plain "lspci not available"
    section "Storage";   lsblk -o NAME,SIZE,TYPE,MOUNTPOINT,MODEL 2>/dev/null | sed 's/^/  /' | head -25
    section "Network";   { have ip && ip -brief addr 2>/dev/null | sed 's/^/  /'; } || ifconfig 2>/dev/null | sed 's/^/  /' | head -20
    section "Temperature"; { have sensors && sensors 2>/dev/null | sed 's/^/  /' | head -20; } || plain "Install lm-sensors for temperature readings."
  fi
  pause
}

# =============================================================================
#  PRIVACY
#  Each entry:  safety | title | apply | revert | what you lose
# =============================================================================
privacy_table() {
  if [ "$PLATFORM" = "macos" ]; then
    cat <<'EOT'
Safe|Stop personalised Apple ads|defaults write com.apple.AdLib allowApplePersonalizedAdvertising -bool false|defaults write com.apple.AdLib allowApplePersonalizedAdvertising -bool true|You still see the same number of ads in the App Store and News - they just stop being tailored to you. Nothing breaks.
Safe|Stop sending Siri recordings for review|defaults write com.apple.assistant.support "Siri Data Sharing Opt-In Status" -int 2|defaults write com.apple.assistant.support "Siri Data Sharing Opt-In Status" -int 1|Apple stops keeping audio of your Siri requests for human review. Siri itself works exactly as before.
Safe|Turn off Siri Suggestions in Spotlight|defaults write com.apple.lookup.shared LookupSuggestionsDisabled -bool true|defaults write com.apple.lookup.shared LookupSuggestionsDisabled -bool false|Spotlight stops sending what you type to Apple for web suggestions. It still searches your own files instantly.
Safe|Stop the crash reporter pop-up|defaults write com.apple.CrashReporter DialogType none|defaults write com.apple.CrashReporter DialogType crashreport|No more "application quit unexpectedly" dialog. Crashes still happen and are still logged locally - you just are not asked to send them.
Careful|Turn off Location Services prompt data|defaults write com.apple.locationmenu ShowSystemServices -bool true|defaults write com.apple.locationmenu ShowSystemServices -bool false|Shows you in the menu bar whenever a system service uses your location. Nothing is blocked - it just stops being invisible.
Careful|Disable Handoff between devices|defaults write ~/Library/Preferences/ByHost/com.apple.coreservices.useractivityd ActivityAdvertisingAllowed -bool false|defaults write ~/Library/Preferences/ByHost/com.apple.coreservices.useractivityd ActivityAdvertisingAllowed -bool true|Your Mac stops broadcasting what you are doing to nearby Apple devices. You lose "continue on iPhone" and universal clipboard.
EOT
  else
    cat <<'EOT'
Safe|Stop GNOME sending technical reports|gsettings set org.gnome.desktop.privacy send-software-usage-stats false|gsettings set org.gnome.desktop.privacy send-software-usage-stats true|Your desktop stops uploading usage statistics. No feature changes.
Safe|Stop remembering recently used files|gsettings set org.gnome.desktop.privacy remember-recent-files false|gsettings set org.gnome.desktop.privacy remember-recent-files true|The Recent list in file dialogs and the Files app stays empty. You open files by browsing to them instead.
Safe|Turn off desktop location services|gsettings set org.gnome.system.location enabled false|gsettings set org.gnome.system.location enabled true|Weather, Maps and automatic time zone stop knowing where you are. Set your time zone by hand afterwards.
Safe|Stop Ubuntu crash reporting (whoopsie)|SUDOHERE systemctl disable --now whoopsie|SUDOHERE systemctl enable --now whoopsie|Crash reports stop being sent to Canonical. Crashes still happen and are still logged locally.
Safe|Stop the Ubuntu hardware survey|SUDOHERE systemctl disable --now popularity-contest.timer|SUDOHERE systemctl enable --now popularity-contest.timer|Your package list stops being reported to the Debian/Ubuntu popularity survey.
Careful|Turn off Apport crash interception|SUDOHERE systemctl disable --now apport|SUDOHERE systemctl enable --now apport|Ubuntu stops catching crashes to offer a report. You also lose the automatic crash dialog that sometimes helps diagnose a problem.
Careful|Clear and stop shell history|history -c; unset HISTFILE|export HISTFILE=~/.bash_history|Your terminal stops remembering commands. Pressing the up arrow no longer brings anything back.
EOT
  fi
}

screen_privacy() {
  banner "Privacy" "Each one tells you what stops working before you change it"
  : > "$VIEW"
  section "What you can change"
  local i=0 sf ttl ap rv ef
  privacy_table | while IFS='|' read -r sf ttl ap rv ef; do
    [ -n "$ttl" ] || continue
    [ "$BEGINNER" -eq 1 ] && [ "$sf" = "Risky" ] && continue
    i=$((i+1))
    printf '%s|%s|%s|%s|%s\n' "$sf" "$ttl" "$ap" "$rv" "$ef" >> "$VIEW"
    printf '  %-3s %s %s\n' "$i" "$(badge "$sf")" "$ttl"
    printf '      %s%s%s\n' "$GRY" "$ef" "$R"
  done
  hr
  plain "Nothing here is applied until you pick a number."
  printf '\n%s  Numbers to apply (e.g. 1 3), r<number> to undo one, or Enter to go back:%s ' "$YEL" "$R"
  local pick=""; read -r pick || return
  [ -n "$pick" ] || return
  local tok ln sf2 ttl2 ap2 rv2 ef2
  for tok in $pick; do
    local undo=0 num="$tok"
    case "$tok" in r*|R*) undo=1; num="${tok#[rR]}" ;; esac
    case "$num" in ''|*[!0-9]*) continue ;; esac
    ln="$(sed -n "${num}p" "$VIEW")"; [ -n "$ln" ] || continue
    IFS='|' read -r sf2 ttl2 ap2 rv2 ef2 <<EOF
$ln
EOF
    local cmd; if [ "$undo" -eq 1 ]; then cmd="$rv2"; else cmd="$ap2"; fi
    cmd="$(printf '%s' "$cmd" | sed "s|SUDOHERE|$SUDO|g")"
    if [ "$sf2" != "Safe" ] && [ "$undo" -eq 0 ]; then
      ask_twice "Apply: $ttl2 ?" "$ef2" || continue
    fi
    if [ "$DRYRUN" -eq 1 ]; then printf '%s    would run: %s%s\n' "$MAG" "$cmd" "$R"; continue; fi
    log "PRIVACY: $cmd"
    if sh -c "$cmd" >>"$LOG_FILE" 2>&1; then
      [ "$undo" -eq 1 ] && good "put back: $ttl2" || good "applied: $ttl2"
    else
      oops "could not change '$ttl2' - see $LOG_FILE"
    fi
  done
  info "Some changes need you to sign out and back in."
  pause
}

# =============================================================================
#  APPS AND COMMAND-LINE TOOLS
# =============================================================================
removal_screen() { # removal_screen <file> <title> <subtitle>
  local file="$1" title="$2" sub="$3" filt=""
  while :; do
    banner "$title" "$sub"
    show_list "$file" "$title" "$filt"
    printf '\n%s  Numbers to remove   |  ?<n> explain one  |  /text search  |  Enter go back%s\n' "$GRY" "$R"
    printf '%s  >%s ' "$YEL$B" "$R"
    local pick=""; read -r pick || return
    case "$pick" in
      "") return ;;
      /*) filt="${pick#/}"; continue ;;
      \?*) explain_row "${pick#\?}"; pause; continue ;;
    esac
    local nums; nums="$(expand_pick "$pick")"
    [ -n "$nums" ] || { oops "Nothing recognised in '$pick'."; sleep 1; continue; }

    printf '\n%s  About to remove:%s\n' "$B" "$R"
    local n ln sf nm risky=0
    for n in $nums; do
      ln="$(sed -n "${n}p" "$VIEW")"
      sf="$(printf '%s' "$ln" | cut -d'|' -f1)"
      nm="$(printf '%s' "$ln" | cut -d'|' -f3)"
      printf '    %s %s\n' "$(badge "$sf")" "$nm"
      [ "$sf" = "Risky" ] && risky=1
    done
    ask "Remove these?" || continue
    if [ "$risky" -eq 1 ]; then
      ask_twice "One or more is rated Risky." "Removing a Risky item can stop your system booting or break other software." || continue
    fi
    local deep=0
    ask "Also clear the settings and caches they leave behind?" && deep=1
    for n in $nums; do
      ln="$(sed -n "${n}p" "$VIEW")"
      remove_one "$ln" "$deep"
    done
    good "Done. Anything moved is in $QUAR_DIR"
    plain "Delete that folder yourself once you are happy nothing broke."
    pause
    scan_apps >/dev/null 2>&1
    scan_cli  >/dev/null 2>&1
  done
}

screen_apps() {
  [ -s "$APPS_FILE" ] || { banner "My apps" "Reading what is installed"; scan_apps; }
  removal_screen "$APPS_FILE" "My apps" "Everything installed on this machine"
}

screen_cli() {
  [ -s "$CLI_FILE" ] || { banner "Command-line tools" "Checking every package manager"; scan_cli; }
  removal_screen "$CLI_FILE" "Command-line tools" "Things you installed by typing a command, which no app list ever shows"
}

# =============================================================================
#  MAIN MENU
# =============================================================================
main_menu() {
  while :; do
    local modetxt modecol
    if [ "$BEGINNER" -eq 1 ]; then modetxt="Beginner (risky options hidden)"; modecol="$GRN"
    else modetxt="Advanced (everything shown)"; modecol="$YEL"; fi
    local drytxt=""
    [ "$DRYRUN" -eq 1 ] && drytxt="   ${MAG}DRY RUN - nothing will actually change${R}"

    banner "App and System Manager  v$VERSION" "$OS_NAME $OS_VER   -   $(uname -m 2>/dev/null)"
    printf '\n  %sWhat would you like to do?%s\n\n' "$B$WHT" "$R"
    printf '   %s1%s  Show me what is installed        %s every app, with a Safe/Careful/Risky rating%s\n' "$CYN$B" "$R" "$GRY" "$R"
    printf '   %s2%s  Tools I installed by typing      %s brew, npm, pip, cargo, gem and friends%s\n'      "$CYN$B" "$R" "$GRY" "$R"
    printf '   %s3%s  Update my programs               %s everything that has a newer version%s\n'          "$CYN$B" "$R" "$GRY" "$R"
    printf '   %s4%s  Free up disk space               %s caches and leftovers, moved to quarantine%s\n'    "$CYN$B" "$R" "$GRY" "$R"
    printf '   %s5%s  Speed up                         %s flush caches, free cached memory%s\n'             "$CYN$B" "$R" "$GRY" "$R"
    printf '   %s6%s  What starts with my system       %s services and login items%s\n'                     "$CYN$B" "$R" "$GRY" "$R"
    printf '   %s7%s  Improve my privacy               %s each one says what stops working%s\n'             "$CYN$B" "$R" "$GRY" "$R"
    printf '   %s8%s  Check my system is healthy       %s disks, memory, battery, failures%s\n'             "$CYN$B" "$R" "$GRY" "$R"
    printf '   %s9%s  What this machine is made of     %s processor, memory, storage, graphics%s\n'         "$CYN$B" "$R" "$GRY" "$R"
    printf '\n'
    printf '   %sb%s  Switch mode                      %s%s%s\n' "$CYN$B" "$R" "$modecol" "$modetxt" "$R"
    printf '   %sd%s  Dry run on/off                   %s try things safely first%s%s\n' "$CYN$B" "$R" "$GRY" "$R" "$drytxt"
    printf '   %sf%s  Open the quarantine folder       %s%s%s\n' "$CYN$B" "$R" "$GRY" "$QUAR_DIR" "$R"
    printf '   %sq%s  Quit\n' "$CYN$B" "$R"
    printf '\n%s  The colour code:  %sSafe%s = go ahead   %sCareful%s = read first   %sRisky%s = can break things%s\n' \
      "$GRY" "$GRN$B" "$R$GRY" "$YEL$B" "$R$GRY" "$RED$B" "$R$GRY" "$R"
    printf '\n%s  >%s ' "$YEL$B" "$R"
    local c=""; read -r c || return
    case "$c" in
      1) screen_apps ;;
      2) screen_cli ;;
      3) screen_updates ;;
      4) screen_cleanup ;;
      5) screen_speedup ;;
      6) screen_startup ;;
      7) screen_privacy ;;
      8) screen_health ;;
      9) screen_hardware ;;
      b|B) BEGINNER=$((1-BEGINNER)) ;;
      d|D) DRYRUN=$((1-DRYRUN)) ;;
      f|F) if [ "$PLATFORM" = "macos" ]; then open "$QUAR_DIR" 2>/dev/null || printf '  %s\n' "$QUAR_DIR"
           else (xdg-open "$QUAR_DIR" >/dev/null 2>&1 &) || printf '  %s\n' "$QUAR_DIR"; fi; sleep 1 ;;
      q|Q) clear 2>/dev/null; printf '%s  Log: %s%s\n' "$GRY" "$LOG_FILE" "$R"; exit 0 ;;
      *) ;;
    esac
  done
}

# =============================================================================
#  START
# =============================================================================
if [ "$PLATFORM" = "other" ]; then
  printf '%sThis tool runs on macOS and Linux. Detected: %s%s\n' "$RED" "$OS" "$R"
  printf 'On Windows, use WinAppManager.ps1 instead.\n'
  exit 1
fi

case "${1:-}" in
  --help|-h)
    printf 'App and System Manager v%s - macOS and Linux\n\n' "$VERSION"
    printf 'Usage: bash appmanager.sh [--dry-run] [--advanced]\n\n'
    printf '  --dry-run    show every command it would run, change nothing\n'
    printf '  --advanced   start with risky options visible\n'
    printf '  --help       this text\n\n'
    printf 'Data, logs, backups and quarantine live in:\n  %s\n' "$DATA_DIR"
    exit 0 ;;
esac
for a in "$@"; do
  case "$a" in
    --dry-run) DRYRUN=1 ;;
    --advanced) BEGINNER=0 ;;
  esac
done

log "session start on $OS_NAME $OS_VER"
banner "App and System Manager" "Starting up on $OS_NAME $OS_VER"
scan_apps
scan_cli
main_menu
