#!/usr/bin/env bash
# =====================================================================
#  Dux Shell installer for Arch Linux + niri
#
#  The upstream installer (install.duxlabs.dev) builds the -git
#  packages. This one installs the packaged builds instead:
#    official repos : dux-shell, dux-gop (or dgop), quickshell
#    AUR            : dux-search-bin, dux-calendar-bin, dux-files-bin,
#                     dux-icons, dux-greeter-bin
#  quickshell is the runtime. dux-qt-base-bin is installed only if the
#  repos' dux-shell lists dux-qt-base as a dependency.
#
#  Full-screen installer in Dux's colors; falls back to plain prompts
#  on small terminals or without a TTY.
#
#  Usage:
#    ./install.sh               # TUI installer (default)
#    ./install.sh --no-tui      # plain text prompts
#    ./install.sh --yes         # no prompts, accept defaults
#    ./install.sh --dry-run     # show the plan, change nothing
#
#  Straight from GitHub:
#    curl -fsSL https://raw.githubusercontent.com/Abijspy/dux-modular-shell-installer/main/install.sh | bash
#
#  Options (also preset the TUI choices):
#    --aur-helper=auto|paru|yay|none
#    --terminal=alacritty|kitty|foot|ghostty|wezterm|none
#    --no-overview-blur             # don't blur the wallpaper in niri's overview
#    --no-niri --no-search --no-calendar --no-files --no-icons --no-greeter
# =====================================================================
{ # Everything runs inside this block, so bash reads the whole script before
  # running any of it: safe with curl | bash, even if a command reads stdin.
set -uo pipefail

# ---------- defaults ----------
WANT_NIRI=1 WANT_SEARCH=1 WANT_CAL=1 WANT_FILES=1 WANT_ICONS=1 WANT_GREETER=1
QTBASE_EARLY=0      # off: quickshell is the default runtime for now
RM_QUICKSHELL=1     # remove quickshell once dux-shell no longer needs it
NIRI_AUTOSTART=1 NIRI_CLASH=1 NIRI_TERM=1 NIRI_BLUR=1 FILES_PORTAL=0
TERM_APP=auto       # auto: one you already have, else alacritty (niri's default)
TERMINALS=(alacritty kitty foot ghostty wezterm)
SWITCH_DM=1
AUR_HELPER=auto
ASSUME_YES=0 DRY_RUN=0 NO_TUI=0
REPLACE_GIT=" "     # -git packages to replace (space separated, padded)
REPLACE_SET=0       # REPLACE_GIT was chosen (else: replace all candidates)

SELF="${BASH_SOURCE[0]:-}"
usage() {
    if [[ -f $SELF ]]; then awk 'NR > 2 && /^# =====/ { exit } NR > 2' "$SELF" | sed 's/^# \{0,1\}//'
    else printf '%s\n' "Dux Shell installer for Arch Linux + niri" \
        "Options: --no-tui --yes --dry-run --aur-helper=auto|paru|yay|none" \
        "         --no-niri --no-search --no-calendar --no-files --no-icons --no-greeter"; fi
}
for a in "$@"; do
    case $a in
        -y|--yes) ASSUME_YES=1 ;;
        -n|--dry-run) DRY_RUN=1 ;;
        --no-tui|--plain) NO_TUI=1 ;;
        --aur-helper=*) AUR_HELPER=${a#*=} ;;
        --no-niri) WANT_NIRI=0 ;;
        --no-search) WANT_SEARCH=0 ;;
        --no-calendar) WANT_CAL=0 ;;
        --no-files) WANT_FILES=0 ;;
        --no-icons) WANT_ICONS=0 ;;
        --no-greeter) WANT_GREETER=0 ;;
        --terminal=*) TERM_APP=${a#*=} ;;
        --no-overview-blur) NIRI_BLUR=0 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $a (try --help)" >&2; exit 1 ;;
    esac
done
case $AUR_HELPER in auto|paru|yay|none) ;; *) echo "--aur-helper: auto, paru, yay or none" >&2; exit 1 ;; esac
case $TERM_APP in auto|alacritty|kitty|foot|ghostty|wezterm|none) ;; *) echo "--terminal: alacritty, kitty, foot, ghostty, wezterm or none" >&2; exit 1 ;; esac

UI=plain
INSTALL_STARTED=0
TMP_DIR="$(mktemp -d)"
STATE="$TMP_DIR/state"
WARN_FILE="$TMP_DIR/warnings"; : > "$WARN_FILE"
LOG=/tmp/dux-install.log
{ : > "$LOG"; } 2>/dev/null || LOG="$(mktemp /tmp/dux-install.XXXXXX.log)"
SUDO=(sudo)
R=$'\e[0m'; B=$'\e[1m'; EL=$'\e[K'

# ---------- plain output helpers ----------
if [[ -t 1 ]]; then
    c_blue=$'\e[36m'; c_green=$'\e[32m'; c_yellow=$'\e[33m'; c_red=$'\e[31m'; c_dim=$'\e[2m'; c_off=$'\e[0m'
else c_blue="" c_green="" c_yellow="" c_red="" c_dim="" c_off=""; fi
info() { printf '%s==>%s %s\n' "$c_blue" "$c_off" "$*"; }
ok()   { printf '%s ✓ %s %s\n' "$c_green" "$c_off" "$*"; }
warn() { printf '%s !  %s %s\n' "$c_yellow" "$c_off" "$*"; echo "$*" >> "$WARN_FILE"; }
die()  { [[ $UI == tui ]] && { ui_restore; UI=plain; }; printf '%s ✗  %s %s\n' "$c_red" "$c_off" "$*" >&2; exit 1; }

ask() {  # ask "question" [Y|N] -> 0 for yes (plain mode)
    local q=$1 def=${2:-Y} hint reply
    [[ $def == Y ]] && hint="[Y/n]" || hint="[y/N]"
    if (( ASSUME_YES )); then printf '%s?%s %s %s %s(auto: %s)%s\n' "$c_yellow" "$c_off" "$q" "$hint" "$c_dim" "$def" "$c_off"; [[ $def == Y ]]; return; fi
    while true; do
        read -rp "$c_yellow?$c_off $q $hint " reply </dev/tty || reply=
        reply=${reply:-$def}
        case ${reply,,} in y|yes) return 0 ;; n|no) return 1 ;; esac
    done
}

KEEPALIVE_PID=""
FRESH_TMP=""
cleanup() {
    [[ $UI == tui ]] && ui_restore
    [[ -n $KEEPALIVE_PID ]] && kill "$KEEPALIVE_PID" 2>/dev/null
    [[ -n $FRESH_TMP ]] && sudo -n rm -rf "$FRESH_TMP" 2>/dev/null
    rm -rf "$TMP_DIR"
    true
}
trap cleanup EXIT

# =====================================================================
#  Environment checks and detection (before the UI)
# =====================================================================
command -v pacman >/dev/null || die "This installer is for Arch Linux (pacman not found)."
[[ $EUID -ne 0 ]] || die "Run this as your normal user, not root: AUR packages can't be built as root. It uses sudo when needed."
command -v sudo >/dev/null || die "sudo is required."

DISTRO="$(. /etc/os-release 2>/dev/null; echo "${NAME:-Arch Linux}")"

HAVE_TTY=0
{ : </dev/tty >/dev/tty; } 2>/dev/null && HAVE_TTY=1

installed() { pacman -Qq "$1" &>/dev/null; }

user_unit_exists() {
    systemctl --user cat "$1" &>/dev/null && return 0
    local d
    for d in /usr/lib/systemd/user /etc/systemd/user "$HOME/.config/systemd/user"; do
        [[ -e $d/$1 ]] && return 0
    done
    return 1
}

if (( ! DRY_RUN )); then
    info "Administrator rights are needed to install packages."
    if (( HAVE_TTY )); then sudo -v </dev/tty; else sudo -v; fi || die "sudo authentication failed."
    ( while kill -0 $$ 2>/dev/null; do sudo -n true; sleep 45; done ) 2>/dev/null &
    KEEPALIVE_PID=$!
fi

# Refresh a throwaway copy of the sync databases (like checkupdates does), so we
# see what the upgrade will bring without a partial -Sy on the real ones.
FRESH_DB=/var/lib/pacman
if (( ! DRY_RUN )); then
    info "Checking the repos and the AUR…"
    FRESH_TMP=$(mktemp -d)
    mkdir -p "$FRESH_TMP/sync"
    ln -s /var/lib/pacman/local "$FRESH_TMP/local"
    cp /var/lib/pacman/sync/*.db "$FRESH_TMP/sync/" 2>/dev/null || true
    if sudo pacman -Sy --dbpath "$FRESH_TMP" --logfile /dev/null >/dev/null 2>&1; then FRESH_DB=$FRESH_TMP
    else warn "Couldn't refresh a copy of the package databases; using the current ones."; fi
fi
repo_si()  { LC_ALL=C pacman -Si --dbpath "$FRESH_DB" "$1" 2>/dev/null; }
in_repos() { repo_si "$1" >/dev/null; }

in_repos dux-shell || die "dux-shell isn't in your enabled repos. Is [extra] enabled in /etc/pacman.conf?"

GOP_PKG=""
if in_repos dux-gop; then GOP_PKG=dux-gop
elif in_repos dgop; then GOP_PKG=dgop
else warn "Neither dux-gop nor dgop is in your repos; skipping it."; fi

# quickshell is the runtime. Only if the repos' dux-shell itself depends on
# dux-qt-base is dux-qt-base installed, since pacman would fail otherwise.
SHELL_INFO=$(repo_si dux-shell)
SHELL_VER=$(awk -F': *' '/^Version/ {print $2; exit}' <<<"$SHELL_INFO")
SHELL_DEPS=$(awk '/^Depends On/ {f=1; sub(/^[^:]*: */, ""); print; next}
                  f && /^ / {print; next} {f=0}' <<<"$SHELL_INFO")
QTBASE_REQUIRED=0
if grep -qw 'dux-qt-base' <<<"$SHELL_DEPS"; then
    QTBASE_REQUIRED=1
fi
QTBASE_IN_REPOS=0; in_repos dux-qt-base && QTBASE_IN_REPOS=1
QS_IN_REPOS=0; in_repos quickshell && QS_IN_REPOS=1

# Which AUR packages exist: one query to the AUR's RPC. Unknown = assume yes.
AUR_NAMES=(dux-qt-base-bin dux-qt-base-git dux-search-bin dux-calendar-bin dux-files-bin dux-icons dux-greeter-bin)
AUR_FOUND=""
AUR_KNOWN=0
if command -v curl >/dev/null; then
    q=""; for p in "${AUR_NAMES[@]}"; do q+="&arg[]=$p"; done
    if r=$(curl -gfsS --max-time 10 "https://aur.archlinux.org/rpc/v5/info?${q#&}" 2>/dev/null); then
        AUR_KNOWN=1
        AUR_FOUND=" $(grep -o '"Name":"[^"]*"' <<<"$r" | cut -d'"' -f4 | tr '\n' ' ')"
    fi
fi
on_aur() { (( ! AUR_KNOWN )) || [[ $AUR_FOUND == *" $1 "* ]]; }

QTBASE_AUR_PKG=dux-qt-base-bin
if ! on_aur dux-qt-base-bin && on_aur dux-qt-base-git; then QTBASE_AUR_PKG=dux-qt-base-git; fi
if (( QTBASE_REQUIRED && ! QTBASE_IN_REPOS )) && ! on_aur "$QTBASE_AUR_PKG"; then
    die "dux-shell $SHELL_VER needs dux-qt-base, which is neither in your repos nor on the AUR."
fi

for p in search:dux-search-bin cal:dux-calendar-bin files:dux-files-bin icons:dux-icons greeter:dux-greeter-bin; do
    on_aur "${p#*:}" && continue
    case ${p%%:*} in search) WANT_SEARCH=0 ;; cal) WANT_CAL=0 ;; files) WANT_FILES=0 ;; icons) WANT_ICONS=0 ;; greeter) WANT_GREETER=0 ;; esac
done

# Terminal: keep one you have, else niri's default (alacritty).
TERM_HAVE=""
for t in "${TERMINALS[@]}"; do installed "$t" && TERM_HAVE+="$t "; done
if [[ $TERM_APP == auto ]]; then TERM_APP=${TERM_HAVE%% *}; [[ -n $TERM_APP ]] || TERM_APP=alacritty; fi
term_label() { case $1 in alacritty) echo Alacritty ;; kitty) echo Kitty ;; foot) echo Foot ;; ghostty) echo Ghostty ;; wezterm) echo WezTerm ;; *) echo none ;; esac; }
term_has() { [[ " $TERM_HAVE" == *" $1 "* ]]; }

EXISTING_HELPER=""
command -v paru >/dev/null && EXISTING_HELPER=paru
[[ -z $EXISTING_HELPER ]] && command -v yay >/dev/null && EXISTING_HELPER=yay

# -git builds the upstream installer leaves: package:component it belongs to
GIT_TABLE=(dux-shell-git:shell dms-shell-git:shell dux-gop-git:shell dgop-git:shell
           dux-search-git:search dsearch-git:search dux-calendar-git:cal dux-files-git:files
           dux-icons-git:icons dux-greeter-git:greeter dux-qt-base-git:qtbase quickshell-git:quickshell)
GIT_FOUND=()
for e in "${GIT_TABLE[@]}"; do installed "${e%%:*}" && GIT_FOUND+=("$e"); done

QUICKSHELL_INSTALLED=0
{ installed quickshell || installed quickshell-git; } && QUICKSHELL_INSTALLED=1

CURRENT_DM=""
if [[ -L /etc/systemd/system/display-manager.service ]]; then
    CURRENT_DM=$(readlink -f /etc/systemd/system/display-manager.service); CURRENT_DM=${CURRENT_DM##*/}
    CURRENT_DM=${CURRENT_DM%.service}
    [[ $CURRENT_DM == greetd ]] && CURRENT_DM=""
fi

NIRI_CFG=${XDG_CONFIG_HOME:-$HOME/.config}/niri/config.kdl
CLASH_RE='\s*spawn-at-startup\s+"(waybar|mako|swaync|dunst|swaybg|swayidle|fnott)"'
CLASH_LINES=""
[[ -f $NIRI_CFG ]] && CLASH_LINES=$(grep -E "^$CLASH_RE" "$NIRI_CFG" | sed -E 's/[^"]*"([^"]+)".*/\1/' | sort -u | tr '\n' ' ')
CLASH_LINES=${CLASH_LINES% }
[[ -n $CLASH_LINES ]] || NIRI_CLASH=0
TERM_KEY_RE='^\s*Mod\+(T|Return)\b[^{]*\{\s*spawn\s+"(alacritty|kitty|foot|ghostty|wezterm)"'
TERM_KEY=""
[[ -f $NIRI_CFG ]] && TERM_KEY=$(grep -oE "$TERM_KEY_RE" "$NIRI_CFG" | head -n1 | grep -oE 'Mod\+(T|Return)')
[[ -f $NIRI_CFG ]] || TERM_KEY="Mod+T"   # niri's default config, copied in at install

# ---------- derived choices ----------
qtbase_needed() { (( QTBASE_REQUIRED )); }
qtbase_on()     { (( QTBASE_REQUIRED || QTBASE_EARLY )); }
qtbase_pkg()    { if (( QTBASE_IN_REPOS )); then echo dux-qt-base; else echo "$QTBASE_AUR_PKG"; fi; }
qtbase_aur()    { qtbase_on && (( ! QTBASE_IN_REPOS )); }

want_of() {  # want_of COMPONENT -> 0 if this run installs its replacement
    case $1 in
        shell) return 0 ;;
        search) (( WANT_SEARCH )) ;; cal) (( WANT_CAL )) ;; files) (( WANT_FILES )) ;;
        icons) (( WANT_ICONS )) ;; greeter) (( WANT_GREETER )) ;;
        qtbase) qtbase_on ;;
        quickshell) ! qtbase_needed ;;   # still on quickshell: swap for the repo build
        *) return 1 ;;
    esac
}

git_candidates() {
    local e; for e in "${GIT_FOUND[@]}"; do want_of "${e#*:}" && echo "${e%%:*}"; done; true
}
git_to_remove() {
    local p; for p in $(git_candidates); do
        if (( REPLACE_SET )); then [[ $REPLACE_GIT == *" $p "* ]] && echo "$p"; else echo "$p"; fi
    done; true
}

aur_list() {  # AUR packages for the current choices (dux-qt-base excluded)
    (( WANT_SEARCH ))  && echo dux-search-bin
    (( WANT_CAL ))     && echo dux-calendar-bin
    (( WANT_FILES ))   && echo dux-files-bin
    (( WANT_ICONS ))   && echo dux-icons
    (( WANT_GREETER )) && echo dux-greeter-bin
    true
}
needs_helper() { [[ -n $(aur_list) ]] || qtbase_aur; }
helper_choice() {
    if [[ $AUR_HELPER != auto ]]; then echo "$AUR_HELPER"
    elif [[ -n $EXISTING_HELPER ]]; then echo "$EXISTING_HELPER"
    else echo paru; fi
}
have_aur() { [[ $AUR_HELPER != none ]]; }

repo_list() {
    if (( WANT_NIRI )); then echo niri xwayland-satellite xdg-desktop-portal-gnome xdg-desktop-portal-gtk; fi
    [[ -n $GOP_PKG ]] && echo "$GOP_PKG"
    (( WANT_GREETER )) && have_aur && echo greetd
    qtbase_on && (( QTBASE_IN_REPOS )) && echo dux-qt-base
    ! qtbase_needed && (( QS_IN_REPOS )) && echo quickshell
    [[ $TERM_APP != none ]] && echo "$TERM_APP"
    have_aur && [[ $AUR_HELPER != "$EXISTING_HELPER" ]] && echo git base-devel
    true
}

# =====================================================================
#  Dux theme (Material 3 dark, from Dux Labs' colors)
# =====================================================================
#            role        hex     console slot
THEME=(      surface    101418  0
             error      ffb4ab  1
             tertiary   a8d5b9  2
             primary    9ccbfb  3
             dim        8d9199  4
             secondary  bdc7dc  5
             outline    353a42  6
             text       e0e2e8  7 )

IS_CONSOLE=0
[[ ${TERM:-} == linux ]] && IS_CONSOLE=1

declare -A HEX SLOT
for ((i = 0; i < ${#THEME[@]}; i += 3)); do
    HEX[${THEME[i]}]=${THEME[i+1]}; SLOT[${THEME[i]}]=${THEME[i+2]}
done

fg() { if [[ $IS_CONSOLE -eq 1 ]]; then printf '\e[3%dm' "${SLOT[$1]}"
       else local h=${HEX[$1]}; printf '\e[38;2;%d;%d;%dm' "0x${h:0:2}" "0x${h:2:2}" "0x${h:4:2}"; fi; }
bg() { if [[ $IS_CONSOLE -eq 1 ]]; then printf '\e[4%dm' "${SLOT[$1]}"
       else local h=${HEX[$1]}; printf '\e[48;2;%d;%d;%dm' "0x${h:0:2}" "0x${h:2:2}" "0x${h:4:2}"; fi; }

setup_theme() {
    P="$(fg primary)"; S="$(fg secondary)"; T="$(fg tertiary)"; E="$(fg error)"
    D="$(fg dim)"; O="$(fg outline)"; X="$(fg text)"
    BP="$(bg primary)"; BS="$(bg secondary)"; BO="$(bg outline)"; ON="$(fg surface)"

    if [[ $IS_CONSOLE -eq 1 ]]; then
        # The kernel console's font only has CP437-style glyphs.
        SYM_DONE="√"; SYM_CUR="►"; SYM_TODO="·"; SYM_BUL="•"; SYM_FAIL="x"
        SYM_ARROW="»"; SYM_LOGO=""; SYM_ON="■"; SYM_OFF="·"
        BX=(┌ ┐ └ ┘ ─ │); SPIN=('|' '/' '-' '\'); BAR_ON="█"; BAR_OFF="░"
        local i role
        for role in surface error tertiary primary dim secondary outline text; do
            i=${SLOT[$role]}
            printf '\e]P%X%s\e]P%X%s' "$i" "${HEX[$role]}" "$((i + 8))" "${HEX[$role]}" >/dev/tty
        done
    else
        SYM_DONE="✓"; SYM_CUR="●"; SYM_TODO="○"; SYM_BUL="•"; SYM_FAIL="✗"
        SYM_ARROW="›"; SYM_LOGO="◆ "; SYM_ON="◉"; SYM_OFF="○"
        BX=(╭ ╮ ╰ ╯ ─ │); SPIN=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏); BAR_ON="━"; BAR_OFF="━"
        # Ask xterm-compatible terminals to use Dux's surface/text colors.
        printf '\e]11;#%s\a\e]10;#%s\a' "${HEX[surface]}" "${HEX[text]}" >/dev/tty
    fi
}

ui_restore() {
    printf '\e[0m\e[?25h' >/dev/tty 2>/dev/null || true
    if [[ $IS_CONSOLE -eq 1 ]]; then printf '\e]R' >/dev/tty 2>/dev/null || true
    else printf '\e]110\a\e]111\a' >/dev/tty 2>/dev/null || true; fi
    printf '\e[H\e[2J' >/dev/tty 2>/dev/null || true
    stty echo icanon </dev/tty 2>/dev/null || true
}

# ---------- drawing primitives ----------
COLS=80; ROWS=24
out()  { printf '%s' "$*" >/dev/tty; }
at()   { printf '\e[%d;%dH' "$1" "$2" >/dev/tty; }
cls()  { printf '\e[0m\e[H\e[2J' >/dev/tty; }
vlen() { local s; s="$(printf '%s' "$1" | sed 's/\x1b\[[0-9;]*m//g')"; echo "${#s}"; }
rep()  { local s="" i; for ((i = 0; i < $2; i++)); do s+="$1"; done; printf '%s' "$s"; }
pill() { printf '%s%s%s %s %s' "$2" "${3:-$ON}" "$B" "$1" "$R"; }   # pill TEXT BG_ESC [FG_ESC]

STEPS=(Welcome Packages AUR niri Review Install)

header() {  # header CURRENT_STEP_NAME
    local cur="$1" line="" name state seen=0
    at 2 3; out "${P}${B}${SYM_LOGO}dux${R} ${S}${B}shell${R}"
    local right="installer · ${DISTRO} · niri"
    (( ${#right} > COLS / 2 )) && right="${right:0:$(( COLS / 2 - 3 ))}..."
    at 2 $(( COLS - ${#right} - 2 )); out "${D}${right}${R}"
    at 3 3; out "${O}$(rep "─" $(( COLS - 4 )))${R}"
    for name in "${STEPS[@]}"; do
        if [[ $name == "$cur" ]]; then state=cur; seen=1
        elif [[ $seen -eq 0 ]]; then state="done"   # also: every step when $cur isn't one
        else state=todo; fi
        case $state in
            done) line+="${T}${SYM_DONE}${R} ${D}${name}${R}  " ;;
            cur)  line+="${P}${SYM_CUR}${R} ${X}${B}${name}${R}  " ;;
            todo) line+="${O}${SYM_TODO}${R} ${D}${name}${R}  " ;;
        esac
    done
    at 4 3; out "$line"
}

footer() {  # footer "key" "label" ["key" "label" ...]
    local line=""
    while (( $# )); do line+="${P}${B}$1${R} ${D}$2${R}    "; shift 2; done
    out $'\e7'; at "$ROWS" 3; out "${line}${EL}"; out $'\e8'
}

screen() {  # screen STEP "Title" "Subtitle"
    cls; header "$1"
    at 6 3; out "${X}${B}$2${R}"
    [[ -n ${3:-} ]] && { at 7 3; out "${D}$3${R}"; }
    at 9 1
}

card() {  # card ROW "line" "line" ...
    local row=$1; shift
    local w=$(( COLS - 6 )) l pad
    at "$row" 3; out "${O}${BX[0]}$(rep "${BX[4]}" $(( w - 2 )))${BX[1]}${R}"
    for l in "$@"; do
        row=$((row + 1)); pad=$(( w - 4 - $(vlen "$l") )); (( pad < 0 )) && pad=0
        at "$row" 3; out "${O}${BX[5]}${R} ${l}$(rep " " "$pad") ${O}${BX[5]}${R}"
    done
    row=$((row + 1))
    at "$row" 3; out "${O}${BX[2]}$(rep "${BX[4]}" $(( w - 2 )))${BX[3]}${R}"
}

err_line() { at 8 3; out "${E}${SYM_FAIL} $1${R}${EL}"; }

# ---------- keyboard input ----------
read_key() {
    local k r1="" r2="" r3=""
    IFS= read -rsn1 k </dev/tty || { echo esc; return; }
    case $k in
        $'\e')
            IFS= read -rsn1 -t 0.05 r1 </dev/tty || { echo esc; return; }
            if [[ $r1 == "[" || $r1 == "O" ]]; then
                IFS= read -rsn1 -t 0.05 r2 </dev/tty || true
                case $r2 in
                    A) echo up ;; B) echo down ;; C) echo right ;; D) echo left ;;
                    H) echo home ;; F) echo end ;;
                    [0-9])
                        IFS= read -rsn1 -t 0.05 r3 </dev/tty || true
                        case "$r2$r3" in
                            1~|7~) echo home ;; 4~|8~) echo end ;; 3~) echo delete ;;
                            *) while IFS= read -rsn1 -t 0.01 _ </dev/tty; do :; done; echo other ;;
                        esac ;;
                    *) echo other ;;
                esac
            else echo other; fi ;;
        "")              echo enter ;;
        " ")             echo space ;;
        $'\t')           echo tab ;;
        $'\x7f'|$'\b')   echo backspace ;;
        *)               printf 'char:%s\n' "$k" ;;
    esac
}

cancelled() {
    ui_restore; UI=plain
    echo "Installer cancelled. Nothing was changed."
    exit 0
}

hide_cursor() { printf '\e[?25l' >/dev/tty; }
show_cursor() { printf '\e[?25h' >/dev/tty; }

BKSP_KEY="⌫"
nav_footer() { footer "↑↓" "move" "$@" "$BKSP_KEY" "back" "esc" "quit"; }

press_continue() {  # press_continue ROW [label] [allow_back=1]
    local allow_back=${3:-1}
    at "$1" 3; out "$(pill "${2:-Continue}" "$BP")"
    if [[ $INSTALL_STARTED -eq 1 ]]; then footer "enter" "continue"
    elif [[ $allow_back -eq 1 ]]; then footer "enter" "continue" "$BKSP_KEY" "back" "esc" "quit"
    else footer "enter" "continue" "esc" "quit"; fi
    hide_cursor
    while true; do
        case "$(read_key)" in
            enter) show_cursor; return 0 ;;
            esc)   show_cursor; [[ $INSTALL_STARTED -eq 0 ]] && cancelled; return 0 ;;
            backspace|left) [[ $INSTALL_STARTED -eq 0 && $allow_back -eq 1 ]] && { show_cursor; return 2; } ;;
        esac
    done
}

# ---------- list widgets ----------
# Items are "name|description|value[|1 = greyed out]". The choice is left in ANSWER.
ANSWER=""
fit() {
    local t=$1 m=$2
    (( ${#t} <= m )) && { printf '%s' "$t"; return; }
    if [[ $IS_CONSOLE -eq 1 ]]; then printf '%s..' "${t:0:m-2}"; else printf '%s…' "${t:0:m-1}"; fi
}

_items_parse() {
    _NAME=(); _DESC=(); _VAL=(); _OFF=(); _W=0
    local it n d v x
    for it in "$@"; do
        IFS='|' read -r n d v x <<< "$it"
        _NAME+=("$n"); _DESC+=("$d"); _VAL+=("$v"); _OFF+=("${x:-0}")
        (( ${#n} > _W )) && _W=${#n}
    done
    local i max=$(( COLS - 4 - 4 - _W - 2 - 1 ))
    for i in "${!_DESC[@]}"; do _DESC[i]="$(fit "${_DESC[i]}" "$max")"; done
}

menu() {  # menu ROW CURRENT_VALUE item...
    local row=$1 cur=$2; shift 2
    _items_parse "$@"
    local n=${#_VAL[@]} i sel=0 k line
    for i in "${!_VAL[@]}"; do [[ ${_VAL[i]} == "$cur" ]] && sel=$i; done
    hide_cursor
    while true; do
        for i in "${!_VAL[@]}"; do
            if (( _OFF[i] )); then
                line="$( (( i == sel )) && printf '%s' "${P}${SYM_ARROW}${R}" || printf ' ')"
                line+=" ${O}$(printf "%-${_W}s" "${_NAME[i]}")  ${_DESC[i]}${R}"
            elif (( i == sel )); then
                line="${P}${B}${SYM_ARROW}${R} ${P}${B}$(printf "%-${_W}s" "${_NAME[i]}")${R}  ${X}${_DESC[i]}${R}"
            else
                line="  ${X}$(printf "%-${_W}s" "${_NAME[i]}")${R}  ${D}${_DESC[i]}${R}"
            fi
            at $(( row + i )) 3; out "${line}${EL}"
        done
        k="$(read_key)"
        case $k in
            up)    sel=$(( (sel - 1 + n) % n )) ;;
            down|tab) sel=$(( (sel + 1) % n )) ;;
            home)  sel=0 ;;
            end)   sel=$(( n - 1 )) ;;
            enter|right)
                if (( _OFF[sel] )); then err_line "${_NAME[sel]}: ${_DESC[sel]}"; continue; fi
                at 8 3; out "$EL"
                ANSWER=${_VAL[sel]}; show_cursor; return 0 ;;
            backspace|left) [[ $INSTALL_STARTED -eq 0 ]] && { show_cursor; return 2; } ;;
            esc)   show_cursor; [[ $INSTALL_STARTED -eq 1 ]] && return 1; cancelled ;;
        esac
    done
}

checklist() {  # checklist ROW "ticked values" item...  -> ANSWER = ticked values
    local row=$1 ticked=" $2 "; shift 2
    _items_parse "$@"
    local n=${#_VAL[@]} i sel=0 k line box on=()
    for i in "${!_VAL[@]}"; do [[ $ticked == *" ${_VAL[i]} "* && ${_OFF[i]} -eq 0 ]] && on[i]=1 || on[i]=0; done
    local note_row=$(( row + n + 1 ))
    hide_cursor
    while true; do
        for i in "${!_VAL[@]}"; do
            if (( on[i] )); then box="${S}${B}${SYM_ON}${R}"; else box="${O}${SYM_OFF}${R}"; fi
            if (( _OFF[i] )); then
                line="$( (( i == sel )) && printf '%s' "${P}${SYM_ARROW}${R}" || printf ' ')"
                line+=" ${O}${SYM_OFF}${R} ${O}$(printf "%-${_W}s" "${_NAME[i]}")  ${_DESC[i]}${R}"
            elif (( i == sel )); then
                line="${P}${B}${SYM_ARROW}${R} ${box} ${P}${B}$(printf "%-${_W}s" "${_NAME[i]}")${R}  ${X}${_DESC[i]}${R}"
            elif (( on[i] )); then
                line="  ${box} ${S}$(printf "%-${_W}s" "${_NAME[i]}")${R}  ${D}${_DESC[i]}${R}"
            else
                line="  ${box} ${X}$(printf "%-${_W}s" "${_NAME[i]}")${R}  ${D}${_DESC[i]}${R}"
            fi
            at $(( row + i )) 3; out "${line}${EL}"
        done
        k="$(read_key)"
        case $k in
            up)    sel=$(( (sel - 1 + n) % n )) ;;
            down|tab) sel=$(( (sel + 1) % n )) ;;
            home)  sel=0 ;;
            end)   sel=$(( n - 1 )) ;;
            space|char:x)
                if (( _OFF[sel] )); then at "$note_row" 3; out "${E}${SYM_FAIL} ${_NAME[sel]}: ${_DESC[sel]}${R}${EL}"
                else on[sel]=$(( 1 - on[sel] )); fi ;;
            enter|right)
                ANSWER=""
                for i in "${!_VAL[@]}"; do (( on[i] )) && ANSWER+="${_VAL[i]} "; done
                ANSWER=${ANSWER% }
                show_cursor; return 0 ;;
            backspace|left) show_cursor; return 2 ;;
            esc)   show_cursor; cancelled ;;
        esac
    done
}

init_ui() {
    [[ $ASSUME_YES -eq 1 || $NO_TUI -eq 1 || $HAVE_TTY -eq 0 ]] && return 0
    read -r ROWS COLS < <(stty size </dev/tty 2>/dev/null || echo "24 80")
    if (( ROWS < 24 || COLS < 76 )); then
        warn "Terminal is ${COLS}x${ROWS}; the installer UI needs at least 76x24, so using plain prompts."
        return 0
    fi
    (( COLS > 100 )) && COLS=100
    if locale -a 2>/dev/null | grep -qi '^c\.utf-\?8$'; then export LC_ALL=C.UTF-8; fi
    UI=tui
    setup_theme
    [[ $IS_CONSOLE -eq 1 ]] && BKSP_KEY="bksp"
}

# =====================================================================
#  TUI pages: return 0 = next, 2 = back, 3 = not shown, 4 = restart
# =====================================================================
yes_chip() { if (( $1 )); then printf '%s' "${T}${SYM_DONE} on${R}"; else printf '%s' "${D}${SYM_TODO} off${R}"; fi; }
aur_off()  { on_aur "$1" && echo 0 || echo 1; }
aur_desc() { if on_aur "$1"; then echo "$2"; else echo "$1 isn't on the AUR"; fi; }

p_welcome() {
    screen "Welcome" "" ""
    at 7 5; out "${P}${B}█▀▄ █ █ ▀▄▀${R}"
    at 8 5; out "${P}${B}█▄▀ █▄█ █ █${R}  ${S}${B}shell${R}"
    at 10 5; out "${X}Dux Shell on niri, from packaged builds instead of git.${R}"
    local rt
    if qtbase_needed; then rt="dux-qt-base ${D}($(qtbase_pkg))${R}"; else rt="quickshell ${D}(from the repos)${R}"; fi
    card 12 \
        "${P}${SYM_BUL}${R} ${X}Dux Shell${R}   ${D}dux-shell ${SHELL_VER:-?} and ${GOP_PKG:-dux-gop}, from the repos${R}" \
        "${P}${SYM_BUL}${R} ${X}Runtime${R}     ${X}${rt}${R}" \
        "${P}${SYM_BUL}${R} ${X}Dux apps${R}    ${D}search, calendar, files, icons, greeter (AUR)${R}" \
        "${P}${SYM_BUL}${R} ${X}niri${R}        ${D}starts Dux Shell, turns off what it replaces${R}"
    local dm helper
    [[ -n $CURRENT_DM ]] && dm="$(pill "$CURRENT_DM" "$BO" "$X")" || dm="$(pill "no login manager" "$BO" "$X")"
    [[ -n $EXISTING_HELPER ]] && helper="$(pill "$EXISTING_HELPER" "$BO" "$X")" || helper="$(pill "no AUR helper" "$BO" "$X")"
    at 19 5; out "${D}Detected${R}  $(pill "$DISTRO" "$BP") ${dm} ${helper}"
    (( ${#GIT_FOUND[@]} )) && { at 20 5; out "${P}${#GIT_FOUND[@]} -git build(s)${R} ${D}from the upstream installer found; you pick what to replace.${R}"; }
    at 21 5; out "${D}Nothing changes until you confirm the review.${R}"
    press_continue 22 "Get started" 0
}

p_packages() {
    local opts=() ticked=""
    opts+=("niri|compositor, xwayland-satellite and portals|niri")
    opts+=("Dux Search|$(aur_desc dux-search-bin "dux-search-bin · file results in the launcher")|search|$(aur_off dux-search-bin)")
    opts+=("Dux Calendar|$(aur_desc dux-calendar-bin "dux-calendar-bin · local, Google, CalDAV")|cal|$(aur_off dux-calendar-bin)")
    opts+=("Dux Files|$(aur_desc dux-files-bin "dux-files-bin · file manager, file chooser")|files|$(aur_off dux-files-bin)")
    opts+=("Dux Icons|$(aur_desc dux-icons "dux-icons · icon theme in your colors")|icons|$(aur_off dux-icons)")
    opts+=("Dux Greeter|$(aur_desc dux-greeter-bin "dux-greeter-bin · login screen with greetd")|greeter|$(aur_off dux-greeter-bin)")
    if qtbase_needed && (( QUICKSHELL_INSTALLED )); then
        opts+=("Remove quickshell|Dux Shell ${SHELL_VER} no longer uses it|rmqs")
    fi
    (( WANT_NIRI ))    && ticked+="niri "
    (( WANT_SEARCH ))  && ticked+="search "
    (( WANT_CAL ))     && ticked+="cal "
    (( WANT_FILES ))   && ticked+="files "
    (( WANT_ICONS ))   && ticked+="icons "
    (( WANT_GREETER )) && ticked+="greeter "
    (( QTBASE_EARLY )) && ticked+="qtbase "
    (( RM_QUICKSHELL )) && ticked+="rmqs "
    local sub="dux-shell and ${GOP_PKG:-dux-gop} are always installed"
    if qtbase_needed; then sub+=", with $(qtbase_pkg) (it runs on it)."; else sub+=", with quickshell."; fi
    screen "Packages" "Choose what to install" "$sub"
    nav_footer "space" "toggle" "enter" "continue"
    checklist 9 "$ticked" "${opts[@]}" || return 2
    WANT_NIRI=0 WANT_SEARCH=0 WANT_CAL=0 WANT_FILES=0 WANT_ICONS=0 WANT_GREETER=0 QTBASE_EARLY=0 RM_QUICKSHELL=0
    local v
    for v in $ANSWER; do
        case $v in
            niri) WANT_NIRI=1 ;; search) WANT_SEARCH=1 ;; cal) WANT_CAL=1 ;; files) WANT_FILES=1 ;;
            icons) WANT_ICONS=1 ;; greeter) WANT_GREETER=1 ;; qtbase) QTBASE_EARLY=1 ;; rmqs) RM_QUICKSHELL=1 ;;
        esac
    done
    (( WANT_FILES )) || FILES_PORTAL=0
    return 0
}

p_cleanup() {
    local cands; cands=$(git_candidates)
    [[ -n $cands ]] || return 3
    local opts=() p ticked=""
    for p in $cands; do
        opts+=("$p|replaced by the packaged build|$p")
        if (( ! REPLACE_SET )) || [[ $REPLACE_GIT == *" $p "* ]]; then ticked+="$p "; fi
    done
    screen "Packages" "Replace the -git builds" "Left by the upstream installer. Unticked ones make pacman stop on a conflict."
    nav_footer "space" "toggle" "enter" "continue"
    checklist 9 "$ticked" "${opts[@]}" || return 2
    REPLACE_GIT=" $ANSWER "; REPLACE_SET=1
}

p_term() {
    local opts=() t d
    for t in "${TERMINALS[@]}"; do
        case $t in
            alacritty) d="fast and simple · GPU accelerated" ;;
            kitty)     d="GPU · tabs · inline images" ;;
            foot)      d="tiny and Wayland-native" ;;
            ghostty)   d="modern and GPU accelerated" ;;
            wezterm)   d="GPU with a built-in multiplexer" ;;
        esac
        term_has "$t" && d="already installed · $d"
        opts+=("$(term_label "$t")|$d|$t")
    done
    opts+=("None|don't install a terminal|none")
    local sub="Installed from the repos."
    [[ -n $TERM_KEY ]] && sub="Installed from the repos, and opened with $TERM_KEY in niri."
    screen "Packages" "Terminal" "$sub"
    nav_footer "enter" "select"
    menu 9 "$TERM_APP" "${opts[@]}" || return 2
    TERM_APP=$ANSWER
    return 0
}

p_aur() {
    needs_helper || return 3
    local sub opts=() cur errmsg=""
    sub="$(aur_list | wc -l) Dux package(s) come from the AUR"
    qtbase_aur && sub+=", and $QTBASE_AUR_PKG"
    sub+="."
    [[ -n $EXISTING_HELPER ]] && opts+=("Use installed $EXISTING_HELPER|already on this system|$EXISTING_HELPER")
    [[ $EXISTING_HELPER != paru ]] && opts+=("paru|fast · written in Rust · from paru-bin|paru")
    [[ $EXISTING_HELPER != yay ]] && opts+=("yay|popular · written in Go · from yay-bin|yay")
    opts+=("None|skip the AUR packages|none")
    cur=$(helper_choice)
    while true; do
        screen "AUR" "AUR helper" "$sub"
        [[ -n $errmsg ]] && err_line "$errmsg"
        nav_footer "enter" "select"
        menu 9 "$cur" "${opts[@]}" || return 2
        if [[ $ANSWER == none ]] && qtbase_aur && qtbase_needed; then
            errmsg="dux-shell ${SHELL_VER} needs $QTBASE_AUR_PKG from the AUR. Pick a helper."
            cur=none; continue
        fi
        AUR_HELPER=$ANSWER; return 0
    done
}

p_niri() {
    local opts=() ticked=""
    opts+=("Start with niri|dms.service, or spawn-at-startup in config.kdl|autostart")
    opts+=("Blur in the overview|your wallpaper, blurred, behind the workspaces|blur")
    [[ $TERM_APP != none && -n $TERM_KEY ]] && opts+=("$TERM_KEY opens $(term_label "$TERM_APP")|point niri's terminal key at it|term")
    [[ -n $CLASH_LINES ]] && opts+=("Turn off ${CLASH_LINES// /, }|Dux Shell replaces them|clash")
    (( WANT_FILES )) && opts+=("Dux Files for open/save|file chooser for other apps (asks after install)|portal")
    (( NIRI_AUTOSTART )) && ticked+="autostart "
    (( NIRI_TERM )) && ticked+="term "
    (( NIRI_BLUR )) && ticked+="blur "
    (( NIRI_CLASH )) && ticked+="clash "
    (( FILES_PORTAL )) && ticked+="portal "
    screen "niri" "Set up niri" "Your config.kdl is backed up first and checked with niri validate."
    nav_footer "space" "toggle" "enter" "continue"
    checklist 9 "$ticked" "${opts[@]}" || return 2
    NIRI_AUTOSTART=0 NIRI_CLASH=0 NIRI_TERM=0 NIRI_BLUR=0 FILES_PORTAL=0
    local v
    for v in $ANSWER; do
        case $v in autostart) NIRI_AUTOSTART=1 ;; blur) NIRI_BLUR=1 ;; term) NIRI_TERM=1 ;; clash) NIRI_CLASH=1 ;; portal) FILES_PORTAL=1 ;; esac
    done
    return 0
}

p_dm() {
    [[ $WANT_GREETER -eq 1 && -n $CURRENT_DM && $(helper_choice) != none ]] || return 3
    screen "Review" "Replace $CURRENT_DM?" "Two login managers can't run together."
    card 9 \
        "${X}${CURRENT_DM}${R} ${D}is your current login manager. Replacing it disables${R}" \
        "${D}it and enables greetd with Dux Greeter after the next reboot.${R}" \
        "${D}Your current session keeps running.${R}"
    nav_footer "enter" "select"
    menu 15 "$([[ $SWITCH_DM -eq 1 ]] && echo yes || echo no)" \
        "Replace it|use Dux Greeter|yes" \
        "Keep $CURRENT_DM|Dux Greeter is installed but not enabled|no" || return 2
    [[ $ANSWER == yes ]] && SWITCH_DM=1 || SWITCH_DM=0
    return 0
}

p_review() {
    [[ $AUR_HELPER == auto ]] && AUR_HELPER=$(helper_choice)
    needs_helper || AUR_HELPER=none
    screen "Review" "Ready to install" "Check your choices. Nothing has changed yet."
    local shell_txt="dux-shell ${SHELL_VER:-} ${D}·${R}${X} ${GOP_PKG:-none}"
    local rt_txt
    if qtbase_on; then
        rt_txt="$(qtbase_pkg)"
        if (( QTBASE_IN_REPOS )); then rt_txt+=" ${D}(repos)${R}"; else rt_txt+=" ${D}(AUR)${R}"; fi
        if qtbase_needed && (( QUICKSHELL_INSTALLED )); then rt_txt+="  ${D}remove quickshell${R} $(yes_chip "$RM_QUICKSHELL")"; fi
    else rt_txt="quickshell ${D}(repos)${R}"; fi
    local desk_txt="${D}not installed${R}"; (( WANT_NIRI )) && desk_txt="niri, xwayland-satellite, portals"
    local term_txt="${D}none${R}"
    if [[ $TERM_APP != none ]]; then
        term_txt="$(term_label "$TERM_APP")"
        term_has "$TERM_APP" && term_txt+=" ${D}(already installed)${R}"
        [[ -n $TERM_KEY && $NIRI_TERM -eq 1 ]] && term_txt+=" ${D}· ${TERM_KEY}${R}"
    fi
    local aur_txt; aur_txt="$(aur_list | tr '\n' ' ')"
    [[ -n $aur_txt ]] || aur_txt="${D}none${R}"
    [[ $AUR_HELPER == none && -n $(aur_list) ]] && aur_txt="${D}skipped (no AUR helper)${R}"
    local helper_txt
    case $AUR_HELPER in
        none) helper_txt="${D}none${R}" ;;
        "$EXISTING_HELPER") helper_txt="$AUR_HELPER ${D}(already installed)${R}" ;;
        *) helper_txt="$AUR_HELPER ${D}(will be installed)${R}" ;;
    esac
    local rm_txt; rm_txt="$(git_to_remove | tr '\n' ' ')"
    [[ -n $rm_txt ]] || rm_txt="${D}nothing${R}"
    local niri_txt="${D}start${R} $(yes_chip "$NIRI_AUTOSTART")  ${D}overview blur${R} $(yes_chip "$NIRI_BLUR")"
    [[ -n $CLASH_LINES ]] && niri_txt+="  ${D}turn off ${CLASH_LINES// /, }${R} $(yes_chip "$NIRI_CLASH")"
    (( WANT_FILES )) && niri_txt+="  ${D}file chooser${R} $(yes_chip "$FILES_PORTAL")"
    local login_txt
    if (( ! WANT_GREETER )) || [[ $AUR_HELPER == none ]]; then login_txt="${D}off${R}"
    elif [[ -n $CURRENT_DM && $SWITCH_DM -eq 0 ]]; then login_txt="Dux Greeter installed ${D}(keeps $CURRENT_DM)${R}"
    elif [[ -n $CURRENT_DM ]]; then login_txt="Dux Greeter ${D}(replaces $CURRENT_DM)${R}"
    else login_txt="Dux Greeter ${D}(greetd)${R}"; fi
    local w=$(( COLS - 22 ))
    card 8 \
        "${D}Shell       ${R}${X}${shell_txt}${R}" \
        "${D}Runtime     ${R}${X}${rt_txt}${R}" \
        "${D}Desktop     ${R}${X}${desk_txt}${R}" \
        "${D}Terminal    ${R}${X}${term_txt}${R}" \
        "${D}AUR         ${R}${X}$(fit "$aur_txt" $w)${R}" \
        "${D}Helper      ${R}${X}${helper_txt}${R}" \
        "${D}Replace     ${R}${X}$(fit "$rm_txt" $w)${R}" \
        "${D}niri        ${R}${X}${niri_txt}${R}" \
        "${D}Login       ${R}${X}${login_txt}${R}" \
        "${D}System      ${R}${X}pacman -Syu ${D}(the whole system is upgraded)${R}"
    nav_footer "enter" "select"
    local go="Install now|start the installation|install"
    [[ $DRY_RUN -eq 1 ]] && go="Show the plan|dry run: list the commands, change nothing|install"
    menu 20 install \
        "$go" \
        "Change my choices|back to the package list|change" \
        "Quit|leave without changing anything|quit" || return 2
    case $ANSWER in
        install) return 0 ;;
        change)  return 4 ;;
        *)       cancelled ;;
    esac
}

PAGES=(p_welcome p_packages p_term p_cleanup p_aur p_niri p_dm p_review)
tui_decisions() {
    local i=0 dir=1 rc
    while (( i < ${#PAGES[@]} )); do
        if "${PAGES[i]}"; then rc=0; else rc=$?; fi
        case $rc in
            0) dir=1; i=$(( i + 1 )) ;;
            2) dir=-1; i=$(( i - 1 )) ;;
            3) i=$(( i + dir )) ;;
            4) dir=1; i=1 ;;
        esac
        (( i < 0 )) && { i=0; dir=1; }
    done
    return 0
}

choose_terminal() {  # numbered choice (plain mode)
    local opts=("${TERMINALS[@]}" none) i def=1 reply
    for i in "${!opts[@]}"; do [[ ${opts[i]} == "$TERM_APP" ]] && def=$(( i + 1 )); done
    echo "Terminal:"
    for i in "${!opts[@]}"; do
        printf '  %d) %s%s\n' $(( i + 1 )) "$(term_label "${opts[i]}")" "$(term_has "${opts[i]}" && echo " (installed)")"
    done
    if (( ASSUME_YES )); then echo "  -> $(term_label "$TERM_APP") (auto)"; return 0; fi
    while true; do
        read -rp "$c_yellow?$c_off Pick one [$def] " reply </dev/tty || reply=
        reply=${reply:-$def}
        if [[ $reply =~ ^[0-9]+$ ]] && (( reply >= 1 && reply <= ${#opts[@]} )); then TERM_APP=${opts[reply-1]}; return 0; fi
    done
}

plain_decisions() {
    echo
    printf '%sDux Shell installer%s %s(Arch Linux · niri)%s\n' "$B" "$R" "$c_dim" "$c_off"
    echo "dux-shell ${SHELL_VER:-?} and ${GOP_PKG:-dux-gop} come from the repos; the Dux apps from the AUR."
    (( DRY_RUN )) && warn "Dry run: nothing will be changed."
    ask "Continue?" Y || exit 0
    if ask "niri and its companions (xwayland-satellite, portals)?" Y; then WANT_NIRI=1; else WANT_NIRI=0; fi
    local k p d v
    for k in "search:dux-search-bin:file search behind the launcher" "cal:dux-calendar-bin:calendar app" \
             "files:dux-files-bin:file manager and file chooser" "icons:dux-icons:icon theme in your colors" \
             "greeter:dux-greeter-bin:greetd login screen"; do
        IFS=: read -r k p d <<<"$k"
        v=0
        if on_aur "$p"; then ask "$p — $d?" Y && v=1; else warn "$p isn't on the AUR; skipping it."; fi
        case $k in search) WANT_SEARCH=$v ;; cal) WANT_CAL=$v ;; files) WANT_FILES=$v ;; icons) WANT_ICONS=$v ;; greeter) WANT_GREETER=$v ;; esac
    done
    if qtbase_needed; then
        info "dux-shell $SHELL_VER runs on dux-qt-base: $(qtbase_pkg) will be installed."
        if (( QUICKSHELL_INSTALLED )); then
            if ask "Remove quickshell once dux-shell no longer needs it?" Y; then RM_QUICKSHELL=1; else RM_QUICKSHELL=0; fi
        fi
    else
        info "quickshell is installed as Dux Shell's runtime."
    fi
    local cands; cands=$(git_candidates)
    if [[ -n $cands ]]; then
        warn "-git builds from the upstream installer: $(tr '\n' ' ' <<<"$cands")"
        if ask "Remove them (dependencies are kept) and use the packaged builds?" Y; then REPLACE_GIT=" $(tr '\n' ' ' <<<"$cands")"; else REPLACE_GIT=" "; fi
        REPLACE_SET=1
    fi
    if needs_helper && [[ $AUR_HELPER == auto ]]; then
        if [[ -n $EXISTING_HELPER ]]; then AUR_HELPER=$EXISTING_HELPER; info "Using $AUR_HELPER for the AUR."
        elif ask "No AUR helper found. Install paru?" Y; then AUR_HELPER=paru
        else AUR_HELPER=none; fi
    fi
    needs_helper || AUR_HELPER=none
    if [[ $AUR_HELPER == none ]] && qtbase_aur && qtbase_needed; then
        die "dux-shell $SHELL_VER needs $QTBASE_AUR_PKG from the AUR. Install paru or yay and run this again."
    fi
    choose_terminal
    if [[ $TERM_APP != none && -n $TERM_KEY ]]; then
        if ask "Make $TERM_KEY in niri open $(term_label "$TERM_APP")?" Y; then NIRI_TERM=1; else NIRI_TERM=0; fi
    fi
    if ask "Start Dux Shell with niri?" Y; then NIRI_AUTOSTART=1; else NIRI_AUTOSTART=0; fi
    if (( NIRI_BLUR )); then
        if ask "Blur your wallpaper behind the workspaces in niri's overview?" Y; then NIRI_BLUR=1; else NIRI_BLUR=0; fi
    fi
    if [[ -n $CLASH_LINES ]]; then
        if ask "Turn off $CLASH_LINES in your niri config (Dux Shell replaces them)?" Y; then NIRI_CLASH=1; else NIRI_CLASH=0; fi
    fi
    if (( WANT_FILES )); then ask "Use Dux Files as the open/save dialog for other apps?" N && FILES_PORTAL=1; fi
    if (( WANT_GREETER )) && [[ -n $CURRENT_DM ]]; then
        if ask "Replace $CURRENT_DM with greetd and Dux Greeter?" Y; then SWITCH_DM=1; else SWITCH_DM=0; fi
    fi
    true
}

# =====================================================================
#  Install
# =====================================================================
run() {  # print the command, then run it (or only print it in a dry run)
    printf '  $ %s\n' "$*"
    (( DRY_RUN )) && return 0
    "$@"
}

INSTALL_STEPS=()
build_install_steps() {
    INSTALL_STEPS=()
    [[ -n $(git_to_remove) ]] && INSTALL_STEPS+=("remove_git|Remove $(git_to_remove | wc -l) -git package(s)")
    INSTALL_STEPS+=("upgrade|Upgrade the system, install repo packages")
    have_aur && [[ $AUR_HELPER != "$EXISTING_HELPER" ]] && INSTALL_STEPS+=("helper|Install $AUR_HELPER")
    qtbase_aur && have_aur && INSTALL_STEPS+=("qtbase|Build $QTBASE_AUR_PKG from the AUR")
    INSTALL_STEPS+=("shell|Install dux-shell")
    [[ -n $(aur_list) ]] && have_aur && INSTALL_STEPS+=("aur|Install the Dux apps from the AUR")
    qtbase_needed && (( QUICKSHELL_INSTALLED && RM_QUICKSHELL )) && INSTALL_STEPS+=("quickshell|Remove quickshell")
    INSTALL_STEPS+=("niri|Set up niri")
    (( WANT_SEARCH || WANT_CAL || WANT_FILES )) && have_aur && INSTALL_STEPS+=("services|Enable the Dux services")
    (( WANT_GREETER )) && have_aur && INSTALL_STEPS+=("greeter|Set up Dux Greeter")
    true
}

step() {  # step ID — mark the step as running and print its label
    local i n=${#INSTALL_STEPS[@]} label=$1
    for i in "${!INSTALL_STEPS[@]}"; do
        [[ ${INSTALL_STEPS[i]%%|*} == "$1" ]] || continue
        label=${INSTALL_STEPS[i]#*|}
        [[ $UI == tui ]] && { printf '%s %s\n' "$(( i * 100 / n ))" "$1" > "$STATE.tmp" && mv "$STATE.tmp" "$STATE"; }
    done
    if [[ $UI == tui ]]; then printf '\n==> %s\n' "$label"; else printf '\n%s==> %s%s\n' "$B" "$label" "$R"; fi
}

aur_install() {  # aur_install PKG...
    local flags=(-S --needed --aur)
    if (( USED_TUI || ASSUME_YES )); then
        flags+=(--noconfirm)   # nothing may prompt behind the UI
        case $AUR_HELPER in
            yay)  flags+=(--answerdiff None --answerclean None --answeredit None) ;;
            paru) flags+=(--skipreview) ;;
        esac
    else
        info "Review the PKGBUILDs when $AUR_HELPER shows them: AUR packages are user-submitted."
    fi
    run "$AUR_HELPER" "${flags[@]}" "$@"
}

# Dux Shell setting in ~/.config/dms/settings.json, keeping the others.
DMS_SETTINGS=${XDG_CONFIG_HOME:-$HOME/.config}/dms/settings.json
dms_setting_true() {  # dms_setting_true KEY
    local key=$1 f=$DMS_SETTINGS
    if (( DRY_RUN )); then echo "  \$ set \"$key\": true in $f"; return 0; fi
    if [[ ! -s $f ]] || grep -qE '^[[:space:]]*\{[[:space:]]*\}[[:space:]]*$' "$f"; then
        mkdir -p "$(dirname "$f")"
        printf '{\n    "%s": true\n}\n' "$key" > "$f"
    elif grep -q "\"$key\"" "$f"; then
        grep -qE "\"$key\"[[:space:]]*:[[:space:]]*true" "$f" && return 0
        cp -p "$f" "$f.bak.$(date +%Y%m%d-%H%M%S)"
        sed -i -E "s/(\"$key\"[[:space:]]*:[[:space:]]*)false/\\1true/" "$f"
    else
        cp -p "$f" "$f.bak.$(date +%Y%m%d-%H%M%S)"
        sed -i "0,/{/s//{\n    \"$key\": true,/" "$f"
    fi
    echo "Set \"$key\": true in $f"
}

NIRI_BACKED_UP=""
backup_niri_config() {
    [[ -n $NIRI_BACKED_UP ]] && return 0
    NIRI_BACKED_UP="$NIRI_CFG.bak.$(date +%Y%m%d-%H%M%S)"
    run cp -p "$NIRI_CFG" "$NIRI_BACKED_UP"
}

run_steps() {
    set -e
    local p d unit req

    if [[ -n $(git_to_remove) ]]; then
        step remove_git
        run "${SUDO[@]}" pacman -Rdd --noconfirm $(git_to_remove)
    fi

    step upgrade
    # dux-shell is held back so dux-qt-base can go in first.
    run "${SUDO[@]}" pacman -Syu --needed --noconfirm --ignore dux-shell $(repo_list)

    if have_aur && [[ $AUR_HELPER != "$EXISTING_HELPER" ]]; then
        step helper
        d=$(mktemp -d)
        run git clone --depth 1 "https://aur.archlinux.org/${AUR_HELPER}-bin.git" "$d/h"
        if (( DRY_RUN )); then echo "  \$ (cd $d/h && makepkg -si --noconfirm)"
        else (cd "$d/h" && makepkg -si --noconfirm); fi
        rm -rf "$d"
        (( DRY_RUN )) || command -v "$AUR_HELPER" >/dev/null || { echo "$AUR_HELPER didn't install"; return 1; }
    fi

    if qtbase_aur && have_aur; then
        step qtbase
        aur_install "$QTBASE_AUR_PKG"
    fi

    step shell
    run "${SUDO[@]}" pacman -S --needed --noconfirm dux-shell

    if [[ -n $(aur_list) ]]; then
        if have_aur; then step aur; aur_install $(aur_list)
        else warn "Skipped without an AUR helper: $(aur_list | tr '\n' ' ')"; fi
    fi

    if qtbase_needed && (( QUICKSHELL_INSTALLED && RM_QUICKSHELL )); then
        step quickshell
        for p in quickshell quickshell-git; do
            installed "$p" || continue
            req=$(LC_ALL=C pacman -Qi "$p" | awk -F': *' '/^Required By/ {print $2}')
            if [[ $req == None ]]; then run "${SUDO[@]}" pacman -Rns --noconfirm "$p"
            else warn "Kept $p: $req still needs it."; fi
        done
    fi

    step niri
    if [[ ! -f $NIRI_CFG && -f /usr/share/doc/niri/default-config.kdl ]]; then
        run mkdir -p "$(dirname "$NIRI_CFG")"
        run cp /usr/share/doc/niri/default-config.kdl "$NIRI_CFG"
    fi
    if (( NIRI_AUTOSTART )); then
        if user_unit_exists dms.service; then
            run systemctl --user add-wants niri.service dms.service
        elif [[ -f $NIRI_CFG ]]; then
            if grep -qE '^\s*spawn-at-startup\s+"dms"' "$NIRI_CFG"; then echo "niri already starts dms."
            else
                backup_niri_config
                echo "  \$ append spawn-at-startup \"dms\" \"run\" to $NIRI_CFG"
                (( DRY_RUN )) || printf '\n// Dux Shell\nspawn-at-startup "dms" "run"\n' >> "$NIRI_CFG"
            fi
        else
            warn "No niri config yet: start niri once, then add spawn-at-startup \"dms\" \"run\" to $NIRI_CFG."
        fi
    fi
    if (( NIRI_BLUR )); then
        # niri draws Dux Shell's wallpaper layer behind the overview's
        # workspaces; Dux Shell blurs it while the overview is open.
        if [[ ! -f $NIRI_CFG ]]; then
            warn "No niri config yet: overview blur needs a layer rule placing namespace \"^quickshell\$\" within the backdrop."
        elif grep -qE 'namespace="\^?quickshell\$?"' "$NIRI_CFG" && grep -q 'place-within-backdrop true' "$NIRI_CFG"; then
            echo "niri already places Dux Shell's wallpaper in the overview backdrop."
        else
            backup_niri_config
            echo "  \$ append the overview backdrop layer rule to $NIRI_CFG"
            (( DRY_RUN )) || printf '\n// Dux Shell: wallpaper behind the overview, blurred while it is open\nlayer-rule {\n    match namespace="^quickshell$"\n    place-within-backdrop true\n}\n' >> "$NIRI_CFG"
        fi
        dms_setting_true blurWallpaperOnOverview
    fi
    if (( NIRI_TERM )) && [[ $TERM_APP != none && -f $NIRI_CFG ]]; then
        if grep -qE "$TERM_KEY_RE" "$NIRI_CFG"; then
            if grep -E "$TERM_KEY_RE" "$NIRI_CFG" | grep -q "spawn \"$TERM_APP\""; then
                echo "niri already opens $TERM_APP."
            else
                backup_niri_config
                run sed -i -E "/${TERM_KEY_RE#^}/ { s/spawn \"[a-z]+\"/spawn \"$TERM_APP\"/; s/(Open a Terminal: )[A-Za-z]+/\\1$TERM_APP/ }" "$NIRI_CFG"
            fi
        else
            warn "No terminal key found in $NIRI_CFG; bind one to spawn \"$TERM_APP\" yourself."
        fi
    fi
    if (( NIRI_CLASH )) && [[ -f $NIRI_CFG ]]; then
        backup_niri_config
        run sed -i -E "s@^(${CLASH_RE}.*)@// \\1@" "$NIRI_CFG"
    fi
    if [[ -f $NIRI_CFG ]] && command -v niri >/dev/null && (( ! DRY_RUN )); then
        niri validate -c "$NIRI_CFG" >/dev/null 2>&1 || warn "niri validate reports a problem in $NIRI_CFG; run 'niri validate' to see it."
    fi
    [[ -n $NIRI_BACKED_UP ]] && warn "Your previous niri config is saved as $NIRI_BACKED_UP"

    if (( WANT_SEARCH || WANT_CAL || WANT_FILES )) && have_aur; then
        step services
        for unit in $( (( WANT_SEARCH )) && echo dsearch.service) $( (( WANT_CAL )) && echo dcal.service) $( (( WANT_FILES )) && echo dfiles.service); do
            if user_unit_exists "$unit" || (( DRY_RUN )); then run systemctl --user enable "$unit"
            else echo "$unit isn't shipped; it starts on demand."; fi
        done
    fi

    if (( WANT_GREETER )) && have_aur; then
        step greeter
        if [[ -n $CURRENT_DM && $SWITCH_DM -eq 0 ]]; then
            warn "Dux Greeter is installed but not enabled; $CURRENT_DM stays your login manager."
        else
            [[ -n $CURRENT_DM ]] && run "${SUDO[@]}" systemctl disable "$CURRENT_DM.service"
            if ! run dms-greeter enable </dev/null; then
                echo "dms-greeter enable failed; writing /etc/greetd/config.toml directly."
                [[ -f /etc/greetd/config.toml ]] && run "${SUDO[@]}" cp /etc/greetd/config.toml "/etc/greetd/config.toml.bak.$(date +%Y%m%d-%H%M%S)"
                printf '[terminal]\nvt = 1\n\n[default_session]\nuser = "greeter"\ncommand = "/usr/bin/dms-greeter --command niri"\n' \
                    | if (( DRY_RUN )); then cat; else "${SUDO[@]}" tee /etc/greetd/config.toml >/dev/null; fi
            fi
            run dms-greeter sync </dev/null || warn "dms-greeter sync failed; run it after your first Dux Shell login so the login screen matches."
            run "${SUDO[@]}" systemctl enable greetd.service
            : > "$TMP_DIR/greeter_enabled"
        fi
    fi

    [[ $UI == tui ]] && printf '100 done\n' > "$STATE"
    true
}

# ---------- live install screen ----------
log_tail() {
    tail -c 6000 "$LOG" 2>/dev/null | tr '\r' '\n' | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' \
        | sed 's/^[[:space:]]*//' | grep -v '^$' | grep -v '^==> ' | tail -n "$1" | cut -c1-"$(( COLS - 10 ))" \
        | if [[ $IS_CONSOLE -eq 1 ]]; then sed 's/✓/√/g; s/✗/x/g; s/—/-/g; s/…/.../g'; else cat; fi
}

render_install() {  # render_install PID
    local pid=$1 frame=0 pct=0 cur="" i label row line fill w=$(( COLS - 16 ))
    printf '\e[?25l' >/dev/tty
    stty -echo -icanon </dev/tty 2>/dev/null || true   # keys pressed now must not print
    screen "Install" "Installing Dux Shell" "This can take a while. Please keep this terminal open."
    footer "${SYM_BUL}" "installing, keys are disabled until it finishes"
    while true; do
        [[ -f $STATE ]] && read -r pct cur < "$STATE" || true
        local running=0; kill -0 "$pid" 2>/dev/null && running=1
        local cur_idx=-1
        for i in "${!INSTALL_STEPS[@]}"; do [[ ${INSTALL_STEPS[i]%%|*} == "$cur" ]] && cur_idx=$i; done
        [[ $cur == "done" ]] && cur_idx=${#INSTALL_STEPS[@]}
        row=9
        for i in "${!INSTALL_STEPS[@]}"; do
            label="${INSTALL_STEPS[i]#*|}"
            if (( i < cur_idx )); then line="${T}${SYM_DONE}${R}  ${D}${label}${R}"
            elif (( i == cur_idx )); then
                if [[ $running -eq 1 ]]; then line="${P}${SPIN[frame % ${#SPIN[@]}]}${R}  ${X}${B}${label}${R}"
                else line="${E}${SYM_FAIL}${R}  ${E}${label}${R}"; fi
            else line="${O}${SYM_TODO}${R}  ${D}${label}${R}"; fi
            at "$row" 5; out "${line}${EL}"; row=$((row + 1))
        done
        fill=$(( pct * w / 100 ))
        at $(( row + 1 )) 5
        out "${P}$(rep "$BAR_ON" "$fill")${R}${O}$(rep "$BAR_OFF" $(( w - fill )))${R} ${X}${B}$(printf '%3d%%' "$pct")${R}${EL}"
        local lrow=$(( row + 3 )) nlog
        nlog=$(( ROWS - 1 - lrow )); (( nlog > 4 )) && nlog=4
        if (( nlog > 0 )); then
            while IFS= read -r line; do
                at "$lrow" 5; out "${D}${line}${R}${EL}"; lrow=$((lrow + 1))
            done < <(log_tail "$nlog")
        fi
        [[ $running -eq 0 ]] && break
        frame=$((frame + 1)); sleep 0.15
    done
    while IFS= read -rsn1 -t 0.01 _ </dev/tty; do :; done
    stty echo icanon </dev/tty 2>/dev/null || true
    printf '\e[?25h' >/dev/tty
}

scr_failed() {
    screen "Install" "" ""
    at 6 3; out "${E}${B}${SYM_FAIL} Installation failed${R}"
    at 7 3; out "${D}Nothing after the failed step was changed.${R}"
    local lines=() l
    while IFS= read -r l; do lines+=("${D}${l}${R}"); done < <(log_tail 9)
    card 9 "${X}Last lines of the log${R}" "" "${lines[@]}"
    at 21 5; out "${D}Full log: ${X}${LOG}${R}"
    press_continue 22 "Exit" 0
}

scr_done() {
    local login
    if [[ -f $TMP_DIR/greeter_enabled ]]; then login="Reboot and log in with Dux Greeter; Dux Shell starts with niri."
    elif [[ -n $CURRENT_DM ]]; then login="Log out and pick ${P}niri${R}${X} in ${CURRENT_DM}."
    else login="Log in on a TTY and run ${P}niri-session${R}${X}."; fi
    cls; header "__all_done__"
    at 6 3; out "${T}${B}${SYM_DONE} Dux Shell is installed${R}"
    at 7 3; out "${X}${login}${R}"
    local tips=()
    [[ $TERM_APP != none && $NIRI_TERM -eq 1 && -n $TERM_KEY ]] && tips+=("$TERM_KEY|open $(term_label "$TERM_APP")")
    tips+=("dms run|start the shell by hand inside niri" "dms ipc call spotlight toggle|bind it to a key in niri")
    (( WANT_ICONS )) && tips+=("Settings › Appearance › Icons|pick Dux Icons")
    [[ -f $TMP_DIR/greeter_enabled ]] && tips+=("dms-greeter sync|after a theme change")
    local lines=() t k tw=0
    for t in "${tips[@]}"; do k=${t%%|*}; (( ${#k} > tw )) && tw=${#k}; done
    for t in "${tips[@]}"; do
        k=${t%%|*}
        lines+=("$(pill "$k" "$BS")$(rep " " $(( tw - ${#k} + 2 )))${X}${t#*|}${R}")
    done
    card 9 "${lines[@]}"
    local row=$(( 11 + ${#lines[@]} + 1 )) w
    if [[ -s $WARN_FILE ]]; then
        at "$row" 3; out "${P}${B}! Notes${R}"; row=$((row + 1))
        while IFS= read -r w && (( row < ROWS - 4 )); do
            at "$row" 5; out "${D}$(printf '%s' "$w" | cut -c1-$(( COLS - 8 )))${R}"; row=$((row + 1))
        done < "$WARN_FILE"
        row=$((row + 1))
    fi
    (( row > ROWS - 3 )) && row=$(( ROWS - 3 ))
    if [[ -f $TMP_DIR/greeter_enabled && $FILES_PORTAL -eq 0 ]]; then
        footer "↑↓" "move" "enter" "select"
        menu "$row" reboot "Reboot now|start Dux Greeter|reboot" "Exit to the shell|reboot later yourself|exit" || ANSWER=exit
        if [[ $ANSWER == reboot ]]; then ui_restore; UI=plain; sudo systemctl reboot; fi
    else
        press_continue "$row" "Exit" 0
    fi
}

# =====================================================================
#  main
# =====================================================================
init_ui
USED_TUI=0
if [[ $UI == tui ]]; then USED_TUI=1; tui_decisions; else plain_decisions; fi
[[ $AUR_HELPER == auto ]] && AUR_HELPER=$(helper_choice)
needs_helper || AUR_HELPER=none

if (( DRY_RUN )); then
    [[ $UI == tui ]] && { ui_restore; UI=plain; }
    build_install_steps
    echo; info "Dry run: these commands would run."
    run_steps </dev/null
    exit 0
fi

INSTALL_STARTED=1
build_install_steps

if [[ $UI == tui ]]; then
    SUDO=(sudo -n)   # sudo must never prompt behind the UI
    trap '' INT      # don't abort halfway through pacman
    ( run_steps ) >>"$LOG" 2>&1 &
    INSTALL_PID=$!
    render_install "$INSTALL_PID"
    wait "$INSTALL_PID"; rc=$?
    trap - INT
    if [[ $rc -ne 0 ]]; then
        scr_failed
        ui_restore; UI=plain
        die "Installation failed. Full log: $LOG"
    fi
    scr_done
    ui_restore; UI=plain
else
    if (( HAVE_TTY )); then ( run_steps ) </dev/tty; else ( run_steps ) </dev/null; fi; rc=$?
    [[ $rc -eq 0 ]] || die "Installation failed."
fi

# Dux Files asks before it restarts the portal, so this runs here, in the terminal.
if (( FILES_PORTAL )) && command -v dfiles >/dev/null; then
    info "Setting up Dux Files as the open/save dialog…"
    dfiles portal install || warn "dfiles portal install failed; turn it on later in Dux Files settings."
fi

echo
ok "All done."
if [[ -f $TMP_DIR/greeter_enabled ]]; then echo "Reboot: Dux Greeter appears; Dux Shell starts with niri."
elif [[ -n $CURRENT_DM ]]; then echo "Log out and pick niri in $CURRENT_DM."
else echo "Log in on a TTY and run: niri-session"; fi
echo "Start the shell by hand inside niri: dms run"
(( WANT_ICONS )) && echo "Dux Icons: Settings → Appearance → Icons in Dux Shell."
[[ -s $WARN_FILE ]] && { echo; echo "Notes:"; sed 's/^/  • /' "$WARN_FILE"; }
[[ $UI == tui || -s $LOG ]] && echo "Log: $LOG"
true
exit 0
}
