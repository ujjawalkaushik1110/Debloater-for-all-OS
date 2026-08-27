#!/usr/bin/env bash
# Pushes this folder to GitHub. Run it once; after that use normal git commands.
set -e
cd "$(dirname "$0")"
REMOTE="https://github.com/ujjawalkaushik1110/Debloater-for-all-OS.git"

command -v git >/dev/null 2>&1 || { echo "Git is not installed."; exit 1; }
[ -d .git ] || git init >/dev/null 2>&1

# Git refuses to commit until it knows who you are.
if [ -z "$(git config user.email 2>/dev/null)" ]; then
  echo "Git does not know who you are yet, so it cannot record a commit."
  printf '  Your GitHub username [ujjawalkaushik1110]: '
  read -r GHUSER || true
  [ -n "${GHUSER:-}" ] || GHUSER=ujjawalkaushik1110
  git config user.name  "$GHUSER"
  git config user.email "$GHUSER@users.noreply.github.com"
  echo "  Identity set to $GHUSER <$GHUSER@users.noreply.github.com>"
  echo "  (that noreply address is a real GitHub one - it keeps your email private)"
  echo
fi

git add -A
git commit -m "Debloater for all OS - Windows, macOS and Linux" >/dev/null 2>&1 || true
git rev-parse HEAD >/dev/null 2>&1 || { echo "Could not create a commit - run 'git status' here."; exit 1; }
git branch -M main
echo "Commits ready: $(git rev-list --count HEAD)"

git remote remove origin >/dev/null 2>&1 || true
git remote add origin "$REMOTE"
cat <<'MSG'

--------------------------------------------------------------
 GitHub will now ask for a username and password.

 For the PASSWORD, paste a Personal Access Token - NOT your
 real password. GitHub stopped accepting passwords in 2021.

 Make one at:  https://github.com/settings/tokens
 Choose "Generate new token (classic)" and tick the "repo" box.
--------------------------------------------------------------

MSG
git push -u origin main && echo && echo "Done: https://github.com/ujjawalkaushik1110/Debloater-for-all-OS"
