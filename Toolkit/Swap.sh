#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
stage=${1:-$(cd "$(dirname "$0")" && pwd)}
pid=${2:-0}
target=${3:-"$HOME/Applications/Aureyx Toolkit.app"}
app="$stage/Aureyx Toolkit.app"
backup="$stage/Previous.app"
fail(){
 echo "Update stopped: $1" >&2
 if [[ "$pid" != 0 ]]; then
  osascript - "$1" <<'APPLE' || true
on run argv
 display alert "Aureyx Toolkit update stopped" message (item 1 of argv)
end run
APPLE
 fi
 exit 1
}
# A zombie still answers kill -0. Count only live Aureyx Toolkit executables.
running(){
 local rows
 rows=$(ps -axww -o pid=,stat=,comm=) || fail "Cannot check whether Aureyx Toolkit is running."
 awk '$2 !~ /^Z/ && $0 ~ /(^|[[:space:]\/])(QuickDropUniversal|AureyxToolkit)[[:space:]]*$/ {live=1} END {exit !live}' <<< "$rows"
}
wait_for_exit(){
 local i
 for ((i=0; i<$1; i++)); do
   if ! running; then return 0; fi
   sleep .5
 done
 ! running
}
echo "Waiting for Aureyx Toolkit to close..."
if ! wait_for_exit 12; then
 echo "Aureyx Toolkit is still active. Waiting for a normal quit."
 osascript <<'APPLE' || true
display alert "Aureyx Toolkit is still open" message "The new version is built. Quit QuickDrop or Aureyx Toolkit with Command-Q or its menu bar arrow. Closing the window alone leaves the app running. The installer will continue automatically." buttons {"OK"} giving up after 8
APPLE
 if ! wait_for_exit 240; then
   echo "Verified build retained in $stage"
   open -R "$stage/Finish Update.command" || true
   fail "Aureyx Toolkit is still running. Quit from its menu bar, then open Finish Update.command in the staged folder. See the update log for its location."
 fi
fi
echo "Aureyx Toolkit is closed. Verifying replacement..."
destination="$(dirname "$target")/Aureyx Toolkit.app"
legacy="$(dirname "$target")/QuickDrop 3.app"
if [[ "$target" == "$destination" && ! -e "$destination" && -d "$legacy" ]]; then target="$legacy"; fi
[[ ! -L "$destination" && ( "$target" == "$destination" || ! -e "$destination" ) ]] || fail "An Aureyx Toolkit app already exists here."
field(){ plutil -extract "$2" raw -o - "$1/Contents/Info.plist"; }
[[ ! -L "$target" && ! -e "$backup" ]] || fail "Unexpected installation location."
[[ $(field "$app" CFBundleIdentifier) == local.quickdrop.two ]] || fail "Wrong app."
codesign --verify --strict --all-architectures "$app" || fail "New app verification failed."
if [[ -e "$target" ]]; then
 [[ $(field "$target" CFBundleIdentifier) == local.quickdrop.two ]] || fail "A different app occupies this location."
 [[ $(field "$target" CFBundleVersion) -lt $(field "$app" CFBundleVersion) ]] || fail "Same or newer version already installed."
 mv "$target" "$backup" || fail "Could not back up the old app."
fi
if ! mv "$app" "$destination"; then
 if [[ -d "$backup" ]]; then mv "$backup" "$target"; fi
 fail "Could not install."
fi
echo "Starting the new version..."
if ! open "$destination"; then
 mv "$destination" "$app"
 if [[ -d "$backup" ]]; then mv "$backup" "$target"; open "$target" || true; fi
 fail "Launch failed."
fi
if [[ -d "$backup" ]]; then
 dir="$HOME/Library/Application Support/QuickDrop2/Backups"
 mkdir -p "$dir"
 mv "$backup" "$dir/Aureyx Toolkit-$(date +%Y%m%d-%H%M%S)-$$.app"
fi
echo "Installed $(field "$destination" CFBundleShortVersionString)"
if [[ "$stage" == "$HOME/Applications/.quickdrop"[.-]* && "${stage##*/}" == .quickdrop[.-]* && "${stage%/*}" == "$HOME/Applications" ]]; then
 cd "$HOME"
 rm -f "$stage/Finish Update.command" "$stage/step"
 rm -f "$stage"/{arm64,x86_64,Studio.swift,Updates.swift,Toolkit.swift,Sources.swift,Trust.swift,Wallpaper.swift,Info.plist,Drop.icns,engine.sh,media.sh,transfer.js,pin.js,Build.command,Swap.sh}
 rmdir "$stage" 2>/dev/null || true
fi
