#!/bin/bash
# Make the ISE 453 app (macOS; round 19, card 1): "ISE 453" in ~/Applications, found by Spotlight
# and Launchpad and draggable to the Dock, starting the dashboard with no Terminal window
# (src/start-mac.sh). The day-one setup runs this once, as its last step; running it again
# replaces the app. Made on the student's own Mac, so it carries no download quarantine.
# Optional argument: a folder to put the app in instead (for testing). First run on a Mac in the
# TA's trial (12/07, macOS 26.7.3, Apple silicon): the icon broke the app's code signature, so the
# app is now signed again, ad hoc, after the icon goes in.
here="$(cd "$(dirname "$0")" && pwd)"
dest="${1:-$HOME/Applications}"
app="$dest/ISE 453.app"
mkdir -p "$dest"
# An earlier copy goes to the Trash (recoverable), never deleted outright.
[ -e "$app" ] && osascript -e "tell application \"Finder\" to delete (POSIX file \"$app\" as alias)" >/dev/null 2>&1
osacompile -o "$app" -e "do shell script \"/bin/bash \" & quoted form of \"$here/src/start-mac.sh\" & \" > /dev/null 2>&1 &\""
# The course's logo with "ISE 453" on a red band, on the platform's white rounded square (the
# Windows shortcut's has no square): macOS 26 sets an icon of any other shape inside a gray square.
if [ -f "$here/assets/ise453.png" ]; then
  sips -s format icns "$here/assets/ise453.png" --out "$app/Contents/Resources/applet.icns" >/dev/null 2>&1
fi
# The new icon is a changed resource, which breaks the seal osacompile signed the app with
# ("a sealed resource is missing or invalid"): sign it again, ad hoc, as osacompile did. Extended
# attributes would make codesign refuse, so they go first. Without codesign the app is left as is.
if command -v codesign >/dev/null 2>&1; then
  command -v xattr >/dev/null 2>&1 && xattr -cr "$app" >/dev/null 2>&1
  codesign --force --deep --sign - "$app" >/dev/null 2>&1 ||
    echo "make-shortcut-mac.sh: the app was made, but signing it again failed (codesign --verify \"$app\" says why)." >&2
fi
touch "$app"
[ -d "$app" ]
