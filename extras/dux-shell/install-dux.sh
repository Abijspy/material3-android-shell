#!/usr/bin/env bash
# Interactive Dux Shell installer for Arch Linux + niri.
#
# The upstream installer (install.duxlabs.dev) builds the -git packages.
# This one installs the packaged builds instead:
#   official repos : dux-shell, dux-gop (falls back to dgop)
#   AUR            : dux-qt-base-bin (the runtime dux-shell 2.2 uses in place
#                    of quickshell), dux-search-bin, dux-calendar-bin,
#                    dux-files-bin, dux-icons, dux-greeter-bin
#
# Usage: ./install-dux.sh [--yes] [--dry-run] [--help]
#   --yes      accept every default without asking
#   --dry-run  print the commands instead of running them

set -euo pipefail

# ---------------------------------------------------------------- ui ----
if [[ -t 1 ]]; then
  B=$'\e[1m'; DIM=$'\e[2m'; R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; C=$'\e[36m'; N=$'\e[0m'
else
  B= DIM= R= G= Y= C= N=
fi
info()  { printf '%s::%s %s\n' "$C$B" "$N" "$*"; }
ok()    { printf '%s ✓%s %s\n' "$G" "$N" "$*"; }
warn()  { printf '%s !%s %s\n' "$Y" "$N" "$*" >&2; }
die()   { printf '%s ✗%s %s\n' "$R" "$N" "$*" >&2; exit 1; }
step()  { printf '\n%s==> %s%s\n' "$B" "$*" "$N"; }

ASSUME_YES=0
DRY_RUN=0
for a in "$@"; do
  case $a in
    -y|--yes) ASSUME_YES=1 ;;
    -n|--dry-run) DRY_RUN=1 ;;
    -h|--help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option: $a (try --help)" ;;
  esac
done

# ask "question" [Y|N]  -> returns 0 for yes
ask() {
  local q=$1 def=${2:-Y} hint reply
  [[ $def == Y ]] && hint="[Y/n]" || hint="[y/N]"
  if (( ASSUME_YES )); then
    printf '%s?%s %s %s %s\n' "$Y" "$N" "$q" "$hint" "${DIM}(auto: $def)$N"
    [[ $def == Y ]]; return
  fi
  while true; do
    read -rp "$Y?$N $q $hint " reply </dev/tty || reply=
    reply=${reply:-$def}
    case ${reply,,} in
      y|yes) return 0 ;;
      n|no)  return 1 ;;
    esac
  done
}

run() {
  printf '%s  $ %s%s\n' "$DIM" "$*" "$N"
  (( DRY_RUN )) && return 0
  "$@"
}

# ------------------------------------------------------------ checks ----
[[ -r /etc/arch-release ]] || command -v pacman >/dev/null || die "This installer is for Arch Linux (pacman not found)."
[[ $EUID -ne 0 ]] || die "Run this as your normal user, not root. It uses sudo when needed."
command -v sudo >/dev/null || die "sudo is required."

installed() { pacman -Qq "$1" &>/dev/null; }

user_unit_exists() {
  systemctl --user cat "$1" &>/dev/null && return 0
  local d
  for d in /usr/lib/systemd/user /etc/systemd/user "$HOME/.config/systemd/user"; do
    [[ -e $d/$1 ]] && return 0
  done
  return 1
}

cat <<EOF

${B}Dux Shell installer${N} ${DIM}(Arch Linux · niri)${N}
Installs packaged builds instead of the -git builds the upstream installer uses:
  ${B}repos${N}  dux-shell, dux-gop
  ${B}AUR${N}    dux-qt-base-bin (when dux-shell needs it), dux-search-bin,
         dux-calendar-bin, dux-files-bin, dux-icons, dux-greeter-bin
EOF
(( DRY_RUN )) && warn "Dry run: nothing will be changed."
echo
ask "Continue?" Y || exit 0

# Ask for sudo once, and keep it alive while the script runs.
CLEANUP=()
cleanup() { local c; for c in "${CLEANUP[@]}"; do eval "$c"; done; }
trap cleanup EXIT
if (( ! DRY_RUN )); then
  sudo -v || die "sudo authentication failed."
  while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done 2>/dev/null &
  CLEANUP+=("kill $! 2>/dev/null || true")
fi

# ------------------------------------------------------- choose parts ----
step "Choose what to install"

WANT_NIRI=0; WANT_SEARCH=0; WANT_CAL=0; WANT_FILES=0; WANT_GREETER=0; WANT_ICONS=0
ask "niri and its companions (xwayland-satellite, portals)?" Y && WANT_NIRI=1
info "dux-shell and dux-gop are always installed, and dux-qt-base-bin when dux-shell needs it."
ask "dux-search-bin   — file search behind the launcher (dsearch)?" Y && WANT_SEARCH=1
ask "dux-calendar-bin — calendar app (dcal)?" Y && WANT_CAL=1
ask "dux-files-bin    — file manager and portal file chooser (dfiles)?" Y && WANT_FILES=1
ask "dux-icons        — icon theme painted from your wallpaper colors?" Y && WANT_ICONS=1
ask "dux-greeter-bin  — greetd login screen (dms-greeter)?" Y && WANT_GREETER=1

# ---------------------------------------------------- check the repos ---
step "Checking the repos"

# Refresh a throwaway copy of the sync databases (like checkupdates does), so we
# see what the upgrade will bring without a partial -Sy on the real ones.
FRESH_DB=/var/lib/pacman
if (( ! DRY_RUN )); then
  tmpdb=$(mktemp -d)
  CLEANUP+=("sudo rm -rf '$tmpdb'")
  mkdir -p "$tmpdb/sync"
  ln -s /var/lib/pacman/local "$tmpdb/local"
  cp /var/lib/pacman/sync/*.db "$tmpdb/sync/" 2>/dev/null || true
  if sudo pacman -Sy --dbpath "$tmpdb" --logfile /dev/null >/dev/null; then
    FRESH_DB=$tmpdb
  else
    warn "Couldn't refresh a copy of the package databases; using the current ones."
  fi
fi
repo_si()  { LC_ALL=C pacman -Si --dbpath "$FRESH_DB" "$1" 2>/dev/null; }
in_repos() { repo_si "$1" >/dev/null; }

REPO_PKGS=()   # installed together with the system upgrade
AUR_WANTED=()
if (( WANT_NIRI )); then
  REPO_PKGS+=(niri xwayland-satellite xdg-desktop-portal-gnome xdg-desktop-portal-gtk)
fi
(( WANT_GREETER )) && REPO_PKGS+=(greetd)

in_repos dux-shell || die "dux-shell isn't in your enabled repos. Is [extra] enabled in /etc/pacman.conf?"

if in_repos dux-gop; then
  REPO_PKGS+=(dux-gop)
elif in_repos dgop; then
  info "dux-gop is packaged as 'dgop' in your repos; using that."
  REPO_PKGS+=(dgop)
else
  warn "Neither dux-gop nor dgop is in your repos. Skipping it."
fi

# Dux Shell 2.2 replaces quickshell with dux-qt-base.
SHELL_INFO=$(repo_si dux-shell)
SHELL_VER=$(awk -F': *' '/^Version/ {print $2; exit}' <<<"$SHELL_INFO")
SHELL_DEPS=$(awk '/^Depends On/ {f=1; sub(/^[^:]*: */, ""); print; next}
                  f && /^ / {print; next} {f=0}' <<<"$SHELL_INFO")
QTBASE=0          # dux-qt-base gets installed
QTBASE_REQUIRED=0 # dux-shell can't run without it
QTBASE_PKG=""   # where it comes from
if grep -qw 'dux-qt-base' <<<"$SHELL_DEPS" || { [[ -n $SHELL_VER ]] && (( $(vercmp "$SHELL_VER" 2.2) >= 0 )); }; then
  QTBASE=1; QTBASE_REQUIRED=1
  info "dux-shell ${SHELL_VER:-?} runs on dux-qt-base instead of quickshell."
elif (( DRY_RUN )) && [[ -z $SHELL_VER ]]; then
  info "Dry run: assuming dux-shell runs on dux-qt-base (2.2 or later)."
  QTBASE=1; QTBASE_REQUIRED=1
else
  info "dux-shell ${SHELL_VER:-?} still runs on quickshell; 2.2 moves it to dux-qt-base."
  if ask "Install dux-qt-base-bin now as well, ready for 2.2?" N; then QTBASE=1; fi
fi
if (( QTBASE )); then
  if in_repos dux-qt-base; then
    QTBASE_PKG=dux-qt-base; REPO_PKGS+=(dux-qt-base)
  else
    QTBASE_PKG=dux-qt-base-bin; AUR_WANTED+=(dux-qt-base-bin)
  fi
fi

(( WANT_SEARCH ))  && AUR_WANTED+=(dux-search-bin)
(( WANT_CAL ))     && AUR_WANTED+=(dux-calendar-bin)
(( WANT_FILES ))   && AUR_WANTED+=(dux-files-bin)
(( WANT_ICONS ))   && AUR_WANTED+=(dux-icons)
(( WANT_GREETER )) && AUR_WANTED+=(dux-greeter-bin)
ok "Repos: dux-shell ${SHELL_VER:-} ${REPO_PKGS[*]}"
(( ${#AUR_WANTED[@]} )) && ok "AUR:   ${AUR_WANTED[*]}"

# ------------------------------------------- remove -git leftovers ------
step "Looking for -git builds from the upstream installer"

# -git package -> 1 if this run installs its replacement
declare -A REPLACED_BY_US=(
  [dux-shell-git]=1 [dms-shell-git]=1 [dux-gop-git]=1 [dgop-git]=1
  [dux-search-git]=$WANT_SEARCH [dsearch-git]=$WANT_SEARCH
  [dux-calendar-git]=$WANT_CAL [dux-files-git]=$WANT_FILES
  [dux-icons-git]=$WANT_ICONS [dux-greeter-git]=$WANT_GREETER
  [dux-qt-base-git]=$QTBASE
  [quickshell-git]=$(( !QTBASE ))   # still on quickshell: swap for the repo build
)
FOUND=(); KEPT=()
for p in "${!REPLACED_BY_US[@]}"; do
  installed "$p" || continue
  if (( REPLACED_BY_US[$p] )); then FOUND+=("$p"); else KEPT+=("$p"); fi
done
(( ${#KEPT[@]} )) && info "Keeping ${KEPT[*]}: you didn't choose a replacement for it."

if (( ${#FOUND[@]} )); then
  warn "Found: ${FOUND[*]}"
  info "These conflict with the packages this script installs."
  if ask "Remove them (their dependencies are kept) and replace with the packaged builds?" Y; then
    run sudo pacman -Rdd --noconfirm "${FOUND[@]}"
    ok "Removed ${#FOUND[@]} -git package(s)."
  else
    warn "Keeping them. pacman will stop on the conflict for any package you also install here."
  fi
else
  ok "None to replace."
fi

# ------------------------------------------------------- AUR helper -----
AUR=""
NEED_PARU=0
if (( ${#AUR_WANTED[@]} )); then
  step "AUR helper"
  if command -v paru >/dev/null; then AUR=paru
  elif command -v yay >/dev/null; then AUR=yay
  fi

  if [[ -n $AUR ]]; then
    ok "Using $AUR."
  else
    info "No AUR helper found (paru or yay)."
    if ask "Install paru-bin from the AUR?" Y; then
      NEED_PARU=1
      REPO_PKGS+=(git base-devel)
    elif [[ $QTBASE_PKG == dux-qt-base-bin ]]; then
      die "dux-shell needs dux-qt-base, which is only on the AUR. Install paru or yay and run this again."
    else
      warn "Skipping AUR packages: ${AUR_WANTED[*]}"
      AUR_WANTED=()
    fi
  fi
fi

# ---------------------------------------------------- system upgrade ----
step "Upgrading the system and installing repo packages"
info "Arch doesn't support partial upgrades, so the whole system is upgraded here."
[[ $QTBASE_PKG == dux-qt-base-* ]] && info "dux-shell is held back for a moment so dux-qt-base can be installed first."
run sudo pacman -Syu --needed --noconfirm --ignore dux-shell "${REPO_PKGS[@]}"

if (( NEED_PARU )); then
  tmp=$(mktemp -d)
  run git clone --depth 1 https://aur.archlinux.org/paru-bin.git "$tmp/paru-bin"
  if (( DRY_RUN )); then
    printf '%s  $ (cd %s && makepkg -si --noconfirm)%s\n' "$DIM" "$tmp/paru-bin" "$N"
  else
    (cd "$tmp/paru-bin" && makepkg -si --noconfirm)
  fi
  rm -rf "$tmp"
  AUR=paru
  ok "paru installed."
fi

# Check each AUR name; offer the -git build when there is no packaged one.
AUR_PKGS=()
for p in "${AUR_WANTED[@]}"; do
  if (( DRY_RUN )) || "$AUR" -Si --aur "$p" &>/dev/null; then
    AUR_PKGS+=("$p")
    continue
  fi
  warn "$p isn't on the AUR."
  alt=${p%-bin}-git
  if ask "Install $alt (built from git) instead?" N; then
    AUR_PKGS+=("$alt")
    [[ $p == dux-qt-base-bin ]] && QTBASE_PKG=$alt
  elif [[ $p == dux-qt-base-bin ]]; then
    (( QTBASE_REQUIRED )) && die "dux-shell $SHELL_VER can't be installed without dux-qt-base."
    QTBASE=0; QTBASE_PKG=""
  fi
done

# ------------------------------------------------ dux-qt-base, shell ----
if [[ $QTBASE_PKG == dux-qt-base-* ]]; then
  step "Installing $QTBASE_PKG (the runtime dux-shell 2.2 runs on)"
  info "Review the PKGBUILD when $AUR shows it: AUR packages are user-submitted."
  run "$AUR" -S --needed --aur "$QTBASE_PKG"
  ok "$QTBASE_PKG installed."
  AUR_PKGS=("${AUR_PKGS[@]/$QTBASE_PKG}")
fi

step "Installing dux-shell"
run sudo pacman -S --needed --noconfirm dux-shell
ok "dux-shell installed."

# ----------------------------------------------------- AUR packages -----
REST=()
for p in "${AUR_PKGS[@]}"; do [[ -n $p ]] && REST+=("$p"); done
if (( ${#REST[@]} )); then
  step "Installing from the AUR"
  info "Review the PKGBUILDs when $AUR shows them: AUR packages are user-submitted."
  run "$AUR" -S --needed --aur "${REST[@]}"
  ok "Installed: ${REST[*]}"
fi

# --------------------------------------------- quickshell, retired ------
if (( QTBASE_REQUIRED )) && (( ! DRY_RUN )); then
  for q in quickshell quickshell-git; do
    installed "$q" || continue
    req=$(LC_ALL=C pacman -Qi "$q" | awk -F': *' '/^Required By/ {print $2}')
    if [[ $req == None ]]; then
      if ask "Dux Shell no longer uses $q, and nothing else needs it. Remove it?" Y; then
        run sudo pacman -Rns --noconfirm "$q"
      fi
    else
      info "Keeping $q: needed by $req."
    fi
  done
fi

# ------------------------------------------------- start with niri ------
step "Starting Dux Shell with niri"

NIRI_CFG=${XDG_CONFIG_HOME:-$HOME/.config}/niri/config.kdl
ensure_niri_config() {
  [[ -f $NIRI_CFG ]] && return 0
  local def=/usr/share/doc/niri/default-config.kdl
  if [[ -f $def ]]; then
    run mkdir -p "$(dirname "$NIRI_CFG")"
    run cp "$def" "$NIRI_CFG"
    ok "Created $NIRI_CFG from niri's default config."
  else
    warn "No niri config at $NIRI_CFG yet. Start niri once to create it, then run this again."
    return 1
  fi
}
backup_niri_config() {
  [[ -n ${NIRI_BACKED_UP:-} ]] && return
  run cp "$NIRI_CFG" "$NIRI_CFG.bak.$(date +%Y%m%d-%H%M%S)"
  NIRI_BACKED_UP=1
}

if user_unit_exists dms.service; then
  info "Using the dms.service user unit, tied to niri.service."
  run systemctl --user add-wants niri.service dms.service
  ok "Dux Shell will start with niri."
  USE_SPAWN=0
else
  USE_SPAWN=1
fi

if ensure_niri_config; then
  if (( USE_SPAWN )); then
    if grep -qE '^\s*spawn-at-startup\s+"dms"' "$NIRI_CFG"; then
      ok "niri already spawns dms at startup."
    elif ask "Add 'spawn-at-startup \"dms\" \"run\"' to $NIRI_CFG?" Y; then
      backup_niri_config
      if (( DRY_RUN )); then
        printf '%s  $ append spawn-at-startup "dms" "run" to %s%s\n' "$DIM" "$NIRI_CFG" "$N"
      else
        printf '\n// Dux Shell\nspawn-at-startup "dms" "run"\n' >> "$NIRI_CFG"
      fi
      ok "Added to niri config."
    fi
  fi

  # Dux Shell replaces waybar, mako, swaybg, fuzzel and friends.
  CLASH=$(grep -nE '^\s*spawn-at-startup\s+"(waybar|mako|swaync|dunst|swaybg|swayidle|fnott)"' "$NIRI_CFG" || true)
  if [[ -n $CLASH ]]; then
    warn "Your niri config starts programs Dux Shell replaces:"
    sed 's/^/    /' <<<"$CLASH"
    if ask "Comment these lines out?" Y; then
      backup_niri_config
      run sed -i -E 's@^(\s*spawn-at-startup\s+"(waybar|mako|swaync|dunst|swaybg|swayidle|fnott)".*)@// \1@' "$NIRI_CFG"
      ok "Commented out."
    fi
  fi

  if command -v niri >/dev/null && (( ! DRY_RUN )); then
    if niri validate -c "$NIRI_CFG" &>/dev/null; then ok "niri config is valid."
    else warn "niri validate reports a problem in $NIRI_CFG. Run 'niri validate' to see it."
    fi
  fi
fi

# --------------------------------------------- companion services -------
step "Companion services"

enable_user_unit() { # unit, label
  if user_unit_exists "$1"; then
    run systemctl --user enable "$1"
    ok "$2 starts with your session ($1)."
  else
    warn "$1 not found; $2 will start on demand instead."
  fi
}

have() { installed "$1-bin" || installed "$1-git" || (( DRY_RUN && $2 )); }

if have dux-search "$WANT_SEARCH"; then enable_user_unit dsearch.service "dsearch"; fi
if have dux-calendar "$WANT_CAL"; then enable_user_unit dcal.service "Dux Calendar"; fi
if have dux-files "$WANT_FILES"; then
  enable_user_unit dfiles.service "Dux Files"
  if command -v dfiles >/dev/null || (( DRY_RUN )); then
    if ask "Use Dux Files as the portal file chooser (open/save dialogs in other apps)?" N; then
      run dfiles portal install || warn "dfiles portal install failed. You can turn it on later in Dux Files settings."
    fi
  fi
fi

# --------------------------------------------------------- greeter ------
if (( WANT_GREETER )) && { command -v dms-greeter >/dev/null || (( DRY_RUN )); }; then
  step "Login screen (greetd + dms-greeter)"

  DM=""
  if [[ -L /etc/systemd/system/display-manager.service ]]; then
    DM=$(readlink -f /etc/systemd/system/display-manager.service)
    DM=${DM##*/}
  fi
  if [[ -n $DM && $DM != greetd.service ]]; then
    warn "$DM is your current display manager."
    if ask "Disable $DM and use greetd with dms-greeter?" Y; then
      run sudo systemctl disable "$DM"
    else
      warn "Leaving $DM in place; skipping greeter setup."
      WANT_GREETER=0
    fi
  fi

  if (( WANT_GREETER )); then
    if ! run dms-greeter enable; then
      warn "'dms-greeter enable' failed; writing /etc/greetd/config.toml directly."
      [[ -f /etc/greetd/config.toml ]] && run sudo cp /etc/greetd/config.toml "/etc/greetd/config.toml.bak.$(date +%Y%m%d-%H%M%S)"
      if (( DRY_RUN )); then
        printf '%s  $ write /etc/greetd/config.toml (dms-greeter --command niri)%s\n' "$DIM" "$N"
      else
        sudo tee /etc/greetd/config.toml >/dev/null <<'TOML'
[terminal]
vt = 1

[default_session]
user = "greeter"
command = "/usr/bin/dms-greeter --command niri"
TOML
      fi
    fi
    run dms-greeter sync || warn "'dms-greeter sync' failed. Run it after your first Dux Shell login to copy your theme."
    run sudo systemctl enable greetd.service
    ok "greetd will show the Dux login screen at next boot."
  fi
fi

# --------------------------------------------------------- summary ------
step "Done"
cat <<EOF
  ${B}Next:${N}
    • Reboot, or log out and start niri, and Dux Shell comes up with it.
    • Start it by hand inside niri:   ${C}dms run${N}
    • Spotlight from a key binding:   ${C}dms ipc call spotlight toggle${N}
EOF
(( WANT_ICONS )) && echo "    • Turn on the icons in Dux Shell: Settings → Appearance → Icons → ${C}Dux Icons${N}"
(( WANT_GREETER )) && echo "    • After changing your theme, run ${C}dms-greeter sync${N} so the login screen matches."
[[ -n ${NIRI_BACKED_UP:-} ]] && echo "    • Your previous niri config is saved next to it as config.kdl.bak.*"
echo
