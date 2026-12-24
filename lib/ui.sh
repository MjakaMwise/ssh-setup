#!/usr/bin/env bash
# lib/ui.sh — menu backend abstraction.
#
# Picks whiptail > dialog > a plain read-loop fallback, once, at load time,
# then exposes a small UI vocabulary so the rest of the tool never touches
# whiptail/dialog directly:
#
#   ui_menu  "Title" "Prompt" tag1 "desc1" tag2 "desc2" ...   -> echoes chosen tag
#   ui_input "Title" "Prompt" [default]                       -> echoes entered text
#   ui_msg   "Title" "text"                                   -> info dialog / echo+pause
#   ui_page  "Title" "text"                                   -> text without a box, easy to copy
#   ui_clear                                                  -> removes the last dialog box
#   ui_yesno "Title" "text" [no]                              -> returns 0 (yes) / 1 (no) / 2 (cancelled)
#
# All functions print their *result* on stdout and any chrome to stderr /tty,
# so callers can safely do: choice="$(ui_menu ...)"
#
# Cancel or Esc (Ctrl-D in the plain menus) makes ui_menu and ui_input fail.
# The tool runs with "set -e", so callers write "|| return 0" to go back one
# menu. A bare "|| return" would hand the failure on and end the whole tool.
#
# Texts for ui_* stay plain ASCII: on servers without a UTF-8 locale whiptail
# drops everything after the first other character.

UI_BACKEND=""

ui_detect_backend() {
    if [ -n "$UI_BACKEND" ]; then
        return
    fi
    if ! [ -t 0 ] || ! [ -t 2 ]; then
        UI_BACKEND="plain"      # dialog boxes need a real terminal
    elif command -v whiptail >/dev/null 2>&1; then
        UI_BACKEND="whiptail"
    elif command -v dialog >/dev/null 2>&1; then
        UI_BACKEND="dialog"
    else
        UI_BACKEND="plain"
    fi
}
ui_detect_backend

_ui_dims() {
    # 20 x 70, or less when the terminal is smaller: whiptail would draw past
    # the edge.
    local rows cols
    read -r rows cols <<<"$(stty size 2>/dev/null </dev/tty)" || true
    [ "${rows:-0}" -gt 0 ] || rows=24
    [ "${cols:-0}" -gt 0 ] || cols=80
    echo "$((rows - 2 < 20 ? rows - 2 : 20)) $((cols - 4 < 70 ? cols - 4 : 70))"
}

_ui_plain_title() {
    echo "" >&2
    echo "== $1 ==" >&2
}

ui_menu() {
    local title="$1" prompt="$2"
    shift 2
    local -a tags=() descs=()
    local i tag_width=0
    while [ "$#" -gt 0 ]; do
        if [ "${#1}" -gt "$tag_width" ]; then tag_width="${#1}"; fi
        tags+=("$1"); descs+=("$2"); shift 2
    done
    case "$UI_BACKEND" in
        whiptail|dialog)
            local h w list_height
            read -r h w <<<"$(_ui_dims)"
            list_height=$((${#tags[@]} < 10 ? ${#tags[@]} : 10))
            if [ "$list_height" -gt $((h - 8)) ]; then list_height=$((h - 8)); fi
            # Longer entries would push the list out of its frame.
            local -a items=()
            for i in "${!tags[@]}"; do
                items+=("${tags[$i]}" "${descs[$i]:0:$((w - tag_width - 6))}")
            done
            "$UI_BACKEND" --title "$title" --menu "$prompt" "$h" "$w" "$list_height" "${items[@]}" \
                3>&1 1>&2 2>&3
            ;;
        plain)
            _ui_plain_title "$title"
            [ -n "$prompt" ] && echo "$prompt" >&2
            for i in "${!tags[@]}"; do
                if [ "${tags[$i]}" = "$((i+1))" ]; then
                    printf '  %d) %s\n' "$((i+1))" "${descs[$i]}" >&2
                else
                    printf '  %d) %-20s %s\n' "$((i+1))" "${tags[$i]}" "${descs[$i]}" >&2
                fi
            done
            local choice
            while true; do
                if ! read -r -p "Select [1-${#tags[@]}], Ctrl-D to go back: " choice; then
                    # EOF/closed stdin — treat like Cancel/Esc.
                    echo "" >&2
                    return 1
                fi
                if [[ "$choice" =~ ^[1-9][0-9]{0,3}$ ]] && [ "$choice" -le "${#tags[@]}" ]; then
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
            _ui_plain_title "$title (Ctrl-D to cancel)"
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

ui_msg() {
    local title="$1" text="$2"
    case "$UI_BACKEND" in
        whiptail|dialog)
            local h w
            read -r h w <<<"$(_ui_dims)"
            local -a options=(--title "$title")
            # dialog scrolls a long text by itself, whiptail cuts it off. When
            # it scrolls, Enter only works after Tab, so the button says so.
            if [ "$UI_BACKEND" = whiptail ] &&
                    [ "$(fold -s -w $((w - 4)) <<<"$text" | wc -l)" -gt $((h - 6)) ]; then
                options+=(--scrolltext --ok-button "Close (Tab, Enter)")
            fi
            # Esc closes the message like OK does.
            "$UI_BACKEND" "${options[@]}" --msgbox "$text" "$h" "$w" || true
            ;;
        plain)
            ui_page "$title" "$text"
            ;;
    esac
}

# Text without a box around it, so that a long line can be copied in one piece.
ui_page() {
    local title="$1" text="$2"
    _ui_plain_title "$title"
    printf '%s\n\n' "$text" >&2
    read -r -p "Press Enter to continue..." _ || true
    echo "" >&2
}

ui_clear() {
    if [ "$UI_BACKEND" != plain ]; then clear 2>/dev/null || true; fi
}

# "no" as the third argument: Enter alone means No.
ui_yesno() {
    local title="$1" text="$2" default="${3:-yes}"
    case "$UI_BACKEND" in
        whiptail|dialog)
            local h w answer=0
            read -r h w <<<"$(_ui_dims)"
            local -a options=(--title "$title")
            if [ "$default" = no ]; then options+=(--defaultno); fi
            "$UI_BACKEND" "${options[@]}" --yesno "$text" "$h" "$w" || answer=$?
            if [ "$answer" -gt 1 ]; then answer=2; fi
            return "$answer"
            ;;
        plain)
            _ui_plain_title "$title (Ctrl-D to cancel)"
            echo "$text" >&2
            local reply
            while true; do
                read -r -p "[y/N]: " reply || { echo "" >&2; return 2; }
                case "$reply" in
                    [Yy]|[Yy][Ee][Ss]) return 0 ;;
                    ""|[Nn]|[Nn][Oo]) return 1 ;;
                esac
                echo "Please type y or n." >&2
            done
            ;;
    esac
}

# Throws away keys that were already pressed, or the rest of a paste of several
# lines, so that they do not answer the next questions.
ui_drop_input() {
    [ -t 0 ] || return 0
    local wait=0.2
    if [ "${BASH_VERSINFO[0]}" -lt 4 ]; then wait=1; fi     # macOS: whole seconds only
    while IFS= read -r -s -t "$wait" -n 1000 _; do :; done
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
