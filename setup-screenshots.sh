#!/bin/bash
# Sets up the built-in macOS screenshot tool the way I use it:
# screenshots go straight to the clipboard and no floating thumbnail pops up.
#
# ./setup-screenshots.sh         apply
# ./setup-screenshots.sh --undo  restore the settings you had before
set -euo pipefail

# The variables let you try the script on a scratch domain instead of the real one.
domain="${SCREENSHOT_DOMAIN:-com.apple.screencapture}"
backup="${SCREENSHOT_BACKUP:-$HOME/.skitchik-screenshot-backup.plist}"

# macOS 27 stores `target-screenshot`; earlier versions use `target`.
keys=(target target-screenshot show-thumbnail)

reload() {
    # Some macOS versions only notice the change after SystemUIServer restarts.
    if [[ "$domain" == "com.apple.screencapture" ]]; then
        killall SystemUIServer 2>/dev/null || true
    fi
}

previous() {
    /usr/libexec/PlistBuddy -c "Print :$1" "$backup" 2>/dev/null
}

case "${1:-}" in
    "")
        # Keep the very first backup, so running this twice does not lose your settings.
        [[ -e "$backup" ]] || defaults export "$domain" "$backup"
        defaults write "$domain" target -string clipboard
        defaults write "$domain" target-screenshot -string clipboard
        defaults write "$domain" show-thumbnail -bool false
        reload
        echo "Done: screenshots now go to the clipboard instead of files."
        echo "To go back: $0 --undo"
        ;;
    --undo)
        if [[ ! -e "$backup" ]]; then
            echo "Nothing to undo: there is no backup at $backup" >&2
            exit 1
        fi
        for key in "${keys[@]}"; do
            if value=$(previous "$key"); then
                if [[ "$key" == show-thumbnail ]]; then
                    [[ "$value" == true || "$value" == 1 ]] && value=true || value=false
                    defaults write "$domain" "$key" -bool "$value"
                else
                    defaults write "$domain" "$key" -string "$value"
                fi
            else
                defaults delete "$domain" "$key" 2>/dev/null || true
            fi
        done
        rm "$backup"
        reload
        echo "Your previous screenshot settings are back."
        ;;
    *)
        echo "Usage: $0 [--undo]" >&2
        exit 1
        ;;
esac
