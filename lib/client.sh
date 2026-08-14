#!/usr/bin/env bash
# lib/client.sh — client-side flow: generate a keypair, list existing keys.
# Depends on lib/ui.sh being sourced first.

client_generate_key() {
    local type_tag
    type_tag="$(ui_menu "Generate SSH key" "Choose a key type" \
        ed25519 "Recommended: modern, fast, small" \
        rsa4096 "Widely compatible, larger key")" || return

    local keytype default_name
    case "$type_tag" in
        ed25519) keytype="ed25519"; default_name="id_ed25519" ;;
        rsa4096) keytype="rsa";     default_name="id_rsa" ;;
        *) return ;;
    esac

    local name
    name="$(ui_input "Generate SSH key" "Filename (under ~/.ssh)" "$default_name")" || return
    if [ -z "$name" ]; then
        ui_msg "Generate SSH key" "No filename given, aborting."
        return
    fi

    mkdir -p "$HOME/.ssh"
    chmod 700 "$HOME/.ssh"
    local path="$HOME/.ssh/$name"

    if [ -e "$path" ]; then
        if ! ui_yesno "Generate SSH key" "$path already exists. Overwrite?"; then
            return
        fi
        rm -f "$path" "$path.pub"
    fi

    local comment
    comment="$(ui_input "Generate SSH key" "Comment (e.g. you@host, optional)" "$(whoami)@$(hostname 2>/dev/null || echo host)")"

    local passphrase=""
    if ui_yesno "Generate SSH key" "Protect the key with a passphrase?"; then
        passphrase="$(ui_input_secret "Generate SSH key" "Enter passphrase")"
    fi

    local -a keygen_args=(-t "$keytype" -f "$path" -C "$comment" -N "$passphrase")
    if [ "$keytype" = "rsa" ]; then
        keygen_args+=(-b 4096)
    fi

    if ! ssh-keygen "${keygen_args[@]}" >/tmp/ssh-setup-keygen.$$ 2>&1; then
        ui_msg "Generate SSH key" "ssh-keygen failed:"$'\n'"$(cat /tmp/ssh-setup-keygen.$$)"
        rm -f /tmp/ssh-setup-keygen.$$
        return
    fi
    rm -f /tmp/ssh-setup-keygen.$$

    chmod 600 "$path"
    chmod 644 "$path.pub"

    local pubkey
    pubkey="$(cat "$path.pub")"

    echo ""
    echo "======================================================================"
    echo " New key generated: $path"
    echo " Public key (copy this whole line and paste it into the server-side"
    echo " menu: Server setup -> Add key):"
    echo "======================================================================"
    echo "$pubkey"
    echo "======================================================================"
    echo ""

    ui_msg "Key generated" "Public key written to:"$'\n'"$path.pub"$'\n\n'"It has also been printed to your terminal above this menu — copy that line and paste it on the server (Server setup -> Add key)."
}

client_list_keys() {
    mkdir -p "$HOME/.ssh"
    local -a pubs=()
    local f
    for f in "$HOME"/.ssh/*.pub; do
        [ -e "$f" ] && pubs+=("$f")
    done

    if [ "${#pubs[@]}" -eq 0 ]; then
        ui_msg "List keys" "No public keys found in $HOME/.ssh"
        return
    fi

    local -a menu_args=()
    for f in "${pubs[@]}"; do
        menu_args+=("$f" "$(basename "$f")")
    done

    local chosen
    chosen="$(ui_menu "Existing keys" "Select a key to view" "${menu_args[@]}")" || return
    [ -z "$chosen" ] && return

    local fp
    fp="$(ssh-keygen -lf "$chosen" 2>/dev/null || true)"

    echo ""
    echo "======================================================================"
    echo " $chosen"
    echo "======================================================================"
    cat "$chosen"
    echo "$fp"
    echo "======================================================================"
    echo ""

    ui_msg "$(basename "$chosen")" "$(cat "$chosen")"$'\n\n'"$fp"
}

client_menu() {
    while true; do
        local choice
        choice="$(ui_menu "Client setup" "Choose an action" \
            generate "Generate a new SSH key" \
            list     "List existing keys in ~/.ssh" \
            back     "Back to main menu")" || return

        case "$choice" in
            generate) client_generate_key ;;
            list)     client_list_keys ;;
            back|"")  return ;;
        esac
    done
}
