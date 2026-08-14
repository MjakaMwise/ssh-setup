#!/usr/bin/env bash
# lib/server.sh — server-side flow: paste a public key into authorized_keys,
# list them, remove them. Depends on lib/ui.sh being sourced first.

SERVER_PUBKEY_RE='^(ssh-ed25519|ssh-rsa|ssh-dss|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/]+=*( .*)?$'

_server_authorized_keys_path() {
    echo "$HOME/.ssh/authorized_keys"
}

_server_ensure_dirs() {
    mkdir -p "$HOME/.ssh"
    chmod 700 "$HOME/.ssh"
    local ak
    ak="$(_server_authorized_keys_path)"
    touch "$ak"
    chmod 600 "$ak"
}

server_add_key() {
    local key
    key="$(ui_input "Add key" "Paste the public key line (starts with ssh-ed25519 / ssh-rsa / ...)")" || return

    # Trim leading/trailing whitespace.
    key="$(echo "$key" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"

    if [ -z "$key" ]; then
        ui_msg "Add key" "No key entered, aborting."
        return
    fi

    if ! [[ "$key" =~ $SERVER_PUBKEY_RE ]]; then
        ui_msg "Add key" "That doesn't look like a valid SSH public key line."$'\n\n'"Expected something like:"$'\n'"ssh-ed25519 AAAA... comment"
        return
    fi

    _server_ensure_dirs
    local ak
    ak="$(_server_authorized_keys_path)"

    if grep -qxF "$key" "$ak" 2>/dev/null; then
        ui_msg "Add key" "This key is already present in authorized_keys — nothing to do."
        return
    fi

    echo "$key" >> "$ak"
    chmod 600 "$ak"

    local fp
    fp="$(ssh-keygen -lf /dev/stdin <<<"$key" 2>/dev/null || true)"

    ui_msg "Add key" "Key added to $ak"$'\n\n'"$fp"
}

# Populate three parallel arrays from authorized_keys: SERVER_LINES (raw line
# content), SERVER_SUMMARIES (human-readable one-liner per key), and
# SERVER_LINENOS (1-based line number in the file, for safe deletion — blank
# lines and comments are skipped but still count toward line numbers).
_server_load_keys() {
    SERVER_LINES=()
    SERVER_SUMMARIES=()
    SERVER_LINENOS=()
    local ak
    ak="$(_server_authorized_keys_path)"
    [ -f "$ak" ] || return

    local line lineno=0
    while IFS= read -r line; do
        lineno=$((lineno + 1))
        # Skip blank lines and comments.
        [ -z "$line" ] && continue
        case "$line" in \#*) continue ;; esac
        SERVER_LINES+=("$line")
        SERVER_LINENOS+=("$lineno")
        local fp
        fp="$(ssh-keygen -lf /dev/stdin <<<"$line" 2>/dev/null || true)"
        SERVER_SUMMARIES+=("${fp:-$line}")
    done < "$ak"
}

server_list_keys() {
    _server_ensure_dirs
    local -a SERVER_LINES SERVER_SUMMARIES
    _server_load_keys

    if [ "${#SERVER_LINES[@]}" -eq 0 ]; then
        ui_msg "Authorized keys" "No keys in $(_server_authorized_keys_path) yet."
        return
    fi

    local i out=""
    for i in "${!SERVER_LINES[@]}"; do
        out+="$((i+1)). ${SERVER_SUMMARIES[$i]}
"
    done
    ui_msg "Authorized keys ($(_server_authorized_keys_path))" "$out"
}

server_remove_key() {
    _server_ensure_dirs
    local -a SERVER_LINES SERVER_SUMMARIES SERVER_LINENOS
    _server_load_keys

    if [ "${#SERVER_LINES[@]}" -eq 0 ]; then
        ui_msg "Remove key" "No keys in $(_server_authorized_keys_path) yet."
        return
    fi

    local -a menu_args=()
    local i
    for i in "${!SERVER_LINES[@]}"; do
        menu_args+=("$((i+1))" "${SERVER_SUMMARIES[$i]}")
    done

    local chosen
    chosen="$(ui_menu "Remove key" "Select a key to remove" "${menu_args[@]}")" || return
    [ -z "$chosen" ] && return

    local idx=$((chosen - 1))
    if ! ui_yesno "Remove key" "Remove this key?"$'\n\n'"${SERVER_SUMMARIES[$idx]}"; then
        return
    fi

    local ak tmp lineno
    ak="$(_server_authorized_keys_path)"
    lineno="${SERVER_LINENOS[$idx]}"
    tmp="$(mktemp)"
    sed "${lineno}d" "$ak" > "$tmp" && mv "$tmp" "$ak"
    chmod 600 "$ak"

    ui_msg "Remove key" "Key removed."
}

server_menu() {
    while true; do
        local choice
        choice="$(ui_menu "Server setup" "Choose an action" \
            add    "Add a key (paste)" \
            list   "List authorized keys" \
            remove "Remove a key" \
            back   "Back to main menu")" || return

        case "$choice" in
            add)     server_add_key ;;
            list)    server_list_keys ;;
            remove)  server_remove_key ;;
            back|"") return ;;
        esac
    done
}
