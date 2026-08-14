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

    while true; do
        local choice
        choice="$(ui_menu "SSH Setup" "What do you want to do?" \
            client "Client setup — generate a key & copy it" \
            server "Server setup — paste a key & manage authorized_keys" \
            exit   "Exit")" || break

        case "$choice" in
            client)   client_menu ;;
            server)   server_menu ;;
            exit|"")  break ;;
        esac
    done

    clear 2>/dev/null || true
    echo "Bye."
}

main "$@"
