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
| `dux-greeter-bin` (+ `greetd`) | AUR / repos |

## Run it

```sh
chmod +x install-dux.sh
./install-dux.sh            # interactive
./install-dux.sh --dry-run  # show what it would do
./install-dux.sh --yes      # accept every default
```

Run it as your normal user. It calls `sudo` when it needs to.

## What it does

1. Asks which parts to install: niri and its companions, plus each of the four AUR apps.
2. Runs `pacman -Syu`, because Arch doesn't support partial upgrades.
3. Finds `-git` builds left by the upstream installer (`dux-shell-git`, `dux-greeter-git`, and the rest) and offers to remove them with `pacman -Rdd`, which keeps their dependencies.
4. Installs `dux-shell`, `dux-gop` and, if you chose them, niri, `xwayland-satellite`, the GNOME and GTK portals and `greetd`, all from the repos.
5. Uses `paru` or `yay`. If you have neither, it offers to build `paru-bin`. Then it installs the `-bin` packages from the AUR. If a `-bin` package isn't on the AUR, it offers the `-git` one instead.
6. Starts Dux Shell with niri. If the package ships a `dms.service` user unit, it runs `systemctl --user add-wants niri.service dms.service`. If not, it adds `spawn-at-startup "dms" "run"` to `~/.config/niri/config.kdl`. It also offers to comment out `waybar`, `mako`, `swaybg` and other programs Dux Shell replaces. Your niri config is backed up first, and checked with `niri validate` afterwards.
7. Turns on the `dsearch`, `dcal` and `dfiles` user units when they exist. It can also make Dux Files the portal file chooser (`dfiles portal install`); this is off by default.
8. Sets up the login screen. It disables your current display manager (after asking), runs `dms-greeter enable` and `dms-greeter sync`, and enables `greetd`. If `dms-greeter enable` fails, it writes `/etc/greetd/config.toml` itself, using `dms-greeter --command niri`.

Reboot when it finishes.
