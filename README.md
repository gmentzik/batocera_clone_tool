# Batocera clone tools

Two small bash scripts for a Batocera setup where the system runs from one USB stick and
`/userdata` (ROMs, BIOS, saves, settings) lives on a big external drive.

The goal: build a **second, smaller Batocera stick** that holds only the systems you choose
(for example PlayStation 1 and 2) plus your system settings and customisations.

| Script | What it does | Changes anything? |
|---|---|---|
| `userdata-report.sh` | Scans `/userdata` and writes a text report of what is inside | No, read-only |
| `clone-systems.sh` | Copies the systems you tick from the big drive to the small stick | Writes to the small stick only |

Both scripts run **on the main Batocera** (the one with the big drive), from the console.

## Installation

1. Create a folder `clone-tools` in `/userdata` of the main Batocera and copy both scripts into it
   (from a PC: `\\BATOCERA\share\clone-tools\`).
2. Open a console on the machine (press F4 in EmulationStation with a keyboard, or use SSH).
3. Run a script with `bash`, for example `bash /userdata/clone-tools/clone-systems.sh`.

The scripts need only tools that Batocera already has (`bash`, `df`, `du`, `find`, `rsync`).
Their text is in English because the Batocera console font has no Greek glyphs.

---

## `userdata-report.sh`: look before you copy

Writes `/userdata/clone-tools/userdata-report.txt` (on a PC: `\\BATOCERA\share\clone-tools\userdata-report.txt`).
Run it first, so it is clear what has to be copied and what to expect.

```
bash /userdata/clone-tools/userdata-report.sh
```

The report has ten sections:

1. Batocera version, and whether `rsync` exists
2. Drives and filesystem types (exFAT, ext4...)
3. Size of every top-level folder of `/userdata`
4. Per system: size, number of game files, whether a `gamelist.xml` exists
5. The `system` folder (settings and customisations): contents, `custom.sh`, services, ports
6. Symlinks inside `system` (they cannot be copied to an exFAT stick)
7. Scripts and executable files in `system` (names only)
8. PlayStation BIOS files
9. A few settings from `batocera.conf`. Anything that looks like a secret (key, pass, psk, secret) is filtered out
10. Hidden items and the largest files in `system`

It lists names, sizes and the filtered settings above, and never the contents of your files. Look through the report before sharing it.
Scanning a 2 TB drive can take a few minutes, because it measures folder sizes.

---

## `clone-systems.sh`: copy chosen systems to the small stick

```
bash /userdata/clone-tools/clone-systems.sh [/media/STICK_LABEL]
```

The path is optional. Without it the script looks under `/media` for a suitable Batocera stick (see
[Safeguards](#safeguards)) and says why it skips any other drive. With several candidates it asks which one.

### Before the first run

1. Flash the same Batocera version as the main system onto the small stick.
2. Boot it **once**, so Batocera creates its folder structure and expands the `SHARE` partition. Shut it down.
3. Start the **main** Batocera **without** the small stick. Once it is running, plug the small stick into a
   free USB port and run the script there.
4. When the copy is done, **remove the small stick before you restart** the main Batocera. Two Batocera sticks can
   carry the same disk labels, so with both plugged in the machine might start from, or use, the wrong one.

### What happens, step by step

1. **Confirm source and destination.** A screen shows both drives (device, filesystem, total, used, free).
   Source is `/userdata` (the big drive), destination is the small stick. Nothing is copied before you answer `y`.
2. **Only if the stick was cloned before:** a list of what is already on it (size, number of files and last copy date
   of each item), and a warning that files will be replaced (see below). You have to answer `y` to go on.
3. **Pick what to copy** in a checkbox menu.
4. **Last confirmation** with the number of items and total size.
5. **Copy**, one item at a time, with progress.
6. **Report** written onto the stick, then an offer to unmount it so it is safe to remove.

### The source always wins

A file on the stick that differs from the source is **replaced**, even when the one on the stick is newer. Files that
already match are skipped. On a fresh stick this is what you want: your `batocera.conf` and settings replace the
defaults Batocera created.

You can run the script again, for example to add a system, but be careful on a stick you already play on:

- Newer **saves and settings** on the stick are replaced for the items you tick. `system` starts ticked, so untick it
  to keep the settings of the stick. Saves the stick already has are only replaced if you tick them yourself
  (see [Saves](#saves)).
- Games you deleted or renamed on the main Batocera **stay on the stick**, because nothing is ever deleted.
- The space bar counts the full size of the ticked items, including files already on the stick, so it can show
  `OVER by ...` although the new files would fit.

### The menu

| Key | Action |
|---|---|
| Up / Down | Move |
| Space | Tick or untick the item |
| `p` | Open the presets |
| `a` / `n` | Tick all (except saves the stick already has) / none |
| Enter | Continue to the copy |
| `q` | Quit without copying |

- Every system folder in `roms/` that has at least one game is listed with its size, then every other top-level
  folder of `/userdata` as `(extra) name` (`system`, `bios`, `themes`...).
  The internal ext4 folder `lost+found` is left out.
- Saves are listed last, one item per system, as `(saves) name` (for example `(saves) ps2`). They follow their system,
  see [Saves](#saves).
- A bar at the top compares the ticked size with the free space on the stick. Green is fine, yellow above 90%,
  red with `OVER by ...` when the selection does not fit.
- Items already on the stick (from the report) show `on destination, copied <date>`.

### Saves

Ticking a system also ticks its saves, and unticking it unticks them. Its row then shows `+ saves <size>`.

- **Saves already on the stick are protected.** They are not ticked for you, not even by a preset or `a`, so progress made
  on the stick is not replaced by accident. The system shows `saves on stick kept`, and the saves item shows
  `tick to replace the stick's`. Tick it yourself to replace them; the last confirmation warns you again.
- **To leave saves out,** untick the `(saves)` item after ticking the system.
- **Some emulators use a folder of their own,** for example `duckstation` for PS1 and `dolphin-emu` for GameCube and Wii.
  The script knows the common ones; edit `EXTRA_SAVES` at the top of the script to add more.
- **PS Vita games are installed inside `(saves) psvita`.** Without it they probably do not start, and it can be large.
- **Flatpak ports** need `(saves) flatpak` as well. It is not ticked with `ports`, because it can be large, and copied
  Flatpak apps are untested.
- **If a copy was interrupted,** partly copied saves count as already on the stick. Tick them yourself to finish them.

### Presets

Press `p` to tick a whole group at once. Enter or Space on a group ticks it, and again unticks it.
Groups: Essentials, Sony PlayStation, Nintendo home consoles, Nintendo handhelds, Sega consoles, Atari,
NEC / SNK / other classics, Arcade, Home computers, All handhelds, Classic 8/16-bit starter pack.
**Essentials** ticks `system`, `bios`, `themes` and `decorations`, so the stick looks and works like the main Batocera.
Presets also tick the saves of their systems, unless the stick already has its own.
Only folders that exist on the source are counted. The groups use Batocera's folder names
(for example PS1 is `psx`, not `ps1`); edit `PRESET_NAMES` and `PRESET_SYSTEMS` at the top of the script to change them.

### The report on the stick

After a copy the script writes `clone-tools/clone-report.txt` on the stick. It records the date of the last
run, source and destination, and for every item copied so far its size, file count and last copy date.
Each run **adds to** what earlier runs recorded. The next run reads it to list what was already cloned and to warn you.
If you re-flash the stick the report is lost too.

### Safeguards

- **Never deletes** anything on either drive.
- Accepts only a writable, mounted drive under `/media` as destination.
- Refuses any partition on a **physical disk the running Batocera uses**: the one with `/boot`, the one with
  `/userdata`, and any disk mounted inside `/userdata`. If it cannot identify those disks, it stops.
- Requires the `roms`, `bios` and `system` folders at the root of the destination. Batocera creates them on the first
  boot, so other USB drives, the stick's own boot partition and a stick that was never booted are refused.
- Skips `system/logs` and `system/cache`.
- On exFAT/FAT sticks it copies without permissions and symlinks. On ext4/btrfs/xfs it keeps both.
- Warns when the copied `batocera.conf` has a `sharedevice=` line pointing at another drive, because the clone
  might then look for the big drive. It only warns, it does not edit the file.

---

## Files the scripts create

The scripts are built so that nothing they generate can be mistaken for a Batocera file.

| File | Where | Created by |
|---|---|---|
| `userdata-report.txt` | `/userdata/clone-tools/` on the main Batocera | `userdata-report.sh` |
| `clone-report.txt` | `clone-tools/` at the root of the small stick | `clone-systems.sh` |
| `.clone-tools-write-test` | root of the small stick, removed right away | `clone-systems.sh` (checks the stick is writable) |

- Everything lives in a separate folder named `clone-tools`. Nothing is written inside Batocera's own folders
  (`system`, `roms`, `bios`, `saves`...), and no Batocera file is ever modified.
- Every generated text file starts with a banner that says it is **not a Batocera file**, that Batocera does not
  read it, and that it is safe to delete.
- `clone-tools` is never shown in the copy menu, so it is not copied to the stick by accident. The stick gets its
  own `clone-report.txt`, not a copy of the main drive's files.
- Deleting `clone-tools` is always safe. The only loss is the copy history, so the next run does not warn that the stick was cloned before.

---

## Things to know

- **Which filesystem?** Batocera's `userdata`/`SHARE` partition is **ext4 by default**. It is exFAT (or btrfs) only
  if someone formatted it that way (System settings > Developer > Format a disk). The scripts detect the filesystem
  of the stick on their own, and `userdata-report.sh` section 2 shows what each of your drives uses.
  ext4 keeps permissions and symlinks, but Windows cannot read it, so use the network share (`\\BATOCERA\share`).
- **Symlinks on exFAT.** They are not copied. Run `userdata-report.sh` and check section 6. If your build or add-ons rely
  on symlinks, an ext4 or btrfs stick is the safer choice.
- **Collections and favourites.** Custom collections live in `system` and favourites in each system's gamelist,
  so they travel with the clone. Games of systems you did not copy simply do not show; they reappear after you copy
  that system too.
- **Clean-up utilities.** If they remove entries for missing files, avoid running them on the clone until
  it holds all the systems you want. Otherwise they may drop entries from your collections.
- **Testing status.** `userdata-report.sh` has run on a real Batocera 44. `clone-systems.sh` was tested on Linux with real
  `rsync` and disk images, but not yet on a real Batocera. Try a small system first. If an error appears, note the exact message.
