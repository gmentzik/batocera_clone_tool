#!/bin/bash
# ==============================================================================
# clone-systems.sh
#
# Copy chosen systems (and the system settings and customisations) from the big Batocera
# /userdata to a second, smaller USB stick that has a fresh Batocera on it.
#
# Run it on the MAIN Batocera, with the small stick plugged into a free USB port:
#     bash /userdata/clone-tools/clone-systems.sh [/media/STICK_LABEL]
#
# What it does, in order:
#   1. Finds the small stick (under /media) and shows SOURCE and DESTINATION.
#   2. When the stick was already cloned before, lists what is on it and warns.
#   3. Shows a checkbox menu of systems and folders, with sizes and a space bar.
#   4. Copies the ticked items with rsync, never deleting anything.
#   5. Writes clone-tools/clone-report.txt on the stick, so the next run knows
#      what was already copied.
#
# The source always wins: a file on the stick that differs from the source is
# replaced, even when the one on the stick is newer (for example a save).
#
# Files this script creates (so they cannot be mistaken for Batocera files):
#   - Only inside a folder named "clone-tools" at the root of the stick, never
#     inside Batocera's own folders (system, roms, bios, saves...).
#   - Every generated text file starts with a banner saying it is NOT a Batocera
#     file, that Batocera does not read it, and that it is safe to delete.
#   - The only other thing ever created is a temporary test file at the root of
#     the stick, named ".clone-tools-write-test", which is removed straight away.
#   - The "clone-tools" folder is never offered in the copy menu.
#
# Menu keys: Up/Down move | SPACE tick | p presets | a all | n none |
#            ENTER start | q quit
#
# The text is in English on purpose: the Batocera console font has no Greek glyphs.
# No "set -e" / "set -u" on purpose: this is an interactive script and a failing
# helper (e.g. tput) must not abort the menu.
# ==============================================================================


# ------------------------------------------------------------------------------
# Configuration
# ------------------------------------------------------------------------------
SRC="/userdata"                        # the big drive: where the games live
TARGET="${1:-}"                        # mount point of the small stick (auto-detected if empty)
TOOLS_DIR="clone-tools"                # the ONLY folder this script creates (also skipped by the menu)
REPORT_REL="$TOOLS_DIR/clone-report.txt"   # report file, relative to the root of the stick
MEDIA_DIR="/media"                     # where Batocera mounts extra drives
BOOT_DIR="/boot"                       # boot partition of the running Batocera
MOUNTS="/proc/mounts"                  # kernel list of mounted drives
SYS_BLOCK="/sys/class/block"           # kernel list of disks and partitions
SYS_BTRFS="/sys/fs/btrfs"              # kernel list of btrfs filesystems and their disks
BATOCERA_DIRS=(roms bios system)       # folders the first boot creates; the stick must have them
BAR_WIDTH=30                           # width of the "space used" bar in the menu
MENU_RESERVED_ROWS=10                  # screen rows kept free for the menu header and footer

# Parts of "system" that are useless on another stick and are never copied.
SYSTEM_EXCLUDES=(--exclude='system/logs/' --exclude='system/cache/')

# Presets: groups of systems that can be ticked in one go (press "p" in the menu).
# PRESET_NAMES[i] is the title, PRESET_SYSTEMS[i] the Batocera folder names
# inside /userdata/roms. "extra:NAME" means the top-level folder NAME of /userdata.
# Folders missing on the source are simply ignored. Saves are not listed here:
# they follow their system (see EXTRA_SAVES).
PRESET_NAMES=(
  "Essentials (system, BIOS, themes, decorations)"
  "Sony PlayStation (PS1 to PS4, PSP, Vita)"
  "Nintendo home consoles"
  "Nintendo handhelds"
  "Sega consoles"
  "Atari"
  "NEC / SNK / other classics"
  "Arcade"
  "Home computers"
  "All handhelds"
  "Classic 8/16-bit starter pack"
)
PRESET_SYSTEMS=(
  "extra:system extra:bios extra:themes extra:decorations"
  "psx ps2 psp pspminis psvita ps3 ps4"
  "nes famicom nes_hd 3dsen nesbrew nesh fds snes sfc snesh snes-msu1 satellaview sufami sgb sgb-msu1 n64 n64dd gamecube wii wiiu switch"
  "gb gbh gbc gbch gb2players gbc2players gba gbah nds 3ds virtualboy pokemini gameandwatch"
  "sg1000 sc3000 mastersystem megadrive megadriveh megadrive-msu genesis megadrivejp megacd segacd sega32x saturn dreamcast gamegear nomad pico beena"
  "atari2600 atari5200 atari7800 atari800 xegs atarist lynx jaguar jaguarcd"
  "pcengine pcenginecd supergrafx pcfx neogeo neogeocd ngp ngpc wswan wswanc colecovision intellivision vectrex 3do cdi channelf odyssey2 videopacplus arcadia astrocade"
  "mame fbneo neogeo neogeo64 cps1 cps2 cps3 naomi naomi2 atomiswave model1 model2 model3 stv hikaru chihiro triforce systemsp lindbergh segaringedge segaringwide segaeuropa-r namco11 namco22 namco2x6 cave3rd gaelco aleck64 megaplay daphne"
  "amiga500 amiga1200 amigacd32 amigacdtv c64 c128 c20 cplus4 zxspectrum zx81 msx1 msx2 msx2+ msxturbor amstradcpc dos x68000 x1 pc88 pc98 fmtowns apple2 apple2gs macintosh atari800 atarist bbcmicro electron samcoupe"
  "gb gbh gbc gbch gb2players gbc2players gba gbah nds 3ds psp pspminis psvita gamegear nomad lynx ngp ngpc wswan wswanc virtualboy pokemini gamecom supervision megaduck gamate gp32 arduboy ngage"
  "nes snes megadrive genesis mastersystem pcengine gb gbc gba neogeo"
)

# Ticking a system also ticks its saves: the folder of saves/ with the same name,
# plus the folders listed here (some emulators use a folder of their own).
# Folders missing on the source are simply ignored.
declare -A EXTRA_SAVES=(
  [psx]="duckstation"
  [gamecube]="dolphin-emu"
  [wii]="dolphin-emu"
  [triforce]="dolphin-emu"
  [model3]="supermodel"
  [megacd]="segacd"
  [segacd]="megacd"
  [pspminis]="psp"
  [xbox360xbla]="xbox360"
  [quake]="tyrquake"
  [quake2]="vitaquake2"
)

# Terminal styles (bold, dim, reverse, green, yellow, red, reset).
B=$'\e[1m'; D=$'\e[2m'; R=$'\e[7m'; G=$'\e[32m'; Y=$'\e[33m'; E=$'\e[31m'; N=$'\e[0m'


# ------------------------------------------------------------------------------
# Global state, filled in while the script runs
# ------------------------------------------------------------------------------
MANIFEST=""        # full path of the report file on the stick
declare -A PROTECTED_DISKS   # physical disks of the running Batocera, never written to
TARGET_PROBLEM=""  # why check_target refused a drive
FREE=0             # free space on the stick, in MB (measured once, at the start)
SRC_SUM=""         # one-line description of the source drive
DST_SUM=""         # one-line description of the stick
HAVE_RSYNC=0       # 1 when rsync exists
NATIVE_FS=0        # 1 when the stick is ext4/btrfs/xfs (keeps permissions and symlinks)

# The item list: four parallel arrays, one entry per item, same index everywhere.
labels=()          # text shown in the menu, e.g. "psx" or "(extra) system"
rels=()            # path relative to $SRC, e.g. "roms/psx" or "system"
sizes=()           # size in MB
sel=()             # 1 when ticked, 0 when not
ITEM_COUNT=0       # number of items
declare -A INDEX_OF_LABEL    # label -> index in the arrays above
declare -A SAVES_OF          # index of a system -> indexes of its saves items
declare -A SAVES_ON_STICK    # index of a saves item -> 1 when the stick has its own saves there

# What the report on the stick says was copied by earlier runs.
declare -A PREV_DATE         # rel -> date of the last copy
declare -A PREV_LABEL        # rel -> label
declare -A PREV_SIZE         # rel -> size in MB when it was last copied
declare -A PREV_FILES        # rel -> number of files when it was last copied
PREV_RELS=()                 # the rels, in the order of the report

# Result of the copy step: indexes of the items that were copied without errors.
declare -A COPIED_OK
COPY_FAILED=0                # 1 when at least one item failed

# Menu cursor and scroll position.
cursor=0
scroll_top=0
KEY=""                       # last key read by read_key


# ------------------------------------------------------------------------------
# Small helpers
# ------------------------------------------------------------------------------

# Restore the cursor when the script ends, however it ends.
trap 'tput cnorm 2>/dev/null' EXIT

die() {
  echo "${E}$*${N}"
  exit 1
}

# human <MB>  ->  "512M" or "1.5G"
human() {
  awk -v mb="$1" 'BEGIN { if (mb >= 1024) printf "%.1fG", mb / 1024; else printf "%dM", mb }'
}

# device_of <path>  ->  block device the path lives on, e.g. /dev/sda1
device_of() {
  df -P "$1" | awk 'NR==2 {print $1}'
}

# disk_summary <path>  ->  "/dev/sda1 | 1.8T total, 900G used, 900G free"
disk_summary() {
  df -Ph "$1" | awk 'NR==2 {print $1" | "$2" total, "$3" used, "$4" free"}'
}

# read_key: read one key press into $KEY.
# Arrow keys arrive as an escape sequence (ESC [ A / ESC [ B), so they need
# special handling. Result is UP, DOWN, ENTER, SPACE, ESC or the character typed.
read_key() {
  local key rest
  IFS= read -rsn1 key
  case "$key" in
    $'\e')
      read -rsn2 -t 0.1 rest
      case "$rest" in
        '[A') KEY=UP ;;
        '[B') KEY=DOWN ;;
        *)    KEY=ESC ;;
      esac ;;
    '')  KEY=ENTER ;;
    ' ') KEY=SPACE ;;
    *)   KEY="$key" ;;
  esac
}


# ------------------------------------------------------------------------------
# Step 1: find and check the destination stick
# ------------------------------------------------------------------------------

# disks_of_device <device>: print the physical disk(s) behind a device, e.g.
# /dev/sda2 -> sda, /dev/nvme0n1p1 -> nvme0n1. Fails when it cannot tell.
disks_of_device() {
  local path slave has_slaves=0
  path=$(readlink -f "$SYS_BLOCK/$(basename "$(readlink -f "$1")")")
  [ -n "$path" ] && [ -d "$path" ] || return 1
  [ -f "$path/partition" ] && path=$(dirname "$path")      # partition -> whole disk

  for slave in "$path"/slaves/*; do                        # encrypted, LVM or RAID volume
    [ -e "$slave" ] || continue
    disks_of_device "/dev/$(basename "$slave")" || return 1
    has_slaves=1
  done
  [ "$has_slaves" = 1 ] || basename "$path"
}

# is_mounted <path>: succeeds when a drive is mounted exactly there. Reads the
# kernel list, because Batocera has no working "mountpoint" command.
is_mounted() {
  local path dev mount_point rest
  path=$(readlink -f "$1")
  while read -r dev mount_point rest; do
    [ "$(printf '%b' "$mount_point")" = "$path" ] && return 0       # "\040" -> space
  done < "$MOUNTS"
  return 1
}

# protect_device <device> <where it is used>: add its physical disk(s) to
# PROTECTED_DISKS. A btrfs filesystem can span several disks: all are added.
protect_device() {
  local name members=("$1") devices member disks disk
  name=$(basename "$(readlink -f "$1")")
  for devices in "$SYS_BTRFS"/*/devices; do
    [ -e "$devices/$name" ] || continue
    for member in "$devices"/*; do members+=("/dev/$(basename "$member")"); done
  done

  for member in "${members[@]}"; do
    disks=$(disks_of_device "$member") \
      || die "Cannot tell which disk holds $2 ($member). Stopping, to protect the source."
    for disk in $disks; do PROTECTED_DISKS["$disk"]=1; done
  done
}

# find_protected_disks: collect the physical disks behind /boot, /userdata and
# anything mounted inside /userdata. Stops the script when one is unknown,
# because the source could then not be protected.
find_protected_disks() {
  local dev mount_point fs rest src_real src_found=0 boot_found=0

  # Ask df first: /userdata may be a link or a folder of a drive mounted elsewhere.
  src_real=$(readlink -f "$SRC")
  dev=$(device_of "$SRC")
  case "$dev" in /dev/*) protect_device "$dev" "$SRC"; src_found=1 ;; esac

  while read -r dev mount_point fs rest; do
    mount_point=$(printf '%b' "$mount_point")              # "\040" -> space
    case "$mount_point" in
      "$SRC"|"$src_real")     src_found=1 ;;
      "$BOOT_DIR")            boot_found=1 ;;
      "$SRC"/*|"$src_real"/*) ;;
      *)                      continue ;;
    esac

    case "$dev" in
      /dev/*) protect_device "$dev" "$mount_point" ;;
      *)
        case "$fs" in
          nfs*|cifs|smb3|tmpfs|overlay|fuse.sshfs|fuse.rclone) ;;   # network or RAM: no local disk
          *) die "Cannot tell which disk holds $mount_point ($fs). Stopping, to protect the source." ;;
        esac ;;
    esac
  done < "$MOUNTS"

  [ "$src_found" = 1 ]  || die "$SRC is not on a mounted drive. Run this on the main Batocera."
  [ "$boot_found" = 1 ] || die "$BOOT_DIR is not mounted, so the boot disk cannot be protected."
}

# check_target <path>: succeeds when the drive is a Batocera stick that is safe to
# write to. Otherwise fails, with the reason in TARGET_PROBLEM. Changes nothing.
check_target() {
  local path media dev disks disk dir entry
  path=$(readlink -f "$1")
  media=$(readlink -f "$MEDIA_DIR")

  TARGET_PROBLEM="it is not under $MEDIA_DIR"
  case "$path" in "$media"/?*) ;; *) return 1 ;; esac

  TARGET_PROBLEM="it is not a mounted drive"
  is_mounted "$path" || return 1

  dev=$(device_of "$path")
  TARGET_PROBLEM="its physical disk cannot be identified ($dev)"
  case "$dev" in /dev/*) ;; *) return 1 ;; esac
  disks=$(disks_of_device "$dev") && [ -n "$disks" ] || return 1

  for disk in $disks; do
    TARGET_PROBLEM="it is on disk $disk, which the running Batocera uses"
    [ -z "${PROTECTED_DISKS[$disk]:-}" ] || return 1
  done

  for dir in "${BATOCERA_DIRS[@]}"; do
    TARGET_PROBLEM="it has no \"$dir\" folder (boot the new stick once, so Batocera creates its folders)"
    [ -d "$path/$dir" ] || return 1
  done

  # A top-level link could lead the copy back to the source.
  for entry in "$path"/*; do
    [ -L "$entry" ] || continue
    TARGET_PROBLEM="\"$(basename "$entry")\" is a link that leads outside the stick"
    case "$(readlink -f "$entry")" in "$path"/*) ;; *) return 1 ;; esac
  done

  TARGET_PROBLEM=""
}

# pick_target: look for suitable sticks under /media. One candidate is used
# directly; several are offered as a numbered list.
pick_target() {
  local mount_point candidates=() i answer

  for mount_point in "$MEDIA_DIR"/*; do
    is_mounted "$mount_point" || continue
    if check_target "$mount_point"; then
      candidates+=("$mount_point")
    else
      echo "Skipping $mount_point: $TARGET_PROBLEM."
    fi
  done

  [ ${#candidates[@]} -gt 0 ] || die "No suitable Batocera stick found under $MEDIA_DIR. Plug it in and retry."

  if [ ${#candidates[@]} -eq 1 ]; then
    TARGET="${candidates[0]}"
    return
  fi

  echo "${B}Available drives:${N}"
  for i in "${!candidates[@]}"; do
    echo "  $((i+1))) ${candidates[$i]}  ($(df -Ph "${candidates[$i]}" | awk 'NR==2 {print $2" total, "$4" free"}'))"
  done
  read -rp "Choose: " answer
  [[ "$answer" =~ ^[0-9]+$ ]] && [ "$answer" -ge 1 ] && [ "$answer" -le ${#candidates[@]} ] \
    || die "Invalid choice."
  TARGET="${candidates[$((answer-1))]}"
}

# validate_target: refuse anything but a safe, writable Batocera stick.
# The write test comes last, after every read-only check has passed.
validate_target() {
  local probe
  [ -d "$TARGET" ] || die "Target $TARGET does not exist."
  check_target "$TARGET" || die "Refusing to use $TARGET: $TARGET_PROBLEM."
  TARGET=$(readlink -f "$TARGET")
  probe="$TARGET/.clone-tools-write-test"           # removed right away
  touch "$probe" 2>/dev/null && rm -f "$probe" || die "Target is not writable."
}

# gather_disk_info: measure both drives once; the numbers are reused all along.
gather_disk_info() {
  MANIFEST="$TARGET/$REPORT_REL"
  FREE=$(df -Pm "$TARGET" | awk 'NR==2 {print $4}')
  SRC_SUM=$(disk_summary "$SRC")
  DST_SUM=$(disk_summary "$TARGET")
}


# ------------------------------------------------------------------------------
# Step 2: show SOURCE and DESTINATION and ask for confirmation
# ------------------------------------------------------------------------------

# show_disk <title> <path>: print device, filesystem and sizes of one drive.
show_disk() {
  local dev total used free fs
  read -r dev total used free < <(df -Ph "$2" | awk 'NR==2 {print $1, $2, $3, $4}')
  fs=$(awk -v d="$dev" '$1==d {print $3; exit}' /proc/mounts)
  echo "${B}$1${N}"
  echo "  Path:   $2"
  echo "  Device: $dev  (${fs:-unknown fs})"
  echo "  Size:   $total total, $used used, $free free"
}

confirm_paths() {
  local answer
  clear
  echo "${B}=== CONFIRM SOURCE AND DESTINATION ===${N}"
  echo
  show_disk "SOURCE (data is READ from here)" "$SRC"
  echo
  echo "              |"
  echo "              v"
  echo
  show_disk "DESTINATION (data is WRITTEN here)" "$TARGET"
  echo
  echo "${Y}Only the items you tick next are copied from SOURCE to DESTINATION.${N}"
  echo "${Y}Nothing is deleted on either drive (same-name files on the destination are replaced).${N}"
  echo
  read -rp "Is this correct? Continue? [y/N] " answer
  [[ "$answer" =~ ^[Yy]$ ]] || exit 0
  echo
}


# ------------------------------------------------------------------------------
# Step 3: warn when the stick was cloned before
#
# Source files replace the ones on the stick. That is what a fresh stick needs
# (your batocera.conf and settings override the defaults), but on a stick in use
# it also replaces newer saves and settings.
# ------------------------------------------------------------------------------

# load_previous_report: read the ITEM lines of the report left on the stick by
# an earlier run. Line format:  ITEM|label|path|last copied|MB|files
load_previous_report() {
  local tag label rel date size_mb files
  [ -f "$MANIFEST" ] || return
  while IFS='|' read -r tag label rel date size_mb files; do
    [ "$tag" = "ITEM" ] && [ -n "$rel" ] || continue
    [[ "$size_mb" =~ ^[0-9]+$ ]] || size_mb=0        # the file may have been edited by hand
    [[ "$files" =~ ^[0-9]+$ ]] || files=0
    [ -n "${PREV_DATE[$rel]:-}" ] || PREV_RELS+=("$rel")
    PREV_DATE["$rel"]="$date"
    PREV_LABEL["$rel"]="$label"
    PREV_SIZE["$rel"]="$size_mb"
    PREV_FILES["$rel"]="$files"
  done < "$MANIFEST"
}

# show_previous_items: list what earlier runs copied to the stick. Cut to the
# screen height, so the warning below it stays visible.
show_previous_items() {
  local rel note rows max shown=0 total=0 count=${#PREV_RELS[@]}
  if [ "$count" -eq 0 ]; then
    echo "The report on the stick lists no items."
    return
  fi

  rows=$(tput lines 2>/dev/null || echo 24)
  max=$(( rows - 13 ))
  [ "$max" -lt 5 ] && max=5

  echo "${B}Already cloned: $count item(s)${N}  (sizes as of the last run)"
  for rel in "${PREV_RELS[@]}"; do
    total=$(( total + PREV_SIZE["$rel"] ))
    [ "$shown" -lt "$max" ] || continue
    shown=$(( shown + 1 ))
    note=""; [ -e "$TARGET/$rel" ] || note="  ${Y}(no longer on the stick)${N}"
    printf '  %-26s %8s  %7s files   copied %s%s\n' "${PREV_LABEL[$rel]}" \
           "$(human "${PREV_SIZE[$rel]}")" "${PREV_FILES[$rel]}" "${PREV_DATE[$rel]}" "$note"
  done
  [ "$count" -gt "$shown" ] && echo "  ... and $((count - shown)) more, see $REPORT_REL on the stick"
  echo "  Total: $(human "$total")"
}

warn_if_cloned_before() {
  local answer
  [ -f "$MANIFEST" ] || return

  clear
  echo "${B}=== THIS STICK WAS CLONED BEFORE ===${N}"
  grep '^Last run:' "$MANIFEST"
  echo
  show_previous_items
  echo
  echo "${Y}Files of the items you tick will be REPLACED by the source ones, including newer${N}"
  echo "${Y}saves and settings made on the stick.${N}"
  read -rp "Continue? [y/N] " answer
  [[ "$answer" =~ ^[Yy]$ ]] || exit 0
  echo
}


# ------------------------------------------------------------------------------
# Step 4: build the list of items that can be copied
# ------------------------------------------------------------------------------

# add_item <label> <path relative to $SRC> [roms]
# Appends one item (with its size) to the list. With "roms" as third argument
# the item is skipped when it only holds Batocera's default _info.txt.
add_item() {
  local label=$1 rel=$2 kind=$3 path="$SRC/$2" size_mb

  [ -e "$path" ] || return

  if [ "$kind" = "roms" ]; then
    has_files "$path" || return
  fi

  size_mb=$(du -sm "$path" 2>/dev/null | cut -f1)
  labels+=("$label")
  rels+=("$rel")
  sizes+=("${size_mb:-0}")
  sel+=(0)
  printf '.'          # progress dot: measuring a 2 TB drive takes a while
}

# scan_items: one item per system folder in roms/, then one item per other
# top-level folder of /userdata (system, bios, themes, ...), then one item per
# folder (or loose file) in saves/. Empty folders in roms/ and saves/ are skipped.
scan_items() {
  local dir path name

  echo -n "Calculating sizes (may take a while on a big drive) "
  for dir in "$SRC"/roms/*/; do
    [ -d "$dir" ] || continue
    name=$(basename "$dir")
    add_item "$name" "roms/$name" roms
  done
  for path in "$SRC"/*; do
    name=$(basename "$path")
    [ "$name" = "roms" ] && continue
    [ "$name" = "saves" ] && continue           # listed per system below
    [ "$name" = "$TOOLS_DIR" ] && continue      # our own folder, not part of Batocera
    [ "$name" = "lost+found" ] && continue      # internal folder of ext4 drives
    add_item "(extra) $name" "$name"
  done
  for path in "$SRC"/saves/*; do
    name=$(basename "$path")
    add_item "(saves) $name" "saves/$name" roms
  done
  echo

  ITEM_COUNT=${#labels[@]}
  [ "$ITEM_COUNT" -gt 0 ] || die "Nothing to copy found in $SRC."

  # Reverse lookup used by the presets: label -> index.
  local i
  for i in "${!labels[@]}"; do
    INDEX_OF_LABEL["${labels[$i]}"]=$i
  done
  link_saves
}

# has_files <path>: succeeds when there is a real file (not just _info.txt).
has_files() {
  [ -n "$(find "$1" -type f ! -name '_info.txt' 2>/dev/null | head -n1)" ]
}

# link_saves: fill SAVES_OF and SAVES_ON_STICK. The stick itself is checked, not
# the clone report, so saves are also protected when the report was deleted.
link_saves() {
  local i name folder idx
  for i in "${!rels[@]}"; do
    case "${rels[$i]}" in
      saves/*)
        has_files "$TARGET/${rels[$i]}" && SAVES_ON_STICK[$i]=1 ;;
      roms/*)
        name=${rels[$i]#roms/}
        for folder in "$name" ${EXTRA_SAVES[$name]:-}; do
          idx=${INDEX_OF_LABEL["(saves) $folder"]:-}
          [ -n "$idx" ] && SAVES_OF[$i]="${SAVES_OF[$i]:-} $idx"
        done ;;
    esac
  done
}

# apply_default_ticks: "system" (settings and customisations) starts ticked.
apply_default_ticks() {
  local i=${INDEX_OF_LABEL["(extra) system"]:-}
  [ -n "$i" ] && sel[$i]=1
}


# ------------------------------------------------------------------------------
# Step 5: the checkbox menu
# ------------------------------------------------------------------------------

# sel_total  ->  total size in MB of the ticked items
sel_total() {
  local i total=0
  for i in "${!sel[@]}"; do
    [ "${sel[$i]}" = 1 ] && total=$((total + sizes[i]))
  done
  echo "$total"
}

# tick_all <0|1>: tick (1) or untick (0) every item. Saves the stick already has
# are never ticked here, because copying them could replace newer progress.
tick_all() {
  local i
  for i in "${!sel[@]}"; do
    [ "$1" = 1 ] && [ -n "${SAVES_ON_STICK[$i]:-}" ] && continue
    sel[$i]=$1
  done
}

# saves_in_use <index of a saves item>: succeeds when a ticked system uses it.
saves_in_use() {
  local i
  for i in "${!SAVES_OF[@]}"; do
    [ "${sel[$i]}" = 1 ] && [[ " ${SAVES_OF[$i]} " == *" $1 "* ]] && return 0
  done
  return 1
}

# set_item <index> <0|1>: tick or untick one item. The saves of a system follow
# it, except: saves the stick already has are not ticked, and saves shared with
# another ticked system stay ticked. A saves item only changes itself.
set_item() {
  local save
  sel[$1]=$2
  for save in ${SAVES_OF[$1]:-}; do
    if [ "$2" = 1 ]; then
      [ -n "${SAVES_ON_STICK[$save]:-}" ] || sel[$save]=1
    else
      saves_in_use "$save" || sel[$save]=0
    fi
  done
}

# saves_note <index>: put the remark about saves for one menu row in $note.
saves_note() {
  local save size=0 ticked=0 kept=0
  note=""
  if [ -n "${SAVES_ON_STICK[$1]:-}" ]; then
    if [ "${sel[$1]}" = 1 ]; then note="   REPLACES the saves on the stick"
    else note="   tick to replace the stick's"; fi
    return
  fi
  [ "${sel[$1]}" = 1 ] || return
  for save in ${SAVES_OF[$1]:-}; do
    if [ "${sel[$save]}" = 1 ]; then
      ticked=1; size=$((size + sizes[save]))
    elif [ -n "${SAVES_ON_STICK[$save]:-}" ]; then
      kept=1
    fi
  done
  [ "$ticked" = 1 ] && note="   + saves $(human "$size")"
  [ "$kept" = 1 ] && note="$note   saves on stick kept"
}

# usage_line: one line with a bar, the percentage, the ticked size against the
# free space of the stick and what is left. Green, yellow above 90%, red when
# the selection does not fit.
usage_line() {
  local total pct filled bar color remark
  total=$(sel_total)
  pct=$(( FREE > 0 ? total * 100 / FREE : 100 ))
  filled=$(( pct > 100 ? BAR_WIDTH : pct * BAR_WIDTH / 100 ))
  bar="$(printf '%*s' "$filled" '' | tr ' ' '#')$(printf '%*s' $((BAR_WIDTH - filled)) '' | tr ' ' '-')"

  if [ "$total" -gt "$FREE" ]; then
    color="$E"; remark="OVER by $(human $((total - FREE)))"
  elif [ "$pct" -ge 90 ]; then
    color="$Y"; remark="left: $(human $((FREE - total)))"
  else
    color="$G"; remark="left: $(human $((FREE - total)))"
  fi

  echo "${color}[${bar}] ${pct}%${N}  ${B}$(human "$total")${N} of ${B}$(human "$FREE")${N} free on destination - ${color}${remark}${N}"
}

# draw_menu: redraw the whole item list. Scrolls when the list is longer than
# the screen, and keeps the cursor row visible.
draw_menu() {
  local rows cols visible i end mark line note

  rows=$(tput lines 2>/dev/null || echo 24)
  cols=$(tput cols 2>/dev/null || echo 80)
  visible=$(( rows - MENU_RESERVED_ROWS ))
  [ "$visible" -lt 5 ] && visible=5

  [ "$cursor" -lt "$scroll_top" ] && scroll_top=$cursor
  [ "$cursor" -ge $((scroll_top + visible)) ] && scroll_top=$((cursor - visible + 1))

  printf '\e[H\e[2J'                       # clear screen, cursor to the top-left
  echo "${B}Batocera system copy${N}"
  echo "SOURCE:      $SRC  [$SRC_SUM]"
  echo "DESTINATION: $TARGET  [$DST_SUM]"
  usage_line
  echo "${D}Up/Down move | SPACE tick | p PRESETS | a all | n none | ENTER start | q quit${N}"
  echo

  end=$((scroll_top + visible))
  [ "$end" -gt "$ITEM_COUNT" ] && end=$ITEM_COUNT

  for ((i = scroll_top; i < end; i++)); do
    mark="[ ]"; [ "${sel[$i]}" = 1 ] && mark="[x]"
    line=$(printf '%s %-34s %8s' "$mark" "${labels[$i]}" "$(human "${sizes[$i]}")")
    saves_note "$i"; line="$line$note"
    # Remember what the report says about this item.
    [ -n "${PREV_DATE[${rels[$i]}]:-}" ] && line="$line   on destination, copied ${PREV_DATE[${rels[$i]}]}"
    line=${line:0:cols-1}                  # a wrapped line would break the scrolling
    if [ "$i" -eq "$cursor" ]; then echo "${R}${line}${N}"; else echo "$line"; fi
  done

  [ "$scroll_top" -gt 0 ] && echo "${D}  ... more above${N}"
  [ "$end" -lt "$ITEM_COUNT" ] && echo "${D}  ... more below${N}"
}

# ---- presets -----------------------------------------------------------------

# find_preset_item <word of PRESET_SYSTEMS>: put the index of its item in
# $preset_item, or nothing when the source does not have it.
find_preset_item() {
  local label=$1
  [[ "$label" == extra:* ]] && label="(extra) ${label#extra:}"
  preset_item=${INDEX_OF_LABEL[$label]:-}
}

# preset_info <preset index>
# Sets three globals: pi_present (items of the group that exist on the source),
# pi_ticked (how many of those are ticked) and pi_size (their total size, MB).
preset_info() {
  local system idx preset_item
  pi_present=0; pi_ticked=0; pi_size=0
  for system in ${PRESET_SYSTEMS[$1]}; do
    find_preset_item "$system"; idx=$preset_item
    [ -n "$idx" ] || continue
    pi_present=$((pi_present + 1))
    pi_size=$((pi_size + sizes[idx]))
    [ "${sel[$idx]}" = 1 ] && pi_ticked=$((pi_ticked + 1))
  done
}

# preset_apply <preset index>: tick the whole group, or untick it when it is
# already fully ticked (so the same key switches it on and off).
preset_apply() {
  local system idx preset_item new_state=1
  preset_info "$1"
  [ "$pi_present" -gt 0 ] || return
  [ "$pi_ticked" -eq "$pi_present" ] && new_state=0
  for system in ${PRESET_SYSTEMS[$1]}; do
    find_preset_item "$system"; idx=$preset_item
    [ -n "$idx" ] && set_item "$idx" "$new_state"
  done
}

# preset_menu: second screen listing the presets. Returns to the main list.
preset_menu() {
  local preset_cursor=0 count=${#PRESET_NAMES[@]} i mark line

  while true; do
    printf '\e[H\e[2J'
    echo "${B}Presets${N}  (tick or untick a whole group)"
    echo "${D}Up/Down move | ENTER or SPACE apply | b or q back to the list${N}"
    echo "${D}Saves are ticked along (not counted here), unless the stick has its own.${N}"
    usage_line
    echo

    for ((i = 0; i < count; i++)); do
      preset_info "$i"
      if   [ "$pi_present" -eq 0 ];            then mark="[-]"
      elif [ "$pi_ticked" -eq "$pi_present" ]; then mark="[x]"
      elif [ "$pi_ticked" -gt 0 ];             then mark="[~]"
      else mark="[ ]"; fi
      line=$(printf '%s %-44s %2d/%-2d items %8s' \
             "$mark" "${PRESET_NAMES[$i]}" "$pi_ticked" "$pi_present" "$(human "$pi_size")")
      if [ "$i" -eq "$preset_cursor" ]; then echo "${R}${line}${N}"; else echo "$line"; fi
    done

    echo
    echo "${D}[x] all ticked  [~] some ticked  [ ] none  [-] nothing of this group on the source${N}"

    read_key
    case "$KEY" in
      UP)            preset_cursor=$(( (preset_cursor - 1 + count) % count )) ;;
      DOWN)          preset_cursor=$(( (preset_cursor + 1) % count )) ;;
      ENTER|SPACE)   preset_apply "$preset_cursor" ;;
      ESC|b|B|q|Q)   return ;;
    esac
  done
}

# run_menu: main key loop. Leaves with ENTER; "q" quits the whole script.
run_menu() {
  tput civis 2>/dev/null                   # hide the cursor while the menu is open
  while true; do
    draw_menu
    read_key
    case "$KEY" in
      UP)    cursor=$(( (cursor - 1 + ITEM_COUNT) % ITEM_COUNT )) ;;
      DOWN)  cursor=$(( (cursor + 1) % ITEM_COUNT )) ;;
      SPACE) set_item "$cursor" $(( 1 - sel[cursor] )) ;;
      p|P)   preset_menu ;;
      a|A)   tick_all 1 ;;
      n|N)   tick_all 0 ;;
      q|Q)   echo; exit 0 ;;
      ENTER) break ;;
    esac
  done
  tput cnorm 2>/dev/null
}


# ------------------------------------------------------------------------------
# Step 6: last confirmation before anything is copied
# ------------------------------------------------------------------------------
confirm_selection() {
  local total count=0 i answer saves="" saves_mb=0 replaced=""
  total=$(sel_total)
  for i in "${!sel[@]}"; do
    [ "${sel[$i]}" = 1 ] || continue
    count=$((count + 1))
    [[ "${rels[$i]}" == saves/* ]] || continue
    saves="$saves ${rels[$i]#saves/}"
    saves_mb=$((saves_mb + sizes[i]))
    [ -n "${SAVES_ON_STICK[$i]:-}" ] && replaced="$replaced ${rels[$i]#saves/}"
  done
  [ "$count" -gt 0 ] || die "Nothing selected."

  clear
  echo "SOURCE:      $SRC  [$SRC_SUM]"
  echo "DESTINATION: $TARGET  [$DST_SUM]"
  echo
  echo "Selected $count item(s), about $(human "$total"). Free on destination: $(human "$FREE")."
  [ -n "$saves" ] && echo "Saves included ($(human "$saves_mb")):$saves"
  [ -n "$replaced" ] && echo "${Y}Warning: saves on the stick will be REPLACED, even newer ones:$replaced${N}"

  if [ "$total" -gt "$FREE" ]; then
    echo "${Y}Warning: the selection may not fit (files already on the target are counted too).${N}"
    read -rp "Continue anyway? [y/N] " answer
    [[ "$answer" =~ ^[Yy]$ ]] || exit 1
  else
    read -rp "Start copying? [Y/n] " answer
    [[ "$answer" =~ ^[Nn]$ ]] && exit 0
  fi
}


# ------------------------------------------------------------------------------
# Step 7: copy
# ------------------------------------------------------------------------------

# prepare_copy: check the tools, and note facts that decide how files are copied.
prepare_copy() {
  command -v rsync >/dev/null 2>&1 && HAVE_RSYNC=1

  if [ "$HAVE_RSYNC" != 1 ]; then
    echo "${Y}rsync not found, falling back to cp (no skip of existing files).${N}"
  fi

  # Linux filesystems keep permissions and symlinks; exFAT/FAT cannot.
  case "$(stat -f -c %T "$TARGET" 2>/dev/null)" in
    ext2/ext3|ext4|btrfs|xfs) NATIVE_FS=1 ;;
    *)                        NATIVE_FS=0 ;;
  esac
}

# warn_about_sharedevice: a copied batocera.conf may contain a "sharedevice=" line
# that points the clone at the big external drive. Warn, do not change anything.
warn_about_sharedevice() {
  local i line
  for i in "${!sel[@]}"; do
    [ "${sel[$i]}" = 1 ] && [ "${rels[$i]}" = "system" ] || continue
    line=$(grep -E '^[[:space:]]*sharedevice=' "$SRC/system/batocera.conf" 2>/dev/null | tail -n1)
    case "$line" in
      ""|*INTERNAL*|*DEFAULT*) ;;
      *) echo "${Y}Note: batocera.conf contains '$line'.${N}"
         echo "${Y}The clone may try to use the external disk. Edit that line on the clone (or remove it) before booting.${N}" ;;
    esac
  done
}

# copy_item <item index>: copy one item from $SRC to the stick. Returns 0 on success.
#   rsync -a / -rt   copy new and changed files only, never delete anything
#   --modify-window  exFAT keeps timestamps with 2 s precision
copy_item() {
  local i=$1 rel="${rels[$1]}" dst excludes=()

  dst="$TARGET/$(dirname "$rel")"
  mkdir -p "$dst" || return 1
  echo; echo "${B}>> ${labels[$i]}${N}"

  [ "$rel" = "system" ] && excludes=("${SYSTEM_EXCLUDES[@]}")

  if [ "$HAVE_RSYNC" != 1 ]; then
    cp -rf "$SRC/$rel" "$dst/"
    return
  fi

  if [ "$NATIVE_FS" = 1 ]; then
    rsync -aH "${excludes[@]}" --info=progress2 "$SRC/$rel" "$dst/"
  else
    rsync -rth --no-perms --no-owner --no-group --modify-window=2 \
          "${excludes[@]}" --info=progress2 "$SRC/$rel" "$dst/"
  fi
}

copy_selected() {
  local i
  prepare_copy
  warn_about_sharedevice

  for i in "${!sel[@]}"; do
    [ "${sel[$i]}" = 1 ] || continue
    if copy_item "$i"; then COPIED_OK[$i]=1; else COPY_FAILED=1; fi
  done
}


# ------------------------------------------------------------------------------
# Step 8: the report on the stick
#
# The file has a human-readable part and a machine-readable part (the ITEM lines).
# It keeps what earlier runs recorded and adds what this run copied, so the
# next run can show what is already on the stick.
# ------------------------------------------------------------------------------
write_report() {
  local now i rel tmp
  local -A r_label r_date r_size r_files
  local report_rels=()

  now=$(date '+%Y-%m-%d %H:%M')

  # 1) what earlier runs recorded
  for rel in "${!PREV_DATE[@]}"; do
    r_date["$rel"]="${PREV_DATE[$rel]}"
    r_label["$rel"]="${PREV_LABEL[$rel]}"
  done
  # 2) what this run copied successfully (newer date wins)
  for i in "${!COPIED_OK[@]}"; do
    r_date["${rels[$i]}"]="$now"
    r_label["${rels[$i]}"]="${labels[$i]}"
  done
  [ ${#r_date[@]} -gt 0 ] || return

  # Measure every recorded item as it is on the stick right now.
  mapfile -t report_rels < <(printf '%s\n' "${!r_date[@]}" | sort)
  for rel in "${report_rels[@]}"; do
    if [ -e "$TARGET/$rel" ]; then
      r_size["$rel"]=$(du -sm "$TARGET/$rel" 2>/dev/null | cut -f1)
      r_files["$rel"]=$(find "$TARGET/$rel" -type f 2>/dev/null | wc -l)
    else
      r_size["$rel"]=0
      r_files["$rel"]=0
    fi
  done

  mkdir -p "$TARGET/$TOOLS_DIR" || return
  tmp="$MANIFEST.tmp"          # write to a temp file first, so a crash cannot leave half a report

  {
    echo "############################################################################"
    echo "# GENERATED BY clone-systems.sh. This is NOT a Batocera file."
    echo "# Batocera does not read it. It only records what the script copied here."
    echo "# Safe to delete (the next run then starts without a history)."
    echo "############################################################################"
    echo
    echo "CLONE REPORT  (written by clone-systems.sh, safe to read, do not edit the ITEM lines)"
    echo "Last run:        $now"
    echo "Source:          $SRC  [$SRC_SUM]"
    echo "Destination:     $TARGET  [$DST_SUM]"
    echo "Destination fs:  $(stat -f -c %T "$TARGET" 2>/dev/null)"
    echo
    echo "Items copied so far (size measured on the destination now):"
    for rel in "${report_rels[@]}"; do
      printf '  %-26s %8s MB  %7s files   last copied %s\n' \
             "${r_label[$rel]}" "${r_size[$rel]}" "${r_files[$rel]}" "${r_date[$rel]}"
    done
    echo
    echo "# machine-readable (read by the next run): ITEM|label|path|last copied|MB|files"
    for rel in "${report_rels[@]}"; do
      echo "ITEM|${r_label[$rel]}|$rel|${r_date[$rel]}|${r_size[$rel]}|${r_files[$rel]}"
    done
  } > "$tmp" && mv -f "$tmp" "$MANIFEST" && echo "Report saved on destination: $REPORT_REL"
}


# ------------------------------------------------------------------------------
# Step 9: finish
# ------------------------------------------------------------------------------
finish() {
  local answer
  echo; echo "Flushing to disk..."
  sync

  if [ "$COPY_FAILED" = 0 ]; then
    echo "${G}Done.${N}"
  else
    echo "${Y}Finished with some errors (see above).${N}"
  fi

  read -rp "Unmount $TARGET now so it is safe to remove? [Y/n] " answer
  if [[ ! "$answer" =~ ^[Nn]$ ]]; then
    umount "$TARGET" && echo "Safe to remove the drive."
  fi
}


# ------------------------------------------------------------------------------
# Main
# ------------------------------------------------------------------------------
main() {
  [ -d "$SRC" ] || die "Cannot find $SRC"

  find_protected_disks
  [ -n "$TARGET" ] || pick_target
  validate_target
  gather_disk_info

  confirm_paths
  load_previous_report
  warn_if_cloned_before

  scan_items
  apply_default_ticks

  run_menu
  confirm_selection

  copy_selected
  echo; echo "Writing report on the destination..."
  write_report
  finish
}

main
