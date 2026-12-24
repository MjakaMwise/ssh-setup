#!/usr/bin/env bash
# All tests. Runs inside the test container, started by run.sh.
#
# alice sits at the computer, bob is the account on the server. A real SSH
# server listens inside the container, so "can log in" is never a guess: alice
# logs in as bob with that key.

set -uo pipefail
export LANG=C.UTF-8 LC_ALL=C.UTF-8

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="$HERE/ssh-setup.sh"
FILE=/home/bob/.ssh/authorized_keys
passed=0 failed=0 OUT=""

# --- helpers -----------------------------------------------------------------

as() { local user="$1"; shift; su - "$user" -s /bin/bash -c "$*"; }
not() { ! "$@"; }

check() {
    local what="$1"; shift
    if "$@"; then
        passed=$((passed + 1)); echo "ok      $what"
    else
        failed=$((failed + 1)); echo "FAILED  $what"
        [ -z "$OUT" ] || printf '%s\n' "$OUT" | sed 's/^/        | /'
    fi
}

prepare_machine() {
    local user name
    for user in alice bob; do
        useradd -m -s /bin/bash "$user"
        echo "$user:$(head -c 18 /dev/urandom | base64)" | chpasswd 2>/dev/null
    done
    mkdir -p /run/sshd /keys
    ssh-keygen -A >/dev/null
    # New servers lock out an address for a while after refused keys. The tests
    # try refused keys on purpose. Old servers do not know this setting.
    local -a server=("$(command -v sshd)" -p 2222 -o ListenAddress=127.0.0.1 -o PasswordAuthentication=no)
    "${server[@]}" -o PerSourcePenalties=no 2>/dev/null || "${server[@]}"
    for name in old new other; do
        ssh-keygen -q -t ed25519 -N "" -C "$name@laptop" -f "/keys/$name"
    done
    chown -R alice: /keys
}

public() { cat "/keys/$1.pub"; }
without_name() { cut -d' ' -f1,2 "/keys/$1.pub"; }

can_login() {
    local key="$1"
    case "$key" in /*) ;; *) key="/keys/$key" ;; esac
    as alice "ssh -i $key -p 2222 -o IdentitiesOnly=yes -o BatchMode=yes \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -o LogLevel=ERROR bob@127.0.0.1 true" 2>/dev/null
}

fresh() {
    rm -rf /home/alice/.ssh /home/bob/.ssh
    chmod 755 /home/alice /home/bob
}

# The key file on the server as it is before the tool runs. Reads it from stdin.
server_file() {
    fresh
    mkdir -m 700 /home/bob/.ssh
    cat > "$FILE"
    chmod 600 "$FILE"
    cp "$FILE" /tmp/before
    chown -R bob: /home/bob/.ssh
}
unchanged() { cmp -s /tmp/before "$FILE" && ! ls "$FILE".* >/dev/null 2>&1; }

# Runs the tool with plain text menus and gives it these answers, one per line.
tool() {
    local user="$1"; shift
    OUT="$(printf '%s\n' "$@" | as "$user" "$TOOL" 2>&1)"
}
add_key()    { tool bob 2 1 "$1" "" 4 3; }
list_keys()  { tool bob 2 2 "" 4 3; }
remove_key() { tool bob 2 3 "$1" "$2" "" 4 3; }
says() { [[ "$OUT" == *"$1"* ]]; }
# The tool came back to its menus and was left with "Exit".
ended_normally() { [[ "$OUT" == *Bye.* ]]; }

# --- the server's key file ---------------------------------------------------

old_and_new_work() {
    check "$1: the old key still logs in" can_login old
    check "$1: the new key logs in" can_login new
}

test_add_to_any_file() {
    fresh; add_key "$(public new)"
    check "no key file yet: the new key logs in" can_login new
    check "no key file yet: right rights" test "$(stat -c %a /home/bob/.ssh "$FILE" | xargs)" = "700 600"

    printf '%s\n' "$(public old)" | server_file; add_key "$(public new)"
    old_and_new_work "normal file"

    printf '%s' "$(public old)" | server_file; add_key "$(public new)"
    old_and_new_work "no last line break"

    printf '%s' "$(without_name old)" | server_file; add_key "$(public new)"
    old_and_new_work "no last line break, key without a name"

    printf '%s\r\n' "$(public old)" | server_file; add_key "$(public new)"
    old_and_new_work "Windows line breaks"

    printf '%s\r\n%s' "$(public other)" "$(without_name old)" | server_file; add_key "$(public new)"
    old_and_new_work "Windows line breaks, none at the end"

    printf '# keys\n\n  %s\n# the end' "$(public old)" | server_file; add_key "$(public new)"
    old_and_new_work "a comment without a line break at the end"

    printf 'from="127.0.0.1",no-pty %s\n%s' "$(public old)" "$(public other)" | server_file
    add_key "$(public new)"
    old_and_new_work "several keys, one with options"
    check "several keys, one with options: the third key still logs in" can_login other

    printf '%s\n' "$(public old)" | server_file; add_key "  $(public new)  "$'\r'
    old_and_new_work "blanks and a Windows line break around the pasted key"
}

test_wrong_rights() {
    printf '%s\n' "$(public old)" | server_file
    chmod 777 /home/bob/.ssh; chmod 666 "$FILE"
    add_key "$(public new)"
    old_and_new_work "folder and file open to everybody"

    printf '%s\n' "$(public old)" | server_file; chmod 777 /home/bob
    check "home folder open to everybody: the server refuses keys" not can_login old
    tool bob 2 1 "$(public new)" y "" 4 3
    old_and_new_work "home folder open to everybody, repaired by the tool"

    printf '%s\n' "$(public old)" | server_file; chmod 777 /home/bob
    tool bob 2 1 "$(public new)" n "" 4 3
    check "home folder left open: the tool says how to repair it" says "chmod go-w /home/bob"

    printf '%s\n' "$(public old)" | server_file; chown root "$FILE"
    add_key "$(public new)"
    check "file of another user: nothing is changed" unchanged
    check "file of another user: the tool says what to do" says "chown"
    check "file of another user: the tool stays open" ended_normally
}

test_dated_copy() {
    local copy
    printf '%s' "$(public old)" | server_file; add_key "$(public new)"
    copy="$(ls "$FILE".backup-* 2>/dev/null)"
    check "add: the file from before is kept next to it" cmp -s /tmp/before "$copy"
    check "add: only bob can read the copy" test "$(stat -c '%a %U' "$copy" 2>/dev/null)" = "600 bob"
    check "add: the tool names the copy" says "$copy"

    printf '%s\n%s\n' "$(public old)" "$(public new)" | server_file
    tool bob 2 3 1 y "" 3 1 y "" 4 3
    check "remove: a copy for every change, also within one second" \
        test "$(find /home/bob/.ssh -name 'authorized_keys.backup-*' | wc -l)" = 2
}

test_refused_keys() {
    local what key
    while IFS='|' read -r what key; do
        printf '%s\n' "$(public old)" | server_file; add_key "$key"
        check "$what: refused, nothing is changed" unchanged
        check "$what: the tool stays open" ended_normally
    done <<EOF
nothing|
plain text|hello world
a made-up key|ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIabcdefg you@laptop
a made-up short key|ssh-ed25519 AAAA you@laptop
half a key|$(public new | cut -c1-60)
a key with the wrong kind|ssh-rsa $(cut -d' ' -f2,3 /keys/new.pub)
a private key|-----BEGIN OPENSSH PRIVATE KEY-----
EOF
}

test_accepts_every_kind_of_key() {
    local type
    for type in ecdsa rsa; do
        [ -f "/keys/$type" ] || as alice "ssh-keygen -q -t $type -N '' -f /keys/$type"
        fresh; add_key "$(public "$type")"
        check "$type key logs in" can_login "$type"
    done
    # A made-up public half, but in the exact form of a hardware security key.
    fresh; add_key "sk-ssh-ed25519@openssh.com $(printf '\0\0\0\032sk-ssh-ed25519@openssh.com\0\0\0\040%s\0\0\0\004ssh:' \
        "$(head -c 32 /dev/zero | tr '\0' x)" | base64 | tr -d '\n') token"
    check "the key of a hardware security key is accepted" grep -q "^sk-ssh-ed25519@openssh.com .* token$" "$FILE"
}

test_no_duplicates() {
    printf '%s\n' "$(public old)" | server_file; add_key "$(public old)"
    check "the same key again: not added" unchanged
    printf '%s\n' "$(public old)" | server_file; add_key "$(without_name old) new name"
    check "the same key with another name: not added" unchanged
    printf '%s\r\n' "$(public old)" | server_file; add_key "$(public old)"
    check "the same key in a Windows file: not added" unchanged
    printf 'no-pty %s\n' "$(public old)" | server_file; add_key "$(public old)"
    check "the same key behind options: not added" unchanged
    # Two keys on one line: the server only knows the first one.
    printf '%s%s\n' "$(public other)" "$(public old)" | server_file; add_key "$(public old)"
    check "a key that is only part of another line is added" can_login old
}

test_list() {
    fresh; list_keys
    check "list without a file: says there are none" says "No keys"
    printf '%s' "$(public old)" | server_file; list_keys
    check "list shows a single key without a line break" says "old@laptop"
    printf '%s\n%s' "$(public old)" "$(public new)" | server_file; list_keys
    check "list shows the last key without a line break" says "new@laptop"
    printf '\r\n# comment\r\n%s\r\n' "$(public old)" | server_file; list_keys
    check "list skips empty lines and comments of a Windows file" says "1. 256"
    check "list: nothing but the key is listed" not says "2. "
    printf '%s\nssh-ed25519 AAAAbroken\n' "$(public old)" | server_file; list_keys
    check "list marks a line that is no key" says "not a valid key"
    check "listing changes nothing" unchanged
    printf '%s\n' "$(public old)" | server_file; chown -R root: /home/bob/.ssh; list_keys
    check "list of a file that bob may not read: does not say there are none" not says "No keys"
    check "list of a file that bob may not read: the tool stays open" ended_normally
}

test_remove() {
    printf '# keys\n%s\n%s\n%s' "$(public other)" "$(public old)" "$(public new)" | server_file
    remove_key 2 n
    check "remove, answer no: nothing is changed" unchanged
    remove_key 2 y
    check "remove: this key cannot log in any more" not can_login old
    check "remove: the key before it still logs in" can_login other
    check "remove: the key after it still logs in" can_login new
    check "remove: comments stay" grep -q '^# keys$' "$FILE"
    check "remove: right rights" test "$(stat -c '%a %U' "$FILE")" = "600 bob"

    printf '%s\n%s' "$(public old)" "$(public new)" | server_file; remove_key 2 y
    check "remove the last key without a line break" not can_login new
    check "remove the last key without a line break: the other one stays" can_login old

    printf '%s\r\n%s\r\n' "$(public old)" "$(public new)" | server_file; remove_key 1 y
    check "remove from a Windows file" not can_login old
    check "remove from a Windows file: the other one stays" can_login new

    printf '%s\n%s\n' "$(public old)" "$(public new)" | server_file
    as bob "mv .ssh/authorized_keys .ssh/shared; ln -s shared .ssh/authorized_keys"; remove_key 1 y
    check "remove from a linked file: the link stays" test -L "$FILE"
    check "remove from a linked file: the key is gone from the file behind it" not grep -q old@laptop /home/bob/.ssh/shared
    check "remove from a linked file: the other key still logs in" can_login new

    printf '%s\n%s\n' "$(public old)" "$(without_name old) second" | server_file; remove_key 1 y
    check "the same key is there twice: the tool says it can still log in" says "still"

    printf '%s\n' "$(public old)" | server_file; remove_key 1 y
    check "removing the only key: the tool warns" says "only key"
}

test_someone_elses_home() {
    printf '%s\n' "$(public old)" | server_file
    OUT="$(printf '2\n1\n%s\n\n4\n3\n' "$(public new)" | HOME=/home/bob "$TOOL" 2>&1)"
    check "root in the home folder of bob: nothing is changed" unchanged
    check "root in the home folder of bob: the tool says why" says "belongs to"
}

test_key_folder_of_somebody_else() {
    fresh; mkdir -m 755 /home/alice/.ssh       # made with sudo, so it is root's
    tool alice 1 1 1 "" "" n "" 3 3
    check "a key folder that alice may not write: the tool says what to do" says "chown"
    check "a key folder that alice may not write: the tool stays open" ended_normally
    check "a key folder that alice may not write: no half-made key" test -z "$(ls -A /home/alice/.ssh)"
}

# --- the same tool on a real screen, with keys pressed one after the other ---

UI=plain
SOCKET="" number=0

on_screen() { tmux -S "$SOCKET" "$@"; }
start() {
    [ -z "$SOCKET" ] || on_screen kill-server 2>/dev/null
    number=$((number + 1)); SOCKET="/tmp/screen-$number"
    as "$1" "export LC_ALL=${LOCALE:-C.UTF-8}; tmux -u -f /dev/null -S $SOCKET new-session -d -x ${COLS:-80} -y ${ROWS:-24} \
        'PATH=/opt/ui/$UI:\$PATH $TOOL; echo \"[ended \$?]\"; sleep 600'"
}
# What the user sees. Plain text may be longer than the screen, so there it is
# everything since the last key press.
screen() {
    if [ "$UI" = plain ]; then on_screen capture-pane -p -J -S -; else on_screen capture-pane -p -J; fi
}
see() {
    local i
    for i in $(seq 100); do
        # The short wait: nobody types before the box is fully drawn.
        screen | grep -qF -- "$1" && { sleep 0.2; return 0; }
        sleep 0.05
    done
    OUT="$(echo "waited for: $1"; screen | grep -v '^ *$')"
    return 1
}
press() {
    # Plain menus write below each other: start every step with an empty screen.
    [ "$UI" != plain ] || on_screen send-keys -R \; clear-history
    on_screen send-keys "$@"
    sleep 0.05
}
write() { on_screen set-buffer -- "$1"; on_screen paste-buffer; sleep 0.1; }
pick() {
    local i
    if [ "$UI" = plain ]; then press "$1" Enter; return; fi
    for ((i = 1; i < $1; i++)); do press Down; done
    press Enter
}
enter() { press Enter; }
# The two buttons of a question. It starts on Yes, or on No when it is about
# deleting something. "yes_" and "no_" know nothing about that, so say it.
yes_()          { if [ "$UI" = plain ]; then press y Enter; else press Enter; fi; }
no_()           { if [ "$UI" = plain ]; then press n Enter; else press Tab; press Enter; fi; }
yes_careful()   { if [ "$UI" = plain ]; then press y Enter; else press Tab; press Enter; fi; }
no_careful()    { if [ "$UI" = plain ]; then press n Enter; else press Enter; fi; }
cancel()        { if [ "$UI" = plain ]; then press C-d; else press Escape; fi; }
# From a list to <Cancel>, and from a text field to <Cancel>.
cancel_list()   { if [ "$UI" = whiptail ]; then press Tab; fi; press Tab; press Enter; }
cancel_text()   { press Tab; press Tab; press Enter; }
scroll_down()   { [ "$UI" = plain ] || press PageDown PageDown; }
close_long()    { if [ "$UI" = whiptail ]; then press Tab; fi; press Enter; }

# Goes through the steps in order and stops at the first one that fails. A step
# is the name of a function, or the name and one argument.
walk() {
    local step
    for step in "$@"; do
        case "$step" in
            *" "*) "${step%% *}" "${step#* }" || return 1 ;;
            *) "$step" || return 1 ;;
        esac
    done
}

MAIN="What do you want to do?"
CLIENT="List existing keys"
SERVER="List authorized keys"

to_client()   { walk "start alice" "see $MAIN" "pick 1" "see $CLIENT"; }
to_type()     { walk to_client "pick 1" "see Choose a key type"; }
to_filename() { walk to_type "pick 1" "see Filename"; }
to_replace()  { walk to_filename enter "see already exists"; }
to_server()   { walk "start bob" "see $MAIN" "pick 2" "see $SERVER"; }
to_paste()    { walk to_server "pick 1" "see Paste the public key"; }
to_remove()   { walk to_server "pick 3" "see Select a key"; }
to_protect()  { walk enter "see Comment" enter "see Protect the key"; }

folder() { (cd "/home/$1/.ssh" 2>/dev/null && find . -type f -exec sha256sum {} + | sort); }
alice_has_a_key() {
    fresh
    as alice "mkdir -m 700 .ssh; ssh-keygen -q -t ed25519 -N '' -C first -f .ssh/id_ed25519"
}

test_whole_way() {
    local pub key=/home/alice/.ssh/id_ed25519
    fresh
    check "$UI: make a key" walk to_filename to_protect no_ "see ssh-ed25519 AAAA"
    pub="$(cat "$key.pub" 2>/dev/null || echo "no public key was made")"
    check "$UI: the whole public key is on the screen in one piece" see "$pub"
    check "$UI: right rights" test "$(stat -c %a "$key" "$key.pub" | xargs)" = "600 644"
    check "$UI: look at the key again, in one piece" walk enter "see $CLIENT" "pick 2" "see id_ed25519.pub" "pick 1" "see $pub"

    check "$UI: paste it on the server" walk to_paste "write $pub" enter "see Key added"
    check "$UI: log in with it" can_login "$key"
    check "$UI: it is in the list" walk enter "see $SERVER" "pick 2" "see $(cut -d' ' -f3 <<<"$pub")"
    check "$UI: remove it" walk enter "see $SERVER" "pick 3" "see Select a key" "pick 1" "see only key" yes_careful "see Key removed"
    check "$UI: it cannot log in any more" not can_login "$key"
}

test_cancel_everywhere() {
    local before
    alice_has_a_key
    before="$(folder alice)"
    check "$UI: cancel in the main menu ends the tool" walk "start alice" "see $MAIN" cancel "see [ended 0]"
    check "$UI: cancel in the client menu" walk to_client cancel "see $MAIN"
    check "$UI: cancel at the kind of key" walk to_type cancel "see $CLIENT"
    check "$UI: cancel at the file name" walk to_filename cancel "see $CLIENT"
    check "$UI: cancel at the question to replace a key" walk to_replace cancel "see $CLIENT"
    check "$UI: no at the question to replace a key" walk to_replace no_careful "see $CLIENT"
    check "$UI: cancel at the comment, after yes to replace" walk to_replace yes_careful "see Comment" cancel "see $CLIENT"
    check "$UI: cancel at the passphrase question" walk to_replace yes_careful "see Comment" enter "see Protect the key" cancel "see $CLIENT"
    check "$UI: Ctrl-C while the passphrase is typed" walk to_replace yes_careful "see Comment" enter "see Protect the key" yes_ \
        "see Enter passphrase" "press C-c" "see No key was made" enter "see $CLIENT"
    check "$UI: cancel when choosing a key to look at" walk to_client "pick 2" "see id_ed25519.pub" cancel "see $CLIENT"
    check "$UI: after all that the old key is untouched" test "$before" = "$(folder alice)"

    printf '%s\n%s' "$(public old)" "$(public new)" | server_file
    before="$(folder bob)"
    check "$UI: cancel in the server menu" walk to_server cancel "see $MAIN"
    check "$UI: cancel when pasting" walk to_paste cancel "see $SERVER"
    check "$UI: Escape or Ctrl-D on a message" walk to_server "pick 2" "see old@laptop" cancel "see $SERVER"
    check "$UI: cancel when choosing a key to remove" walk to_remove cancel "see $SERVER"
    check "$UI: cancel at the question to remove" walk to_remove "pick 1" "see Remove this key?" cancel "see $SERVER"
    check "$UI: Enter without reading does not remove a key" walk to_remove "pick 1" "see Remove this key?" enter "see $SERVER"
    check "$UI: after all that the server's file is untouched" test "$before" = "$(folder bob)"
}

# whiptail does not know the Escape key on every system (Alpine Linux).
escape_works() {
    [ "$UI" != whiptail ] || walk "start alice" "see $MAIN" cancel "see [ended"
}

test_cancel_buttons() {
    alice_has_a_key
    check "$UI: the Cancel button in the main menu" walk "start alice" "see $MAIN" cancel_list "see [ended 0]"
    check "$UI: the Cancel button in the client menu" walk to_client cancel_list "see $MAIN"
    check "$UI: the Cancel button at the kind of key" walk to_type cancel_list "see $CLIENT"
    check "$UI: the Cancel button at the file name" walk to_filename cancel_text "see $CLIENT"
    check "$UI: the Cancel button at the comment" walk to_replace yes_careful "see Comment" cancel_text "see $CLIENT"
    check "$UI: the Cancel button when choosing a key to look at" walk to_client "pick 2" "see id_ed25519.pub" cancel_list "see $CLIENT"
    printf '%s\n' "$(public old)" | server_file
    check "$UI: the Cancel button in the server menu" walk to_server cancel_list "see $MAIN"
    check "$UI: the Cancel button when pasting" walk to_paste cancel_text "see $SERVER"
    check "$UI: the Cancel button when choosing a key to remove" walk to_remove cancel_list "see $SERVER"
}

test_replace_key() {
    local old key=/home/alice/.ssh/id_ed25519
    alice_has_a_key
    old="$(cat "$key.pub")"
    check "$UI: replace a key" walk to_replace yes_careful "see Comment" enter "see Protect the key" no_ "see ssh-ed25519 AAAA" enter "see $CLIENT"
    check "$UI: the key is a new one" test "$old" != "$(cat "$key.pub")"
    check "$UI: both halves belong together" test "$(as alice "ssh-keygen -y -f $key" | cut -d' ' -f2)" = "$(cut -d' ' -f2 "$key.pub")"
    check "$UI: nothing else is left in the folder" test "$(find /home/alice/.ssh -mindepth 1 | wc -l)" = 2
}

test_names_that_would_do_harm() {
    local name
    printf '%s\n' "$(public old)" | server_file
    for name in authorized_keys ../key .hidden -f; do
        tool bob 1 1 1 "$name" "" 3 3
        check "a key file cannot be called $name" unchanged
        check "a key file cannot be called $name: the tool stays open" ended_normally
    done
}

test_passphrase() {
    local key=.ssh/id_ed25519
    fresh
    check "$UI: asks again when the two passphrases differ" walk to_filename to_protect yes_ "see Enter passphrase" "write secret one" enter \
        "see again" "write typo" enter "see do not match"
    check "$UI: the passphrase is not in the list of running programs" not pgrep -f "ssh-keygen .*-N"
    check "$UI: makes the key when they are the same" walk "write secret two" enter "see again" "write secret two" enter "see ssh-ed25519 AAAA"
    check "$UI: the key opens with the passphrase" as alice "ssh-keygen -y -P 'secret two' -f $key >/dev/null 2>&1"
    check "$UI: the key does not open without it" not as alice "ssh-keygen -y -P '' -f $key >/dev/null 2>&1"
}

test_paste_of_several_lines() {
    # What you get when you copy a private key, or a key that was broken into lines.
    printf '%s\n%s\n' "$(public old)" "$(public new)" | server_file
    check "$UI: several pasted lines are refused" walk to_paste "write $(cat /keys/new)
" "see not a valid"
    sleep 0.5
    check "$UI: the other lines press no buttons" walk enter "see $SERVER" unchanged
}

test_long_list() {
    local i
    for i in $(seq 12); do
        ssh-keygen -q -t ed25519 -N "" -C "person$i@example" -f /tmp/k; cat /tmp/k.pub; rm -f /tmp/k /tmp/k.pub
    done | server_file
    check "$UI: a long list can be read to the end" walk to_server "pick 2" "see 256 SHA256" scroll_down "see person12@example"
    check "$UI: a long list can be closed" walk close_long "see $SERVER"
    check "$UI: every key can be chosen in the remove menu" walk to_remove "pick 12" "see person12@example"
}

test_menu_stays_in_its_box() {
    printf '%s\n%s a very long name that somebody gave to the key of the office computer\n' "$(public old)" "$(without_name new)" | server_file
    check "$UI: the remove menu opens" to_remove
    OUT="$(screen)"
    check "$UI: long names stay inside the frame" test -z "$(screen | grep -v -e '^ *[│┌└├]' -e '^ *$')"
}

test_server_without_utf8() {
    local LOCALE=C
    check "$UI: menu texts are complete on a server without UTF-8" walk "start alice" "see $MAIN" "see manage authorized_keys"
}

test_small_terminal() {
    local COLS=46 ROWS=16
    printf '%s\n' "$(public old)" | server_file
    check "$UI: works in the small window of a phone" walk to_paste "write $(public new)" enter "see Key added"
}

test_scripts_are_clean() {
    command -v shellcheck >/dev/null || return 0
    cd "$HERE" || return 1
    OUT="$(shellcheck -x ssh-setup.sh lib/*.sh tests/*.sh 2>&1)"
    check "shellcheck finds nothing" test -z "$OUT"
}

# --- run ---------------------------------------------------------------------

prepare_machine
test_scripts_are_clean
test_add_to_any_file
test_wrong_rights
test_dated_copy
test_refused_keys
test_accepts_every_kind_of_key
test_no_duplicates
test_list
test_remove
test_names_that_would_do_harm
test_someone_elses_home
test_key_folder_of_somebody_else
for UI in plain whiptail dialog; do
    test_whole_way
    if escape_works; then
        test_cancel_everywhere
    else
        echo "skipped $UI: the Escape key, $UI does not know it on this system"
    fi
    test_replace_key
    test_passphrase
    test_paste_of_several_lines
    test_long_list
    test_small_terminal
    [ "$UI" = plain ] || { test_cancel_buttons; test_menu_stays_in_its_box; test_server_without_utf8; }
done
on_screen kill-server 2>/dev/null

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
