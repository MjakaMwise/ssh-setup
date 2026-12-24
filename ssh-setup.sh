#!/usr/bin/env bash
# ssh-setup.sh — end-to-end SSH setup, menu-driven.
#
#   Client setup -> generate a keypair, copy the printed public key
#   Server setup -> paste that public key, it's added to authorized_keys
#
# Run with:
#   ./ssh-setup.sh
#
# Requires: bash, ssh-keygen. Uses whiptail/dialog for the menu UI if
# available, otherwise falls back to a plain text menu.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/ui.sh
source "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/client.sh
source "$SCRIPT_DIR/lib/client.sh"
# shellcheck source=lib/server.sh
source "$SCRIPT_DIR/lib/server.sh"

main() {
    if ! command -v ssh-keygen >/dev/null 2>&1; then
        echo "ssh-keygen not found — please install openssh-client first." >&2
        exit 1
    fi
    # With sudo the files could end up in the home folder of somebody else and
    # belong to root. The SSH server refuses such a key file.
    if [ "$(id -u)" -eq 0 ] && ! [ -O "$HOME" ]; then
        echo "You are root, but the home folder $HOME belongs to another user." >&2
        echo "Run this tool as the user who will log in, without sudo." >&2
        exit 1
    fi

    while true; do
        local choice
        choice="$(ui_menu "SSH Setup" "What do you want to do?" \
            client "Client setup - generate a key and show it" \
            server "Server setup - paste a key, manage authorized_keys" \
            exit   "Exit")" || break

        case "$choice" in
            client)   client_menu ;;
            server)   server_menu ;;
            exit|"")  break ;;
        esac
    done

    ui_clear
    echo "Bye."
}

main "$@"
