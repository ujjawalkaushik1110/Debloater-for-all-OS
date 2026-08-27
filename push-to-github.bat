@echo off
setlocal enabledelayedexpansion
cd /d "%~dp0"
echo.
echo  ==============================================================
echo   Pushing Debloater-for-all-OS to GitHub
echo  ==============================================================
echo.

REM ---- 1. is git installed at all? ----
where git >nul 2>&1
if errorlevel 1 (
  echo  Git is not installed on this PC.
  echo  Get it from https://git-scm.com/download/win then run this again.
  echo.
  pause
  exit /b 1
)

if not exist ".git" git init >nul 2>&1

REM ---- 2. does git know who you are? this is what failed last time ----
set "GITEMAIL="
for /f "delims=" %%i in ('git config user.email 2^>nul') do set "GITEMAIL=%%i"
if defined GITEMAIL goto HAVEIDENT

echo  Git does not know who you are yet, so it cannot record a commit.
echo  Press Enter to accept the default shown in brackets.
echo.
set "GHUSER="
set /p "GHUSER=  Your GitHub username [ujjawalkaushik1110]: "
if not defined GHUSER set "GHUSER=ujjawalkaushik1110"
git config user.name "!GHUSER!"
git config user.email "!GHUSER!@users.noreply.github.com"
echo.
echo  Identity set to !GHUSER! - !GHUSER!@users.noreply.github.com
echo  (that noreply address is a real GitHub one, it keeps your email private)
echo.

:HAVEIDENT
REM ---- 3. commit everything ----
git add -A
git commit -m "Debloater for all OS - Windows, macOS and Linux" >nul 2>&1
git rev-parse HEAD >nul 2>&1
if errorlevel 1 (
  echo  Could not create a commit. Run "git status" in this folder to see why.
  echo.
  pause
  exit /b 1
)
git branch -M main
for /f "delims=" %%c in ('git rev-list --count HEAD') do echo  Commits ready: %%c

REM ---- 4. point at the repository and push ----
git remote remove origin >nul 2>&1
git remote add origin https://github.com/ujjawalkaushik1110/Debloater-for-all-OS.git
echo.
echo  --------------------------------------------------------------
echo   GitHub will now ask for a username and password.
echo.
echo   For the PASSWORD, paste a Personal Access Token - NOT your
echo   real password. GitHub stopped accepting passwords in 2021.
echo.
echo   Make one at:  https://github.com/settings/tokens
echo   Choose "Generate new token (classic)" and tick the "repo" box.
echo  --------------------------------------------------------------
echo.
git push -u origin main
if errorlevel 1 (
  echo.
  echo  Push failed. The usual reasons:
  echo    - you typed your password instead of a Personal Access Token
  echo    - the token is missing the "repo" permission
  echo    - the repository owner or name is wrong
  echo.
) else (
  echo.
  echo  Done. Your code is now at:
  echo  https://github.com/ujjawalkaushik1110/Debloater-for-all-OS
  echo.
)
pause
