#!/bin/sh
# Wallpaper on all outputs, current choice in ~/.local/state/wallpaper.
# Docked at home (three 16:9 monitors side by side) a 48:9 picture is cut into
# one part per monitor. It is remembered in ~/.local/state/wallpaper-wide, so
# the normal choice in ~/.local/state/wallpaper stays as it was.
#   wallpaper.sh            pick with fuzzel and apply
#   wallpaper.sh <image>    apply (a 48:9 image is remembered as the wide one)
#   wallpaper.sh --restore  apply what is remembered (login and monitor hotplug)
dir="$HOME/Pictures/Wallpapers"
state="$HOME/.local/state/wallpaper"
wide_state="$HOME/.local/state/wallpaper-wide"
cache_dir="$HOME/.cache/wallpaper"
# Active outputs, sorted left to right: name x y logical-width logical-height.
# Rotation swaps the sides; scale turns the pixel size into layout size.
# shellcheck disable=SC2016 # jq program, not shell
monitor_rows='[.[] | select(.disabled != true and ((.mirrorOf // "none") == "none"))] | sort_by(.x)
  | .[] | (if (.transform // 0) % 2 == 1 then [.height, .width] else [.width, .height] end) as [$w, $h]
  | [.name, .x, .y, (($w / (.scale // 1)) | round), (($h / (.scale // 1)) | round)] | join(" ")'

# True if width:height is within 2 % of n:d (16 9 or 48 9). Integer maths only.
near_ratio() { # $1 width, $2 height, $3 n, $4 d
  case "$1" in '' | *[!0-9]*) return 1 ;; esac
  case "$2" in '' | *[!0-9]*) return 1 ;; esac
  skew=$(($4 * $1 - $3 * $2))
  [ "$skew" -ge 0 ] || skew=$((0 - skew))
  [ $((skew * 50)) -lt $(($3 * $2)) ]
}

# Sets dock: 0 docked, 1 not docked, 2 unknown (hyprctl or jq missing or failed,
# and then everything behaves as before). Docked = exactly three active non-eDP
# outputs, 16:9 after rotation, same height, next to each other. Sets dock_names
# (left to right) and dock_internal (active eDP panels).
read_dock() {
  dock=2
  dock_names=
  dock_internal=
  command -v hyprctl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || return 0
  # Check hyprctl's own status: jq exits 0 on empty input, which would read as "not docked".
  mon=$(hyprctl -j monitors 2>/dev/null) && [ -n "$mon" ] || return 0
  rows=$(printf '%s\n' "$mon" | jq -r "$monitor_rows") || return 0
  dock_internal=$(printf '%s\n' "$rows" | grep '^eDP-' | cut -d' ' -f1)
  rows=$(printf '%s\n' "$rows" | grep -v '^eDP-')
  dock=1
  [ "$(printf '%s\n' "$rows" | grep -c .)" -eq 3 ] || return 0
  names=
  px=
  py=
  pw=
  while read -r name x y w h; do
    near_ratio "$w" "$h" 16 9 || return 0
    if [ -n "$px" ] && { [ "$y" -ne "$py" ] || [ "$x" -ne $((px + pw)) ]; }; then return 0; fi
    names="$names $name"
    px=$x
    py=$y
    pw=$w
  done <<EOF
$rows
EOF
  dock=0
  dock_names=${names# }
}

# Prints the 48:9 pictures in the folder. One magick call reads every header;
# a broken or non-image file just prints nothing.
wide_files() {
  find "$dir" -maxdepth 1 -type f -exec magick identify -ping -format '%w %h %i\n' {} + 2>/dev/null |
    while read -r w h f; do near_ratio "$w" "$h" 48 9 && printf '%s\n' "$f"; done
}

# True if the picture is 48:9. Reads only the header.
is_wide() { # $1: picture
  dims=$(magick identify -ping -format '%w %h\n' "$1" 2>/dev/null | head -n 1)
  near_ratio "${dims%% *}" "${dims#* }" 48 9
}

# Picker: wide pictures are only offered when docked. Sets picked.
pick_file() {
  all=$(find "$dir" -maxdepth 1 -type f 2>/dev/null | sort)
  if [ "$dock" = 1 ]; then
    wide=$(wide_files)
    [ -z "$wide" ] || all=$(printf '%s\n' "$all" | grep -vxF -e "$wide")
  fi
  choice=$(printf '%s\n' "$all" | sed 's|.*/||' | fuzzel --dmenu --prompt 'wallpaper> ') || return 1
  [ -n "$choice" ] || return 1
  picked="$dir/$choice"
}

# Writes the three parts of a wide picture to the cache; sets parts_key.
# Parts are reused while path and mtime stay the same; other parts are removed.
split_wide() { # $1: wide picture
  [ -f "$1" ] || return 1
  mtime=$(stat -c %Y -- "$1") || return 1
  parts_key=$(printf '%s\n%s\n' "$1" "$mtime" | cksum | cut -d' ' -f1)
  mkdir -p "$cache_dir" || return 1
  if ! [ -s "$cache_dir/wide-$parts_key-1.png" ] || ! [ -s "$cache_dir/wide-$parts_key-2.png" ] ||
    ! [ -s "$cache_dir/wide-$parts_key-3.png" ]; then
    make_parts "$1" || return 1
  fi
  for f in "$cache_dir"/wide-*; do
    case $f in "$cache_dir/wide-$parts_key-"*) ;; *) rm -f -- "$f" ;; esac
  done
}

# Lossless PNG parts, so the cut costs no quality. Written under a temporary
# name and renamed, so a half-written part is never reused.
make_parts() { # $1: wide picture
  dims=$(magick identify -ping -format '%w %h\n' "$1" 2>/dev/null | head -n 1)
  w=${dims%% *}
  h=${dims#* }
  near_ratio "$w" "$h" 48 9 || return 1
  i=0
  while [ "$i" -lt 3 ]; do
    x0=$((i * w / 3))
    x1=$(((i + 1) * w / 3))
    part="$cache_dir/wide-$parts_key-$((i + 1)).png"
    if ! magick "$1" -crop "$((x1 - x0))x$h+$x0+0" +repage "$part.tmp.png" 2>/dev/null; then
      rm -f "$part.tmp.png"
      return 1
    fi
    mv -f "$part.tmp.png" "$part" || return 1
    i=$((i + 1))
  done
}

# One swaybg for the given outputs. The output options are per -o block.
# swaybg cannot adopt outputs added after start, so it is restarted for each
# apply; the new one draws on top of the old one, so there is no gap.
restart_swaybg() {
  # On NixOS the program is a wrapper and its process is called .swaybg-wrapped.
  old=$(pgrep -u "$(id -u)" -x 'swaybg|\.swaybg-wrapped')
  setsid swaybg "$@" 9>&- &
  sleep 1
  # Unquoted on purpose: pgrep may print several pids, one per line.
  # shellcheck disable=SC2086
  [ -z "$old" ] || kill $old
}

# Docked: one part per monitor (left to right), and the normal choice on eDP.
# False if the cut fails, so the caller falls back to the normal choice.
apply_wide() { # $1: wide picture
  split_wide "$1" || return 1
  set --
  i=0
  for name in $dock_names; do
    i=$((i + 1))
    set -- "$@" -o "$name" -m fill -i "$cache_dir/wide-$parts_key-$i.png"
  done
  normal=$(cat "$state" 2>/dev/null)
  for name in $dock_internal; do
    [ -f "$normal" ] && set -- "$@" -o "$name" -m fill -i "$normal"
  done
  restart_swaybg "$@"
}

# Shows the remembered choice. $1 is shown only when there is no normal choice.
show_current() { # $1: fallback picture
  if [ "$dock" = 0 ] && [ -s "$wide_state" ] && apply_wide "$(cat "$wide_state")"; then
    return 0
  fi
  picture=$1
  [ -s "$state" ] && picture=$(cat "$state")
  [ -n "$picture" ] && [ -f "$picture" ] || return 0
  restart_swaybg -m fill -i "$picture"
}

# Wide pictures go only to wallpaper-wide. A normal one replaces the normal
# choice and, when docked, the wide one. Not docked, the wide one is kept.
record_choice() { # $1: picture
  mkdir -p "${state%/*}"
  if [ "$dock" != 2 ] && is_wide "$1"; then
    printf '%s\n' "$1" > "$wide_state"
    return 0
  fi
  printf '%s\n' "$1" > "$state"
  if [ "$dock" = 0 ]; then rm -f "$wide_state"; fi
  return 0
}

if [ "$#" -eq 0 ]; then
  read_dock
  pick_file || exit 0
  set -- "$picked"
fi

# Several monitor events can call this at once: one call at a time, and each
# reads the monitor layout only after getting the lock, so the last sees the final one.
exec 9> "${XDG_RUNTIME_DIR:-/tmp}/wallpaper.lock"
flock 9
read_dock

if [ "$1" = --restore ]; then
  show_current ""
  exit 0
fi

[ -f "$1" ] || exit 1
record_choice "$1"
show_current "$1"
