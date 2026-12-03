# Dux Shell installer for Arch Linux + niri

The upstream installer (`curl -fsSL https://install.duxlabs.dev | sh`) builds the `-git` packages.
`install-dux.sh` installs the packaged builds instead, from a full-screen installer in Dux's colors.

It is published on its own at [Abijspy/dux-modular-shell-installer](https://github.com/Abijspy/dux-modular-shell-installer):

```bash
curl -fsSL https://raw.githubusercontent.com/Abijspy/dux-modular-shell-installer/main/install.sh | bash
```

![The installer's welcome screen](docs/screenshots/welcome.png)

| Package | Source |
|---|---|
| `dux-shell` | official repos (`extra`) |
| `dux-gop` (or `dgop`, whichever your repos have) | official repos |
| `dux-qt-base-bin` | AUR, when `dux-shell` needs it (2.2 and later) |
| `dux-search-bin` | AUR |
| `dux-calendar-bin` | AUR |
| `dux-files-bin` | AUR |
| `dux-icons` | AUR |
| `dux-greeter-bin` (+ `greetd`) | AUR / repos |

## Run it

```sh
chmod +x install-dux.sh
./install-dux.sh             # full-screen installer
./install-dux.sh --dry-run   # pick your options, then list the commands; changes nothing
./install-dux.sh --no-tui    # plain y/n prompts
./install-dux.sh --yes       # no prompts, accept the defaults
```

Run it as your normal user. It asks for your sudo password once, before the UI opens.

Other options, which also preset the choices in the UI: `--aur-helper=auto|paru|yay|none`, `--no-niri`, `--no-search`, `--no-calendar`, `--no-files`, `--no-icons`, `--no-greeter`.

## The installer

The installer is a full-screen terminal UI written in plain bash, so a minimal install needs nothing extra. It uses Dux's colors: light blue on a near-black surface. On a bare Linux console it switches the console palette for as long as it runs, and uses symbols the console font can draw. If the terminal is smaller than 76×24, or there's no TTY, it falls back to plain prompts.

| | |
|---|---|
| ![Choosing packages](docs/screenshots/packages.png) | ![Choosing an AUR helper](docs/screenshots/aur.png) |
| **Packages:** niri and the Dux apps. A package that isn't on the AUR is greyed out, with the reason | **AUR helper:** an installed one, paru, yay, or none |
| ![Setting up niri](docs/screenshots/niri.png) | ![Replacing the login manager](docs/screenshots/dm.png) |
| **niri:** start Dux Shell, and turn off what it replaces | **Login:** replace your current login manager, or keep it |
| ![Review screen](docs/screenshots/review.png) | ![Installing](docs/screenshots/installing.png) |
| **Review:** nothing changes until you choose *Install now* | **Install:** live steps, a progress bar and the latest log lines |

![Finished screen](docs/screenshots/done.png)

<sub>The screenshots come from a test run with stand-in packages.</sub>

**Controls**

| Key | Action |
|---|---|
| `↑` / `↓` | Move between options (`Home` / `End` jump to the first / last) |
| `Space` | Tick or untick an item on a checklist |
| `Enter` | Continue (picks the highlighted option) |
| `Backspace` or `←` | Go back to the previous page |
| `Esc` | Quit. Nothing changes before you choose *Install now* |

**Screens**

1. **Welcome:** what it found: the `dux-shell` version in the repos, whether it runs on quickshell or dux-qt-base, your login manager, your AUR helper, and any `-git` builds from the upstream installer.
2. **Packages:** niri (with `xwayland-satellite` and the portals), Dux Search, Dux Calendar, Dux Files, Dux Icons and Dux Greeter. Before the UI opens, the installer asks the AUR which packages exist. Any that don't are greyed out.
   - Dux Shell 2.2 or later: *Remove quickshell* (ticked), for after `dux-shell` stops needing it.
   - Still on quickshell: *dux-qt-base now* (unticked), to install it ready for 2.2.
3. **Replace the -git builds:** shown only when the upstream installer left some. It lists only the ones this run replaces. Ticked ones are removed with `pacman -Rdd`, which keeps their dependencies.
4. **AUR helper:** keep an installed paru or yay, install `paru-bin` or `yay-bin`, or skip the AUR. If Dux Shell needs `dux-qt-base-bin`, you can't pick *None*.
5. **niri:**
   - start Dux Shell with niri, through `dms.service` if the package ships one, otherwise `spawn-at-startup "dms" "run"`;
   - comment out `waybar`, `mako`, `swaybg` and other programs Dux Shell replaces;
   - make Dux Files the open/save dialog for other apps. Off by default; it runs after the UI closes, because it asks before restarting the portal.

   Your `config.kdl` is backed up first, and checked with `niri validate` afterwards.
6. **Login:** shown only with Dux Greeter and an active gdm, sddm or lightdm: replace it with greetd, or keep it.
7. **Review:** install, go back and change your choices, or quit. With `--dry-run`, *Show the plan* lists the commands instead of running them.
8. **Install:** each step is shown as it runs. Keys are ignored during this step so it can't be stopped halfway. AUR packages are built without showing the PKGBUILDs. Use `--no-tui` to review them.
9. **Done:** commands worth knowing, any notes, and an offer to reboot into Dux Greeter.

If something fails, the installer shows the last lines of the log. The full log is at `/tmp/dux-install.log`.

## Dux Shell 2.2: dux-qt-base replaces quickshell

Before the UI opens, the script reads the `dux-shell` package from a freshly synced copy of the package databases, the way `checkupdates` does, without a partial `-Sy` on your real ones.

- **2.2 or later, or depends on `dux-qt-base`:** it installs `dux-qt-base` from the repos if it's there, otherwise `dux-qt-base-bin` from the AUR. If there's no `-bin` package, it uses `dux-qt-base-git`. The order matters, because pacman can't fetch an AUR dependency itself:
  1. `pacman -Syu` with `dux-shell` held back
  2. dux-qt-base
  3. `dux-shell`
  4. the other AUR packages

  Afterwards it removes quickshell if you left that ticked and nothing else needs it.
- **Still on quickshell:** quickshell stays, and you can install dux-qt-base early.

Reboot when it finishes. To use Dux Icons, pick it in Dux Shell under Settings → Appearance → Icons.
