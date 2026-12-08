#!/usr/bin/env bash
# Read-only macOS disk usage scanner for the mac-disk-cleanup skill.
# The only files it writes are its own scan snapshots under $STATE_DIR (disable with --no-save).
set -uo pipefail

QUICK=0
ONLY_ROOTS=0
SAVE=1
ROOTS=""
MIN_ARTIFACT_MB=50
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/mac-disk-cleanup"
KEEP_SNAPSHOTS=12

usage() {
  cat <<'EOF'
Usage: scan_disk.sh [--quick | --only-roots] [--roots DIR[:DIR...]] [--no-save] [--help]

Read-only macOS disk usage scanner. Never modifies, moves, or deletes user files.

Options:
  --quick          Skip the regenerable build-artifact search under dev roots
  --roots LIST     Colon-separated dev roots to search for build artifacts
                   (default: existing ones among ~/Playground ~/src ~/dev ~/code
                   ~/Projects ~/Developer ~/work ~/repos ~/ghq)
  --only-roots     Only df and the build-artifact table for --roots (seconds, not a minute);
                   use when the user limited the scope to specific folders
  --no-save        Do not save a snapshot for next-run comparison
  --help           Show this help message and exit

Snapshots and the cleanup log live in ~/.local/state/mac-disk-cleanup/.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --quick) QUICK=1 ;;
    --no-save) SAVE=0 ;;
    --only-roots) ONLY_ROOTS=1 ;;
    --roots)
      shift
      ROOTS="${1:-}"
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

START_TS=$(date +%s)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/scan_disk.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

section() {
  printf '\n=== %s ===\n' "$1"
}

# Input: "kb<TAB>path" lines. Output: human size, path.
humanize() {
  awk -F'\t' '
    function h(k) {
      if (k >= 1048576) return sprintf("%6.1fG", k / 1048576)
      if (k >= 1024) return sprintf("%6.0fM", k / 1024)
      return sprintf("%6dK", k)
    }
    { printf "%s  %s\n", h($1), $2 }'
}

# Direct children of $1 from the home scan, largest first.
children() {
  local parent="$1" n="$2"
  awk -F'\t' -v p="$parent/" '
    index($2, p) == 1 && index(substr($2, length(p) + 1), "/") == 0 { print }
  ' "$TMP/home.tsv" | sort -t$'\t' -k1,1nr | head -n "$n" | humanize
}

if [ "$ONLY_ROOTS" -eq 1 ] && [ -z "$ROOTS" ]; then
  echo "--only-roots requires --roots" >&2
  exit 2
fi

# Expand a leading ~ in each root: the shell does not expand ~ after ':' in "--roots ~/a:~/b".
if [ -n "$ROOTS" ]; then
  expanded=""
  IFS=':' read -r -a _roots <<< "$ROOTS"
  for r in "${_roots[@]}"; do
    case "$r" in
      "~") r="$HOME" ;;
      "~/"*) r="$HOME/${r#\~/}" ;;
    esac
    if [ -d "$r" ]; then
      expanded="${expanded:+$expanded:}$r"
    else
      echo "Warning: root not found, skipped: $r" >&2
    fi
  done
  ROOTS="$expanded"
  if [ -z "$ROOTS" ]; then
    echo "No valid --roots directories." >&2
    exit 2
  fi
fi

if [ -z "$ROOTS" ]; then
  for d in "$HOME/Playground" "$HOME/src" "$HOME/dev" "$HOME/code" "$HOME/Projects" \
           "$HOME/Developer" "$HOME/work" "$HOME/repos" "$HOME/ghq"; do
    [ -d "$d" ] && ROOTS="${ROOTS:+$ROOTS:}$d"
  done
fi

# --- Heavy scans in parallel (each tree is traversed exactly once) ---
if [ "$ONLY_ROOTS" -eq 0 ]; then
  du -k -d 4 "$HOME" 2>/dev/null > "$TMP/home.tsv" &
  du -k -d 4 /private/var/folders 2>/dev/null > "$TMP/varfolders.tsv" &
  du -k -d 0 /Applications /opt/homebrew /Library /Users/Shared /private/var/vm /private/var/log \
    2>/dev/null > "$TMP/system.tsv" &
fi

if [ "$QUICK" -eq 0 ] && [ -n "$ROOTS" ]; then
  (
    IFS=':'
    for root in $ROOTS; do
      [ -d "$root" ] || continue
      # Prune .git and stop descending at the first artifact dir so nested node_modules are not double counted.
      find "$root" \( -name .git -prune \) -o \( -type d \( \
          -name node_modules -o -name target -o -name .venv -o -name venv -o -name .next \
          -o -name .nuxt -o -name .svelte-kit -o -name .turbo -o -name .parcel-cache \
          -o -name .gradle -o -name .build -o -name DerivedData -o -name .tox \
          -o -name .mypy_cache -o -name .browsers -o -name dist -o -name build -o -name coverage \
        \) -prune -print0 \) 2>/dev/null
    done | xargs -0 -P 4 -n 20 du -sk 2>/dev/null > "$TMP/artifacts.tsv"
  ) &
fi

wait

report_artifacts() {
  if [ "$QUICK" -eq 0 ]; then
    section "Regenerable Build Artifacts (${MIN_ARTIFACT_MB} MB+, top 40)"
    if [ -z "$ROOTS" ]; then
      echo "(no dev roots found; pass --roots)"
    elif [ ! -s "$TMP/artifacts.tsv" ]; then
      echo "(none found under $ROOTS)"
    else
      echo "Roots: $ROOTS"
      printf '%7s  %-12s %-8s %-9s %-10s %s\n' SIZE KIND IGNORED WORKTREE MODIFIED PATH
      awk -F'\t' -v min=$((MIN_ARTIFACT_MB * 1024)) '$1 >= min' "$TMP/artifacts.tsv" \
        | sort -t$'\t' -k1,1nr | head -n 40 > "$TMP/artifacts_top.tsv"
      total_kb=0
      while IFS=$'\t' read -r kb p; do
        total_kb=$((total_kb + kb))
        name=$(basename "$p")
        parent=$(dirname "$p")
        kind="$name"
        if [ "$name" = "target" ]; then
          if [ -f "$p/CACHEDIR.TAG" ] || [ -f "$parent/Cargo.toml" ]; then kind="cargo-target"; else kind="target(?)"; fi
        elif [ "$name" = "venv" ] && [ ! -f "$p/pyvenv.cfg" ]; then
          kind="venv(?)"
        fi
        ignored="-"
        worktree="-"
        top=$(git -C "$parent" rev-parse --show-toplevel 2>/dev/null || true)
        if [ -n "$top" ]; then
          if git -C "$top" check-ignore -q "$p" 2>/dev/null; then ignored="yes"; else ignored="NO"; fi
          if [ -f "$top/.git" ]; then worktree="linked"; else worktree="main"; fi
        fi
        mod=$(stat -f '%Sm' -t '%Y-%m-%d' "$p" 2>/dev/null || echo "?")
        size=$(printf '%s\t%s\n' "$kb" "" | humanize | awk '{print $1}')
        printf '%7s  %-12s %-8s %-9s %-10s %s\n' "$size" "$kind" "$ignored" "$worktree" "$mod" "$p"
      done < "$TMP/artifacts_top.tsv"
      printf 'Total of listed: %s\n' "$(printf '%s\t%s\n' "$total_kb" "" | humanize | awk '{print $1}')"
      echo "IGNORED=NO means git tracks it or it is not in .gitignore: do not treat as regenerable without checking."
    fi
  fi
}

# --- Report ---
section "Disk Free Space (/System/Volumes/Data)"
df -h /System/Volumes/Data 2>/dev/null || df -h /
diskutil info / 2>/dev/null | grep -E 'Container (Total|Free) Space' | sed 's/(exactly.*//' || true
echo "Note: Finder's 'available' includes purgeable space; df Avail and diskutil Container Free can differ by several GB."

if [ "$ONLY_ROOTS" -eq 1 ]; then
  report_artifacts
  printf '\n(scan took %ss)\n' "$(( $(date +%s) - START_TS ))"
  exit 0
fi

section "Time Machine Local Snapshots"
tmutil listlocalsnapshots / 2>/dev/null | tail -n +2 || true

section "Home Top 25 ($HOME)"
awk -F'\t' -v p="$HOME" '$2 == p' "$TMP/home.tsv" | humanize
children "$HOME" 25

section "System / Homebrew / Shared / Var"
{ cat "$TMP/system.tsv"; awk -F'\t' '$2 == "/private/var/folders"' "$TMP/varfolders.tsv"; } \
  | sort -t$'\t' -k1,1nr | humanize

section "Library Top 15"
children "$HOME/Library" 15

section "Application Support Top 15"
children "$HOME/Library/Application Support" 15

section "Library Caches Top 15"
children "$HOME/Library/Caches" 15

section "Dot Cache Top 10"
children "$HOME/.cache" 10

section "Dot Local Share Top 10"
children "$HOME/.local/share" 10

section "/private/var/folders: 1 GB+ entries (largest first)"
awk -F'\t' '$1 >= 1048576 && $2 != "/private/var/folders"' "$TMP/varfolders.tsv" \
  | sort -t$'\t' -k1,1nr | head -n 15 | humanize

section "Well-known Heavy Spots (only those present, 100 MB+)"
while IFS= read -r rel; do
  p="$HOME/$rel"
  [ -e "$p" ] || continue
  kb=$(awk -F'\t' -v p="$p" '$2 == p { print $1; exit }' "$TMP/home.tsv")
  if [ -z "$kb" ]; then
    printf '   ?      %s  (unreadable: grant Full Disk Access to the terminal to measure)\n' "$p" >> "$TMP/unreadable.txt"
  elif [ "$kb" -ge 102400 ]; then
    printf '%s\t%s\n' "$kb" "$p" >> "$TMP/spots.tsv"
  fi
done <<'EOF'
.Trash
Library/Developer/Xcode/DerivedData
Library/Developer/Xcode/Archives
Library/Developer/Xcode/iOS DeviceSupport
Library/Developer/CoreSimulator
Library/Application Support/MobileSync/Backup
Library/Containers/com.docker.docker
.orbstack
.colima
.lima
.ollama
.lmstudio
Library/Application Support/Claude/vm_bundles
Library/Messages/Attachments
Library/Mail
Library/Application Support/com.apple.wallpaper/aerials
.local/share/mise/installs
.rustup/toolchains
.cargo/registry
.gradle/caches
.m2/repository
go/pkg/mod
.npm
.bun/install/cache
.cache/uv
.cache/huggingface
Library/Caches/ms-playwright
Library/Caches/Homebrew
Library/Caches/Mozilla.sccache
EOF
[ -s "$TMP/spots.tsv" ] && sort -t$'\t' -k1,1nr "$TMP/spots.tsv" | humanize
[ -s "$TMP/unreadable.txt" ] && cat "$TMP/unreadable.txt"

report_artifacts

section "Unaccounted Usage"
used_kb=$(df -k /System/Volumes/Data 2>/dev/null | awk 'NR==2 {print $3}')
home_kb=$(awk -F'\t' -v p="$HOME" '$2 == p { print $1; exit }' "$TMP/home.tsv")
sys_kb=$(awk -F'\t' '{ s += $1 } END { print s + 0 }' "$TMP/system.tsv")
vf_kb=$(awk -F'\t' '$2 == "/private/var/folders" { print $1; exit }' "$TMP/varfolders.tsv")
other_kb=$(( ${used_kb:-0} - ${home_kb:-0} - ${sys_kb:-0} - ${vf_kb:-0} ))
printf '%s\t%s\n' "$other_kb" "df Used minus measured dirs (other users, system data, unreadable dirs, APFS clone sharing)" | humanize

if command -v brew >/dev/null 2>&1; then
  section "Homebrew Services"
  brew services list 2>/dev/null || true
fi

# --- Snapshot and comparison with the previous run ---
snapshot_file="$TMP/snapshot.tsv"
{
  awk -F'\t' -v h="$HOME" '
    { rel = substr($2, length(h) + 2); n = gsub("/", "/", rel) }
    $2 == h || n <= 2 { print }' "$TMP/home.tsv"
  cat "$TMP/system.tsv"
  awk -F'\t' '$2 == "/private/var/folders"' "$TMP/varfolders.tsv"
} > "$snapshot_file"

prev=""
if [ -d "$STATE_DIR" ]; then
  prev=$(ls -1 "$STATE_DIR"/snapshot-*.tsv 2>/dev/null | tail -n 1 || true)
fi

section "Change Since Previous Scan"
if [ -n "$prev" ]; then
  echo "Previous: $(basename "$prev" .tsv | sed 's/snapshot-//')"
  awk -F'\t' '
    NR == FNR { old[$2] = $1; next }
    ($2 in old) { d = $1 - old[$2]; if (d >= 512000 || d <= -512000) printf "%d\t%s\n", d, $2 }
  ' "$prev" "$snapshot_file" | sort -t$'\t' -k1,1nr | head -n 15 \
    | awk -F'\t' '{ s = ($1 >= 0) ? "+" : "-"; k = ($1 >= 0) ? $1 : -$1;
        printf "%s%.1fG  %s\n", s, k / 1048576, $2 }'
  echo "(only changes of 500 MB+ are shown; parent dirs include their children)"
else
  echo "(no previous snapshot)"
fi

if [ -f "$STATE_DIR/cleanup-log.md" ]; then
  section "Last Cleanup Log Entry"
  awk '/^## /{buf=""} {buf = buf $0 "\n"} END {printf "%s", buf}' "$STATE_DIR/cleanup-log.md"
fi

if [ "$SAVE" -eq 1 ]; then
  mkdir -p "$STATE_DIR"
  cp "$snapshot_file" "$STATE_DIR/snapshot-$(date +%Y%m%d-%H%M%S).tsv"
  count=$(ls -1 "$STATE_DIR"/snapshot-*.tsv 2>/dev/null | wc -l | tr -d ' ')
  if [ "$count" -gt "$KEEP_SNAPSHOTS" ]; then
    ls -1 "$STATE_DIR"/snapshot-*.tsv | head -n $((count - KEEP_SNAPSHOTS)) \
      | while IFS= read -r old; do rm -f "$old"; done
  fi
fi

printf '\n(scan took %ss)\n' "$(( $(date +%s) - START_TS ))"
