#!/usr/bin/env bash
# lib/server.sh — server-side flow: paste a public key into authorized_keys,
# list them, remove them. Depends on lib/ui.sh being sourced first.

SERVER_PUBKEY_RE='^(ssh-ed25519|ssh-rsa|ssh-dss|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com) [A-Za-z0-9+/]+=*( .*)?$'

_server_authorized_keys_path() {
    echo "$HOME/.ssh/authorized_keys"
}

# Prints "256 SHA256:... name (ED25519)" for a line that holds a valid key,
# fails for every other line.
_server_fingerprint() {
    ssh-keygen -lf /dev/stdin <<<"$1" 2>/dev/null
}

# The SSH server ignores the key file when its owner or its rights are wrong.
_server_ensure_dirs() {
    local ak
    ak="$(_server_authorized_keys_path)"
    if ! { mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh" && touch "$ak" && chmod 600 "$ak"; } 2>/dev/null; then
        ui_msg "Authorized keys" "$ak cannot be changed, so nothing was done."$'\n\n'"It probably belongs to another user. This gives it back to you:"$'\n'"sudo chown -R $(id -un) $HOME/.ssh"
        return 1
    fi
}

# Keeps the key file as it is now in a dated copy next to it. SERVER_COPY_NOTE
# tells the user about it.
_server_copy_file() {
    SERVER_COPY_NOTE=""
    local ak dated copy number=1
    ak="$(_server_authorized_keys_path)"
    [ -s "$ak" ] || return 0
    dated="$ak.backup-$(date +%Y-%m-%d_%H-%M-%S)"
    copy="$dated"
    while [ -e "$copy" ]; do
        number=$((number + 1))
        copy="$dated-$number"
    done
    if ! cp -p "$ak" "$copy" 2>/dev/null; then
        rm -f "$copy"
        ui_msg "Authorized keys" "No copy of $ak could be made, so nothing was changed. Is the disk full?"
        return 1
    fi
    SERVER_COPY_NOTE=$'\n\n'"The file as it was before is kept here:"$'\n'"$copy"
}

# Others can change the home folder. Most SSH servers refuse all keys then.
_server_home_is_open() {
    local rights
    rights="$(ls -ld "$HOME")"
    [ "${rights:5:1}" = w ] || [ "${rights:8:1}" = w ]
}

server_add_key() {
    local key
    key="$(ui_input "Add key" "Paste the public key line (starts with ssh-ed25519 / ssh-rsa / ...)")" || return 0

    # Trim leading/trailing whitespace.
    key="$(echo "$key" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"

    if [ -z "$key" ]; then
        ui_msg "Add key" "No key entered, aborting."
        return 0
    fi

    local fp hash
    if ! [[ "$key" =~ $SERVER_PUBKEY_RE ]] || ! fp="$(_server_fingerprint "$key")"; then
        ui_drop_input
        ui_msg "Add key" "That is not a valid SSH public key, so nothing was added."$'\n\n'"Copy the whole line from the .pub file, without line breaks. It looks like this:"$'\n'"ssh-ed25519 AAAA... comment"
        return 0
    fi
    read -r _ hash _ <<<"$fp"

    _server_ensure_dirs || return 0
    local ak
    ak="$(_server_authorized_keys_path)"

    local -a SERVER_LINES SERVER_SUMMARIES SERVER_LINENOS SERVER_HASHES
    _server_load_keys
    if _server_knows "$hash"; then
        ui_msg "Add key" "This key is already present in authorized_keys. There is nothing to do."
        return 0
    fi

    local SERVER_COPY_NOTE
    _server_copy_file || return 0

    # When the last line has no line break, the new key would become a part of
    # that line, and then neither of them may work.
    local line_break=""
    if [ -n "$(tail -c 1 "$ak")" ]; then
        line_break=$'\n'
    fi
    printf '%s%s\n' "$line_break" "$key" >> "$ak" 2>/dev/null || true

    # Only say "added" when the key is really there.
    _server_load_keys
    if ! _server_knows "$hash"; then
        ui_msg "Add key" "The key could not be added to $ak.$SERVER_COPY_NOTE"
        return 0
    fi

    local warning=""
    if _server_home_is_open; then
        if ! { ui_yesno "Add key" "The key was added, but other users can change your home folder $HOME. The SSH server may refuse your key because of that."$'\n\n'"Stop other users from changing it? (chmod go-w $HOME)" && chmod go-w "$HOME" 2>/dev/null; }; then
            warning=$'\n\n'"If the server refuses the key, run: chmod go-w $HOME"
        fi
    fi

    ui_msg "Add key" "Key added to $ak"$'\n\n'"$fp$SERVER_COPY_NOTE$warning"
}

# Populate four parallel arrays from authorized_keys: SERVER_LINES (raw line
# content), SERVER_SUMMARIES (human-readable one-liner per key), SERVER_HASHES
# (fingerprint, empty when the line is no valid key), and SERVER_LINENOS
# (1-based line number in the file, for safe deletion — blank lines and
# comments are skipped but still count toward line numbers).
_server_load_keys() {
    SERVER_LINES=()
    SERVER_SUMMARIES=()
    SERVER_HASHES=()
    SERVER_LINENOS=()
    local ak
    ak="$(_server_authorized_keys_path)"
    [ -f "$ak" ] || return 0

    local line text fp hash lineno=0
    # "read" fails on a last line without a line break, but still fills $line.
    while IFS= read -r line || [ -n "$line" ]; do
        lineno=$((lineno + 1))
        # Without a Windows line break at the end and blanks at the start.
        text="${line%$'\r'}"
        text="${text#"${text%%[![:space:]]*}"}"
        # Skip blank lines and comments.
        case "$text" in ""|\#*) continue ;; esac
        if fp="$(_server_fingerprint "$text")"; then
            read -r _ hash _ <<<"$fp"
        else
            fp="(not a valid key, the server ignores it) $text"
            hash=""
        fi
        SERVER_LINES+=("$line")
        SERVER_LINENOS+=("$lineno")
        SERVER_SUMMARIES+=("$fp")
        SERVER_HASHES+=("$hash")
    done < "$ak"
}

# Is there a key with this fingerprint in the arrays of _server_load_keys?
_server_knows() {
    local hash
    for hash in "${SERVER_HASHES[@]:-}"; do
        if [ "$hash" = "$1" ]; then return 0; fi
    done
    return 1
}

# Loads the keys, or tells the user why there is nothing to show.
_server_load_or_explain() {
    local title="$1" ak
    ak="$(_server_authorized_keys_path)"
    if { [ -e "$HOME/.ssh" ] && ! [ -x "$HOME/.ssh" ]; } || { [ -e "$ak" ] && ! [ -r "$ak" ]; }; then
        ui_msg "$title" "$ak cannot be read, so its keys cannot be shown."$'\n\n'"It probably belongs to another user. This gives it back to you:"$'\n'"sudo chown -R $(id -un) $HOME/.ssh"
        return 1
    fi
    _server_load_keys
    if [ "${#SERVER_LINES[@]}" -eq 0 ]; then
        ui_msg "$title" "No keys in $ak yet."
        return 1
    fi
}

server_list_keys() {
    local -a SERVER_LINES SERVER_SUMMARIES SERVER_LINENOS SERVER_HASHES
    _server_load_or_explain "Authorized keys" || return 0

    local i out=""
    for i in "${!SERVER_LINES[@]}"; do
        out+="$((i+1)). ${SERVER_SUMMARIES[$i]}
"
    done
    if [ -s "$HOME/.ssh/authorized_keys2" ]; then
        out+=$'\n'"Many servers also accept the keys in $HOME/.ssh/authorized_keys2. This tool does not show them."
    fi
    ui_msg "Authorized keys ($(_server_authorized_keys_path))" "$out"
}

server_remove_key() {
    local -a SERVER_LINES SERVER_SUMMARIES SERVER_LINENOS SERVER_HASHES
    _server_load_or_explain "Remove key" || return 0

    # The name comes first here, because a long line is cut in the menu.
    local -a menu_args=()
    local i hash rest valid=0
    for i in "${!SERVER_LINES[@]}"; do
        rest="${SERVER_SUMMARIES[$i]}"
        if [ -n "${SERVER_HASHES[$i]}" ]; then
            valid=$((valid + 1))
            read -r _ hash rest <<<"$rest"
            rest="${rest##* } ${rest% *} $hash"
        fi
        menu_args+=("$((i+1))" "$rest")
    done

    local chosen
    chosen="$(ui_menu "Remove key" "Select a key to remove" "${menu_args[@]}")" || return 0
    [ -n "$chosen" ] || return 0

    local idx=$((chosen - 1)) last=""
    hash="${SERVER_HASHES[$idx]}"
    if [ "$valid" -eq 1 ] && [ -n "$hash" ]; then
        last=$'\n\n'"This is the only key. After that nobody can log in here with a key. Make sure that you have another way in."
    fi
    ui_yesno "Remove key" "Remove this key?"$'\n\n'"${SERVER_SUMMARIES[$idx]}$last" no || return 0

    _server_ensure_dirs || return 0
    local ak new="" lineno
    ak="$(_server_authorized_keys_path)"
    lineno="${SERVER_LINENOS[$idx]}"
    if [ "$(sed -n "${lineno}p" "$ak")" != "${SERVER_LINES[$idx]}" ]; then
        ui_msg "Remove key" "$ak was changed in the meantime, so nothing was removed. Please choose again."
        return 0
    fi

    local SERVER_COPY_NOTE
    _server_copy_file || return 0

    # The new file is written next to the old one and then takes its place, so
    # there is never a half-written key file. When the key file is a link, that
    # is the file behind it.
    local file
    file="$(readlink -f "$ak" 2>/dev/null)" || file="$ak"
    if ! { new="$(mktemp "$file.new-XXXXXX")" && sed "${lineno}d" "$ak" > "$new" && mv -f "$new" "$file"; } 2>/dev/null; then
        if [ -n "$new" ]; then rm -f "$new"; fi
        ui_msg "Remove key" "The key could not be removed, $ak is unchanged. Is the disk full?"
        return 0
    fi

    local again=""
    _server_load_keys
    if [ -n "$hash" ] && _server_knows "$hash"; then
        again=$'\n\n'"The same key is in the file one more time, so its owner can still log in. Remove that line too."
    fi
    ui_msg "Remove key" "Key removed.$again$SERVER_COPY_NOTE"
}

server_menu() {
    while true; do
        local choice
        choice="$(ui_menu "Server setup" "Choose an action" \
            add    "Add a key (paste)" \
            list   "List authorized keys" \
            remove "Remove a key" \
            back   "Back to main menu")" || return 0

        case "$choice" in
            add)     server_add_key ;;
            list)    server_list_keys ;;
            remove)  server_remove_key ;;
            back|"") return 0 ;;
        esac
    done
}
