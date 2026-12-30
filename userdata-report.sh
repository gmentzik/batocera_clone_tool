#!/bin/bash
# ==============================================================================
# userdata-report.sh
#
# READ-ONLY scan of a Batocera /userdata. It writes a plain-text report that
# shows what is inside (sizes, systems, system files, symlinks, BIOS...), so
# it is clear what has to be copied to a new stick.
#
# Nothing is copied, changed or deleted. Passwords and keys are never printed.
#
# Usage:   bash userdata-report.sh [/userdata]
# Output:  <userdata>/clone-tools/userdata-report.txt
#          (from a PC: \\BATOCERA\share\clone-tools\userdata-report.txt)
#
# The report is the only file this script creates. It goes in its own folder,
# "clone-tools", never inside Batocera's folders (system, roms, bios...), and it
# starts with a banner saying it is NOT a Batocera file and is safe to delete.
#
# Scanning a 2 TB drive can take a few minutes (it measures folder sizes).
# ==============================================================================

UD="${1:-/userdata}"                         # folder to scan
TOOLS_DIR="$UD/clone-tools"                  # the only folder this script creates
OUT="$TOOLS_DIR/userdata-report.txt"         # report file

[ -d "$UD" ] || { echo "Cannot find $UD"; exit 1; }
mkdir -p "$TOOLS_DIR" || { echo "Cannot create $TOOLS_DIR"; exit 1; }


# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------

# section <title>: print a titled separator.
section() {
  printf '\n==== %s ====\n' "$1"
}

# size_mb <path>: size of a file or folder in MB.
size_mb() {
  du -sm "$1" 2>/dev/null | cut -f1
}

# list_sizes <path>...: "<MB> MB  <name>" for each existing path, biggest first.
# A trailing "/" marks folders and "(symlink)" marks links.
list_sizes() {
  local p suffix
  for p in "$@"; do
    [ -e "$p" ] || continue
    suffix=""
    [ -d "$p" ] && suffix="/"
    [ -L "$p" ] && suffix=" (symlink)"
    printf '%8s MB  %s%s\n' "$(size_mb "$p")" "$(basename "$p")" "$suffix"
  done | sort -rn
}


# ------------------------------------------------------------------------------
# Report sections
# ------------------------------------------------------------------------------

# 1. Which Batocera, and which tools the copy script can rely on.
report_system() {
  section "1. BATOCERA / SYSTEM"
  cat /usr/share/batocera/batocera.version 2>/dev/null || echo "version: unknown"
  echo "rsync:  $(command -v rsync || echo MISSING)"
  echo "bash:   $(bash --version | head -n1)"
  echo "python: $(python3 --version 2>&1)"
}

# 2. Drives and filesystem types. exFAT cannot store permissions or symlinks,
#    so the type of the stick matters for the clone.
report_drives() {
  local dev m rest
  section "2. DRIVES AND FILESYSTEMS"
  df -Th 2>/dev/null | grep -E '^Filesystem|/userdata|/media|/boot|^/dev/'
  echo
  echo "userdata is on: $(df -P "$UD" | awk 'NR==2 {print $1}')  type: $(stat -f -c %T "$UD")"
  echo "mounts under /media:"
  while read -r dev m rest; do
    m=$(printf '%b' "$m")                    # "\040" -> space
    case "$m" in /media/*) ;; *) continue ;; esac
    echo "  $m  $(stat -f -c %T "$m")  $(df -Ph "$m" | awk 'NR==2 {print $2" total, "$4" free"}')"
  done < /proc/mounts
}

# 3. Size of every top-level item (roms, bios, system, ...), biggest first.
report_top_level() {
  section "3. TOP-LEVEL FOLDERS OF USERDATA (size in MB)"
  list_sizes "$UD"/* "$UD"/.[!.]*
}

# 4. For each system: size, number of game files (without gamelist and media)
#    and whether it has a gamelist.xml.
report_roms() {
  local dir name files has_gamelist
  section "4. ROMS PER SYSTEM (size MB | files excluding gamelist/media | has gamelist.xml)"
  for dir in "$UD"/roms/*/; do
    [ -d "$dir" ] || continue
    name=$(basename "$dir")
    files=$(find "$dir" -type f \
              ! -name '_info.txt' ! -name 'gamelist.xml' \
              ! -path '*/images/*' ! -path '*/videos/*' \
              ! -path '*/media/*'  ! -path '*/manuals/*' 2>/dev/null | wc -l)
    has_gamelist=no; [ -f "$dir/gamelist.xml" ] && has_gamelist=yes
    printf '%-22s %8s MB  %7s files  gamelist:%s\n' "$name" "$(size_mb "$dir")" "$files" "$has_gamelist"
  done
}

# 5. The "system" folder: settings, scripts and customisations.
report_system_folder() {
  section "5. SYSTEM FOLDER (settings and customisations)"
  list_sizes "$UD"/system/* "$UD"/system/.[!.]*
  echo
  echo "custom.sh present:   $([ -f "$UD/system/custom.sh" ] && echo yes || echo no)"
  echo "services (names):    $(ls "$UD/system/services" 2>/dev/null | tr '\n' ' ')"
  echo "ports (names):       $(ls "$UD/roms/ports" 2>/dev/null | head -n 40 | tr '\n' ' ')"
}

# 6. Symlinks cannot be copied to an exFAT stick: list them.
report_symlinks() {
  section "6. SYMLINKS INSIDE USERDATA/SYSTEM (problem for exFAT clones)"
  find "$UD/system" -type l -printf '%p -> %l\n' 2>/dev/null | head -n 100
  echo "(count: $(find "$UD/system" -type l 2>/dev/null | wc -l))"
}

# 7. Scripts and executables (names only, contents are never shown).
report_executables() {
  section "7. EXECUTABLE FILES / SCRIPTS IN SYSTEM (names only)"
  find "$UD/system" -maxdepth 3 -type f \( -name '*.sh' -o -perm -u+x \) \
       ! -path '*/cache/*' ! -path '*/logs/*' 2>/dev/null | head -n 100
}

# 8. PlayStation BIOS files (PS1/PS2 do not run without them).
report_bios() {
  section "8. BIOS (PlayStation related, names and sizes)"
  find "$UD/bios" -maxdepth 2 -type f \
       \( -iname 'scph*' -o -iname 'ps*' -o -iname '*psx*' -o -iname 'ps2*' -o -iname 'SCP*' \) \
       -printf '%8s B  %P\n' 2>/dev/null | head -n 60
  echo "bios total files: $(find "$UD/bios" -type f 2>/dev/null | wc -l)"
}

# 9. A few settings from batocera.conf. Anything that looks like a secret
#    (key, pass, psk, secret) is filtered out.
report_conf() {
  section "9. batocera.conf (selected keys only, no passwords)"
  grep -E '^[[:space:]]*(sharedevice|system\.language|system\.timezone|system\.hostname|global\.|es\.|display\.|audio\.out)' \
       "$UD/system/batocera.conf" 2>/dev/null \
    | grep -viE 'key|pass|psk|secret' | head -n 60
}

# 10. Odds and ends: hidden items and the biggest files in "system".
report_special() {
  section "10. SPECIAL ITEMS"
  echo "Hidden top-level items:"
  ls -d "$UD"/.[!.]* 2>/dev/null
  echo "Largest 15 files in system (MB):"
  find "$UD/system" -type f ! -path '*/cache/*' -printf '%s %P\n' 2>/dev/null \
    | sort -rn | head -n 15 | awk '{printf "%8.1f MB  %s\n", $1 / 1048576, $2}'
}


# ------------------------------------------------------------------------------
# Main: run every section and save everything into one file
# ------------------------------------------------------------------------------
{
  echo "############################################################################"
  echo "# GENERATED BY userdata-report.sh. This is NOT a Batocera file."
  echo "# Batocera does not read it. It is only a read-only description of this drive."
  echo "# Safe to delete."
  echo "############################################################################"
  echo
  echo "USERDATA REPORT  -  $(date '+%Y-%m-%d %H:%M')"
  echo "Scanned path: $UD"

  report_system
  report_drives
  report_top_level
  report_roms
  report_system_folder
  report_symlinks
  report_executables
  report_bios
  report_conf
  report_special

  echo; echo "END OF REPORT"
} > "$OUT" 2>&1

echo "Report written to: $OUT"
echo "Review it before sharing (it is also at \\\\BATOCERA\\share\\clone-tools\\userdata-report.txt)."
