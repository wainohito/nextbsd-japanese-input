# Conversion engines

An engine is a folder. Put it in `engines` next to the others
(`/usr/local/lib/nbime/engines` for a package, which should depend on
nbime-common) and it is in Japanese Input's settings and in the Dock's
panel; nothing else has to be changed. Its name, in lower-case letters,
digits and `-`, is what the `Engine` setting holds.

    engines/NAME/engine.plist    what it is
    engines/NAME/start           starts its server

## start

An executable that becomes the server (`exec`), which speaks
[PROTOCOL.md](PROTOCOL.md). It gets

- `NBIME_SOCKET`: where to listen
- `NBIME_ENGINE`: its own folder
- `NBIME_DIR`: the folder with `bin`, `lib` and `engines`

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
