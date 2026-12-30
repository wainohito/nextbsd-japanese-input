# Conversion engines

An engine is a folder with everything it needs. Put it in
`~/Library/NBIME/engines` for one user, or in
`/usr/local/lib/nbime/engines` for all (a package, which should depend on
nbime-common), and it is in Japanese Input's settings and in the Dock's
panel; nothing else has to be changed. The user's own comes before one of
the same name for all. Its name, in lower-case letters,
digits and `-`, is what the `Engine` setting holds.

    engines/NAME/engine.plist    what it is
    engines/NAME/start           starts its server

## start

An executable that becomes the server (`exec`), which speaks
[PROTOCOL.md](PROTOCOL.md). It gets

- `NBIME_SOCKET`: where to listen
- `NBIME_ENGINE`: its own folder

It must stay in the foreground: daemon(8) looks after it and starts it
again when it dies. Only the engine that is chosen runs. When another is
chosen, that one has 15 seconds to answer `PING`; until then the first
stays in use.

## engine.plist

A property list.

| Key | |
|---|---|
| `Format` | 1 |
| `Type` | `converter`: reading in, candidates out. Others are ignored; the name is kept free for input methods that handle the keys themselves |
| `Name` | on screen |
| `Summary` | a few words on what it is like |
| `Memory` | about how much its server takes, in MB |
| `Order` | its place in the list, the lowest first |
| `License` | SPDX |
| `Version` | written by make-engines-pkg.sh |
| `Options` | settings of its own, a list |

`Name`, `Summary` and every `Title` are a string, or one for each language:
`{ en = "..."; ja = "..."; }`.

An option:

| Key | |
|---|---|
| `Key` | where it is kept, in the defaults domain org.nextbsd.NBInputMethod; not the name of a setting that is there already (NBIMEShared.h) |
| `Type` | `switch` (a BOOL) or `choice` (a string) |
| `Title`, `Default` | |
| `Choices` | for a choice: `Value`, `Title` and `File`, in the engine's folder; without the file it isn't offered |
| `Requires` | the `Key` of a switch above it that has to be on |
| `Request` | the line that tells the running server, `%@` being `on`, `off` or the value. Without it the server is started again |

`start` reads the options itself (`defaults read`); server-azookey is an
example.

What the keys do (Space, F6 to F10, Control-T, the arrows) is the input
method's own and the same with every engine.

## Adding engines in the settings

Find Engines... in Japanese Input fetches a list (only when it is pressed)
and offers what isn't installed. Add downloads one into
`~/Library/NBIME/engines`, for that user; Remove takes it away again, and
Update appears when the list has another version. No administrator is
needed and nothing runs as root. Engines from packages have no Remove, and
the one in use can't be removed.

The list is a file signed with an ssh key. `nbime-engine.sh` checks the
signature (`ssh-keygen -Y verify`, in the base system), then the size and
the SHA-256 the list gives for the archive, and changes nothing when one
is wrong. An address has to be https (or a local file). A list older
than the last one this user had is refused, by its `Serial`, the time it
was made (`~/Library/NBIME/catalog.serial`). Somebody who has never had a
list can't tell an old one.

To offer engines:

    ARCHIVE=1 pkg/make-engines-pkg.sh shunti DIR      an archive for each
    pkg/make-catalog.sh DIR KEY                       catalog.plist and .sig

Publish the folder, and put two files next to `bin` and `engines` on the
computers (`/usr/local/lib/nbime`):

    catalog.conf      { URL = "https://.../catalog.plist"; }
    catalog.signers   nbime namespaces="nbime-engines" ssh-ed25519 AAAA...

Without them the settings have no such button. nbime-common has those in
`pkg/`: this repository's release `engines`.
