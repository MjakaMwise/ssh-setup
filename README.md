# ssh-setup

A menu-driven, end-to-end helper for SSH key setup: generate a key on the
**client** and provision it on the **server** — no manual `authorized_keys`
editing required.

```
$ ./ssh-setup.sh

== SSH Setup ==
What do you want to do?
  1) client               Client setup - generate a key and show it
  2) server               Server setup - paste a key, manage authorized_keys
  3) exit                 Exit
```

## Requirements

- `bash` (3.2 or newer) and OpenSSH (`ssh-keygen`)
- Optional: `whiptail` or `dialog` for the nicer menu UI — if neither is
  installed, the tool falls back to a plain numbered text menu, so it works
  on minimal boxes too.

## Usage

```sh
git clone https://github.com/MjakaMwise/ssh-setup.git
cd ssh-setup
./ssh-setup.sh
```

Do this on both machines, as the user who will log in, without `sudo`.

**Cancel** or **Esc** (**Ctrl-D** in the plain text menu) goes back one menu
and changes nothing.

### On the client machine

**Client setup → Generate a new SSH key**

1. Choose a key type (`ed25519` recommended, or `rsa4096`).
2. Pick a filename (defaults to `~/.ssh/id_ed25519` / `~/.ssh/id_rsa`). If
   that key exists already, the tool asks first. The old key is only replaced
   when the new one is ready.
3. Optionally set a comment and a passphrase. `ssh-keygen` asks for the
   passphrase itself, two times.
4. The public key is shown as plain text — copy that whole line. It is also
   saved next to the private key, in the file that ends with `.pub`.

**Client setup → List existing keys** shows any `~/.ssh/*.pub` you already
have, along with its fingerprint.

### On the server machine

**Server setup → Add a key (paste)**

Paste the public key line you copied from the client. `ssh-keygen` checks that
it is a real key. A key that is already there, even under another name, is not
added again. The new key goes to the end of `~/.ssh/authorized_keys`, with the
permissions that the SSH server wants (`~/.ssh` `700`, `authorized_keys`
`600`).

Before you close your connection to the server, try the new key in a second
window.

**Server setup → List authorized keys** shows every key currently
authorized, with its fingerprint. A line that is not a valid key is marked.

**Server setup → Remove a key** lets you pick a key from that list and
delete it.

Before every change the tool keeps a dated copy of the key file next to it,
for example `~/.ssh/authorized_keys.backup-2026-01-31_14-05-09`, and tells you
its name. To go back, copy it over `authorized_keys`. Delete old copies when you
no longer need them.

## Menu structure

```
SSH Setup
├── Client setup
│   ├── Generate a new SSH key
│   └── List existing keys
└── Server setup
    ├── Add a key (paste)
    ├── List authorized keys
    └── Remove a key
```

## Tests

```sh
tests/run.sh
```

This needs Docker. It builds a small test machine with its own SSH server and
goes through all menus there, with `whiptail`, with `dialog` and with plain
text. The container has no network, and nothing on your computer is touched.
It takes a few minutes. The tests pass on Debian 12 and Alpine Linux 3.25.
macOS was not tested.

## Project layout

```
ssh-setup.sh    entry point — top-level menu
lib/ui.sh       menu backend: whiptail → dialog → plain text fallback
lib/client.sh   client-side actions (generate/list keys)
lib/server.sh   server-side actions (add/list/remove authorized_keys entries)
tests/run.sh    runs tests/suite.sh in a throw-away container
```

## License

MIT — see [LICENSE](LICENSE).
