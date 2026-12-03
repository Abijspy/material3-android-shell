# Dux Shell installer for Arch Linux + niri

The upstream installer (`curl -fsSL https://install.duxlabs.dev | sh`) builds the `-git` packages.
`install-dux.sh` installs the packaged builds instead:

| Package | Source |
|---|---|
| `dux-shell` | official repos (`extra`) |
| `dux-gop` (or `dgop`, whichever your repos have) | official repos |
| `dux-search-bin` | AUR |
| `dux-calendar-bin` | AUR |
| `dux-files-bin` | AUR |
| `dux-icons` | AUR |
| `dux-greeter-bin` (+ `greetd`) | AUR / repos |
| `dux-qt-base-bin` | AUR, when `dux-shell` needs it (2.2 and later) |

## Dux Shell 2.2: dux-qt-base replaces quickshell

The script reads the `dux-shell` package from a freshly synced copy of the package databases, the way `checkupdates` does.

- **2.2 or later, or depends on `dux-qt-base`:** it installs `dux-qt-base` from the repos if it's there, otherwise `dux-qt-base-bin` from the AUR. It installs this before `dux-shell`, because pacman can't fetch an AUR dependency itself. Then it offers to remove `quickshell` if nothing else needs it.
- **Still on quickshell:** it leaves quickshell alone and asks whether to install `dux-qt-base-bin` early, ready for 2.2. The default is no.

## Run it

```sh
chmod +x install-dux.sh
./install-dux.sh            # interactive
./install-dux.sh --dry-run  # show what it would do
./install-dux.sh --yes      # accept every default
```

Run it as your normal user. It calls `sudo` when it needs to.

## What it does

1. Asks which parts to install: niri and its companions, and each of the AUR apps (search, calendar, files, icons, greeter).
2. Checks the current `dux-shell` and `dux-gop` packages in the repos, and whether `dux-shell` needs `dux-qt-base` (see above).
3. Finds `-git` builds left by the upstream installer (`dux-shell-git`, `dux-greeter-git`, `dux-qt-base-git`, and the rest). It offers to remove only the ones it's about to replace, with `pacman -Rdd`, which keeps their dependencies.
4. Uses `paru` or `yay`. If you have neither, it offers to build `paru-bin`.
5. Runs `pacman -Syu` with the repo packages: `dux-gop` and, if you chose them, niri, `xwayland-satellite`, the GNOME and GTK portals and `greetd`. This is a full upgrade, because Arch doesn't support partial upgrades. `dux-shell` is held back for this one step.
6. Installs `dux-qt-base-bin` if it's needed, then `dux-shell`, then the other AUR packages. If a packaged AUR build is missing, it offers the `-git` one instead.
7. Starts Dux Shell with niri. If the package ships a `dms.service` user unit, it runs `systemctl --user add-wants niri.service dms.service`. If not, it adds `spawn-at-startup "dms" "run"` to `~/.config/niri/config.kdl`. It also offers to comment out `waybar`, `mako`, `swaybg` and other programs Dux Shell replaces. Your niri config is backed up first, and checked with `niri validate` afterwards.
8. Turns on the `dsearch`, `dcal` and `dfiles` user units when they exist. It can also make Dux Files the portal file chooser (`dfiles portal install`); this is off by default.
9. Sets up the login screen. It disables your current display manager (after asking), runs `dms-greeter enable` and `dms-greeter sync`, and enables `greetd`. If `dms-greeter enable` fails, it writes `/etc/greetd/config.toml` itself, using `dms-greeter --command niri`.

Reboot when it finishes. To use Dux Icons, pick it in Dux Shell under Settings → Appearance → Icons.
