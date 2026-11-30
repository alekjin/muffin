#!/bin/sh
# Print the diskN of the designated test USB stick, or fail.
# Matches on media name AND size so a re-enumerated disk number can never
# point a destructive test at another drive.
# Usage: scripts/find-test-usb.sh "SanDisk 3.2Gen1" 123
name="$1"; gb="$2"
[ -n "$name" ] && [ -n "$gb" ] || { echo "usage: $0 <media name> <size in GB>" >&2; exit 2; }
found=""
for d in $(diskutil list external physical | awk '/^\/dev\/disk/ {sub("/dev/","",$1); print $1}'); do
  info=$(diskutil info "$d")
  media=$(echo "$info" | awk -F': *' '/Device \/ Media Name/ {print $2}')
  bytes=$(echo "$info" | awk -F'[(]' '/Disk Size/ {print $2}' | awk '{print $1}')
  size=$((bytes / 1000000000))
  removable=$(echo "$info" | awk -F': *' '/Removable Media/ {print $2}')
  if [ "$media" = "$name" ] && [ "$size" = "$gb" ] && [ "$removable" = "Removable" ]; then
    [ -z "$found" ] || { echo "more than one match" >&2; exit 1; }
    found="$d"
  fi
done
[ -n "$found" ] || { echo "test USB '$name' (${gb}GB) not found" >&2; exit 1; }
echo "$found"
