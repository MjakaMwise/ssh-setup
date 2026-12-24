#!/usr/bin/env bash
# lib/client.sh — client-side flow: generate a keypair, list existing keys.
# Depends on lib/ui.sh being sourced first.

client_generate_key() {
    local type_tag
    type_tag="$(ui_menu "Generate SSH key" "Choose a key type" \
        ed25519 "Recommended: modern, fast, small" \
        rsa4096 "Widely compatible, larger key")" || return 0

    local keytype default_name
    case "$type_tag" in
        ed25519) keytype="ed25519"; default_name="id_ed25519" ;;
        rsa4096) keytype="rsa";     default_name="id_rsa" ;;
        *) return 0 ;;
    esac

    local name
    name="$(ui_input "Generate SSH key" "Filename (under ~/.ssh)" "$default_name")" || return 0
    if [ -z "$name" ]; then
        ui_msg "Generate SSH key" "No filename given, aborting."
        return 0
    fi

    local path="$HOME/.ssh/$name"
    case "$name" in
        */*|[-.]*|*.pub|authorized_keys*|known_hosts*|config) name="" ;;
    esac
    if [ -z "$name" ] || [ -d "$path" ]; then
        ui_msg "Generate SSH key" "This name cannot be used for a key. Type a simple name without a folder, for example id_work. The key is saved in $HOME/.ssh."
        return 0
    fi

    if [ -e "$path" ] || [ -e "$path.pub" ]; then
        ui_yesno "Generate SSH key" "$path already exists. Replace it?"$'\n\n'"The old key is deleted when the new one is ready. Servers that know only the old key will not let you in any more." no || return 0
    fi

    local comment
    comment="$(ui_input "Generate SSH key" "Comment (e.g. you@host, optional)" "$(whoami)@$(hostname 2>/dev/null || echo host)")" || return 0

    local answer=0
    ui_yesno "Generate SSH key" "Protect the key with a passphrase?" || answer=$?
    if [ "$answer" -eq 2 ]; then
        return 0
    fi

    # The new key is made in a folder of its own. An old key with the same name
    # stays as it is until the new one is ready.
    local new="" failed=0
    if ! { mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh" && new="$(mktemp -d "$HOME/.ssh/new-key.XXXXXX")"; } 2>/dev/null; then
        ui_msg "Generate SSH key" "Nothing can be saved in $HOME/.ssh, so no key was made."$'\n\n'"It probably belongs to another user. This gives it back to you:"$'\n'"sudo chown -R $(id -un) $HOME/.ssh"
        return 0
    fi

    local -a keygen_args=(-q -t "$keytype" -f "$new/$name" -C "$comment")
    if [ "$keytype" = "rsa" ]; then
        keygen_args+=(-b 4096)
    fi
    if [ "$answer" -eq 1 ]; then
        keygen_args+=(-N "")
    fi

    # ssh-keygen speaks to the user directly: it asks for the passphrase itself,
    # two times, and its error messages stay on the screen.
    ui_clear
    if [ "$answer" -eq 0 ]; then
        echo "" >&2
        echo "Type the passphrase two times. You do not see it while you type. Ctrl-C cancels." >&2
    fi
    trap : INT      # Ctrl-C ends ssh-keygen, but not this tool
    ssh-keygen "${keygen_args[@]}" >&2 || failed=$?
    trap - INT

    if [ "$failed" -ne 0 ]; then
        rm -rf "$new"
        ui_page "Generate SSH key" "No key was made. Nothing was changed."
        return 0
    fi

    chmod 600 "$new/$name"
    chmod 644 "$new/$name.pub"
    mv -f "$new/$name" "$path"
    mv -f "$new/$name.pub" "$path.pub"
    rm -rf "$new"

    local protected="yes"
    if ssh-keygen -y -P "" -f "$path" >/dev/null 2>&1; then
        protected="no"
    fi

    ui_clear
    ui_page "Key generated" "This is your new public key. Copy this whole line and paste it on the server"$'\n'"(Server setup -> Add a key):"$'\n\n'"$(cat "$path.pub")"$'\n\n'"Public key file:  $path.pub"$'\n'"Private key file: $path (never give this one to anybody)"$'\n'"Passphrase:       $protected"
}

client_list_keys() {
    local -a menu_args=()
    local f
    for f in "$HOME"/.ssh/*.pub; do
        [ -e "$f" ] || continue
        menu_args+=("$(basename "$f")" "$(head -n 1 "$f" | cut -d' ' -f1,3-)")
    done

    if [ "${#menu_args[@]}" -eq 0 ]; then
        ui_msg "List keys" "No public keys found in $HOME/.ssh"
        return 0
    fi

    local chosen
    chosen="$(ui_menu "Existing keys" "Select a key to view" "${menu_args[@]}")" || return 0

    ui_clear
    ui_page "$chosen" "$(cat "$HOME/.ssh/$chosen")"$'\n\n'"$(ssh-keygen -lf "$HOME/.ssh/$chosen" 2>/dev/null || echo "This file does not hold a valid public key.")"
}

client_menu() {
    while true; do
        local choice
        choice="$(ui_menu "Client setup" "Choose an action" \
            generate "Generate a new SSH key" \
            list     "List existing keys in ~/.ssh" \
            back     "Back to main menu")" || return 0

        case "$choice" in
            generate) client_generate_key ;;
            list)     client_list_keys ;;
            back|"")  return 0 ;;
        esac
    done
}
