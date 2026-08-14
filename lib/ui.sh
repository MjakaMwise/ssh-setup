#!/usr/bin/env bash
# lib/ui.sh — menu backend abstraction.
#
# Picks whiptail > dialog > a plain read-loop fallback, once, at load time,
# then exposes a small UI vocabulary so the rest of the tool never touches
# whiptail/dialog directly:
#
#   ui_menu  "Title" "Prompt" tag1 "desc1" tag2 "desc2" ...   -> echoes chosen tag
#   ui_input "Title" "Prompt" [default]                       -> echoes entered text
#   ui_input_secret "Title" "Prompt"                          -> echoes entered text (hidden)
#   ui_msg   "Title" "text"                                   -> info dialog / echo+pause
#   ui_yesno "Title" "text"                                   -> returns 0 (yes) / 1 (no)
#
# All functions print their *result* on stdout and any chrome to stderr /tty,
# so callers can safely do: choice="$(ui_menu ...)"

UI_BACKEND=""

ui_detect_backend() {
    if [ -n "$UI_BACKEND" ]; then
        return
    fi
    if command -v whiptail >/dev/null 2>&1; then
        UI_BACKEND="whiptail"
    elif command -v dialog >/dev/null 2>&1; then
        UI_BACKEND="dialog"
    else
        UI_BACKEND="plain"
    fi
}
ui_detect_backend

_ui_dims() {
    # Reasonable fixed size that fits typical terminals; whiptail/dialog
    # auto-clip to the real terminal size anyway.
    echo 20 70
}

ui_menu() {
    local title="$1" prompt="$2"
    shift 2
    case "$UI_BACKEND" in
        whiptail|dialog)
            local h w
            read -r h w <<<"$(_ui_dims)"
            local listheight=$(( ($# / 2) < 10 ? ($# / 2) : 10 ))
            "$UI_BACKEND" --title "$title" --menu "$prompt" "$h" "$w" "$listheight" "$@" \
                3>&1 1>&2 2>&3
            ;;
        plain)
            echo "" >&2
            echo "== $title ==" >&2
            [ -n "$prompt" ] && echo "$prompt" >&2
            local -a tags=() descs=()
            while [ "$#" -gt 0 ]; do
                tags+=("$1"); descs+=("$2"); shift 2
            done
            local i
            for i in "${!tags[@]}"; do
                printf '  %d) %-20s %s\n' "$((i+1))" "${tags[$i]}" "${descs[$i]}" >&2
            done
            local choice
            while true; do
                if ! read -r -p "Select [1-${#tags[@]}]: " choice; then
                    # EOF/closed stdin — treat like Cancel/Esc.
                    echo "" >&2
                    return 1
                fi
                if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "${#tags[@]}" ]; then
                    echo "${tags[$((choice-1))]}"
                    return 0
                fi
                echo "Invalid choice." >&2
            done
            ;;
    esac
}

ui_input() {
    local title="$1" prompt="$2" default="${3:-}"
    case "$UI_BACKEND" in
        whiptail|dialog)
            local h w
            read -r h w <<<"$(_ui_dims)"
            "$UI_BACKEND" --title "$title" --inputbox "$prompt" 10 "$w" "$default" \
                3>&1 1>&2 2>&3
            ;;
        plain)
            echo "" >&2
            echo "== $title ==" >&2
            local reply
            if [ -n "$default" ]; then
                read -r -p "$prompt [$default]: " reply || { echo "" >&2; return 1; }
                echo "${reply:-$default}"
            else
                read -r -p "$prompt: " reply || { echo "" >&2; return 1; }
                echo "$reply"
            fi
            ;;
    esac
}

ui_input_secret() {
    local title="$1" prompt="$2"
    case "$UI_BACKEND" in
        whiptail|dialog)
            local h w
            read -r h w <<<"$(_ui_dims)"
            "$UI_BACKEND" --title "$title" --passwordbox "$prompt" 10 "$w" \
                3>&1 1>&2 2>&3
            ;;
        plain)
            echo "" >&2
            echo "== $title ==" >&2
            local reply
            read -r -s -p "$prompt: " reply || true
            echo "" >&2
            echo "$reply"
            ;;
    esac
}

ui_msg() {
    local title="$1" text="$2"
    case "$UI_BACKEND" in
        whiptail|dialog)
            local h w
            read -r h w <<<"$(_ui_dims)"
            "$UI_BACKEND" --title "$title" --msgbox "$text" "$h" "$w"
            ;;
        plain)
            echo "" >&2
            echo "== $title ==" >&2
            echo "$text" >&2
            read -r -p "Press Enter to continue..." _ >&2 || true
            ;;
    esac
}

ui_yesno() {
    local title="$1" text="$2"
    case "$UI_BACKEND" in
        whiptail|dialog)
            local h w
            read -r h w <<<"$(_ui_dims)"
            "$UI_BACKEND" --title "$title" --yesno "$text" "$h" "$w"
            return $?
            ;;
        plain)
            echo "" >&2
            echo "== $title ==" >&2
            local reply
            read -r -p "$text [y/N]: " reply
            [[ "$reply" =~ ^[Yy]$ ]]
            return $?
            ;;
    esac
}
