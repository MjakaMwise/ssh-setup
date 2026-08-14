# ssh-setup

A menu-driven, end-to-end helper for SSH key setup: generate a key on the
**client** and provision it on the **server** — no manual `authorized_keys`
editing required.

```
$ ./ssh-setup.sh

== SSH Setup ==
What do you want to do?
  1) Client setup — generate a key & copy it
  2) Server setup — paste a key & manage authorized_keys
  3) Exit
```

## Requirements

- `bash`, `ssh-keygen` (from OpenSSH)
- Optional: `whiptail` or `dialog` for the nicer menu UI — if neither is
  installed, the tool falls back to a plain numbered text menu, so it works
  on minimal boxes too.

## Usage

```sh
git clone https://github.com/MjakaMwise/ssh-setup.git
cd ssh-setup
./ssh-setup.sh
```

### On the client machine

**Client setup → Generate a new SSH key**

1. Choose a key type (`ed25519` recommended, or `rsa-4096`).
2. Pick a filename (defaults to `~/.ssh/id_ed25519` / `~/.ssh/id_rsa`).
3. Optionally set a comment and a passphrase.
4. The public key is printed to the terminal — copy that line.

**Client setup → List existing keys** shows any `~/.ssh/*.pub` you already
have, along with its fingerprint.

### On the server machine

**Server setup → Add a key (paste)**

Paste the public key line you copied from the client. It's validated,
deduplicated, and appended to `~/.ssh/authorized_keys` with the correct
permissions (`~/.ssh` `700`, `authorized_keys` `600`).

**Server setup → List authorized keys** shows every key currently
authorized, with its fingerprint.

**Server setup → Remove a key** lets you pick a key from that list and
delete it.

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

## Project layout

```
ssh-setup.sh   entry point — top-level menu
lib/ui.sh      menu backend: whiptail → dialog → plain text fallback
lib/client.sh  client-side actions (generate/list keys)
lib/server.sh  server-side actions (add/list/remove authorized_keys entries)
```

## License

MIT — see [LICENSE](LICENSE).
