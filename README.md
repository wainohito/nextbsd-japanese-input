# Japanese Input for the NextBSD Desktop

[日本語](#日本語) · [English](#english)


## As part of the desktop

`gmake` and `gmake install` at the top build the GNUstep parts: the input
method (`frontend`), its Dock extra and its settings app. With
`GNUSTEP_INSTALLATION_DOMAIN=SYSTEM` they go to `/System`, which is how
nextbsd-desktop builds them. The conversion engines are packages of their
own (`pkg/make-engines-pkg.sh`), in `/usr/local/lib/nbime`: nbime-mozc, the
standard one, and nbime-azookey and nbime-shunti, which can be added.

Without the engines, the input method changes nothing in any app and the
Dock shows no extra. It never runs in root's processes (the login window),
and never in a password field: what is typed there isn't composed, sent to
an engine or learned.

## 日本語

[NextBSD](https://github.com/nextbsd) のデスクトップ（WindowServer と GNUstep）のための日本語入力プログラムです。

- **NBInputMethod.bundle**：GNUstep のアプリ（TextEdit、Workspace など）で日本語を入力します。アプリにもライブラリにも手を入れずに、GSAppKitUserBundles で読み込まれます。使うかどうかはユーザごとで、設定のアプリの「日本語入力を使う」で切り替えます。使わないユーザのアプリには読み込まれず、変換サーバも Dock のタイルも動きません。
- **JapaneseInput.dockextra**：Dock の入力のタイルです。前面のアプリの入力モード（あ／A）を表示します。クリックするとパネル、右クリックするとメニューが出て、モードと変換エンジンを切り替えます。
- **JapaneseInput.app**：設定のアプリです（変換、入力、辞書と学習）。
- **変換サーバ**：nbime-mozc（[Mozc](https://github.com/google/mozc)。標準。速くて軽い）と nbime-azookey（[azooKey](https://github.com/azooKey/AzooKeyKanaKanjiConverter) と Zenzai。賢い。なくてもかまいません）と nbime-shunti（[shuntelligence](https://github.com/shuntilettuce/Japanese-IME-for-HarmonyOS-next/releases/tag/shuntelligence-open-v2)。小さな AI モデルで高精度。なくてもかまいません）。別のプロセスで、選んだものだけが動きます。エンジンは `engines` にフォルダを置くだけで増やせます（[ENGINES.md](ENGINES.md)）。
- **Browser.app と Terminal.app**：NextBSD の WebKit（GNUstep の層）と Terminal に、入力メソッドを受け取る変更を加えたものです（`webkit-gnustep/`、`terminal/`）。変更はパッチの形で置いてあり、NextBSD に提案する予定です（[nextbsd/nextbsd#903](https://github.com/nextbsd/nextbsd/issues/903)）。

### キー

| キー | 働き |
|---|---|
| かな、ひらがな、カタカナ／右 ⌘ だけを押して離す | 日本語入力オン |
| 英数、無変換／左 ⌘ だけを押して離す | 確定して日本語入力オフ |
| 半角/全角、Ctrl+Space | オンとオフを切り替える |
| Space、変換 | 変換、次の候補 |
| ← → ／ Shift+← → | 文節を移る／文節を縮める・伸ばす |
| 1〜9 | 候補を選ぶ |
| Return | 確定 |
| Esc、BackSpace | 読みに戻る |
| F6〜F10（Ctrl+U/I/O/P/T） | ひらがな、カタカナ、半角カタカナ、全角英字、半角英字 |

### 入れ方

NextBSD で、デスクトップのユーザとして実行します。

```sh
make -C server-mozc
server-mozc/get-mozc.sh              # FreeBSD の ja-mozc-server から Mozc のサーバを取り出す
server-azookey/build.sh              # azooKey も使うとき。Swift 6 と azooKey の llama.cpp が必要（下を参照）
./install.sh
```

install.sh は、Terminal と WebKit の元のソースを fetch-upstream.sh で取ってきて、パッチを当ててからビルドします。NSGlobalDomain の GSAppKitUserBundles に NBInputMethod.bundle を追加するので、各アプリは次に起動したときから日本語を入力できます。Dock のタイルは、Dock を起動し直すか、ログインし直すと出ます。

日本語のファイル名を扱うには、GNUstep の文字列を UTF-8 にする必要があります（GNUSTEP_STRING_ENCODING）。install.sh は ~/.login_conf にこれを書きます。次のログインから有効になります。

### パッケージ

ビルドしたものは、全ユーザ用の pkg（NextBSD-ja-input）にまとめられます。日本語化のパッケージ NextBSD-ja が先に必要です。できあがった pkg と入れ方は [nextbsd-ja](https://github.com/wainohito/nextbsd-ja) の Releases にあります。

```sh
pkg/make-input-pkg.sh 出力先         # ./install.sh のあとで
```

これは NextBSD の公式のものではありません。

詳しいこと（設定の項目、テスト、変換サーバのビルド）は [English](#english) の節にあります。

## English

Japanese input for the [NextBSD](https://github.com/nextbsd) desktop
(its WindowServer and GNUstep back end): an input method for GNUstep
apps, a Dock extra, a settings app, and three conversion engines. Web pages
in Browser.app and Terminal.app take it with the patches in
`webkit-gnustep/` and `terminal/`, proposed in
[nextbsd/nextbsd#903](https://github.com/nextbsd/nextbsd/issues/903).

### Architecture

```
 GNUstep app (NSTextView, field editors: any NSTextInput client)
   │ interpretKeyEvents:  →  +[NSInputManager currentInputManager]
   ▼
 NBInputMethod.bundle (frontend/, loaded through GSAppKitUserBundles)
   NBIMLoader       +currentInputManager returns NBInputManager; the mode
                    keys type nothing: they come as key events with no
                    characters (libs-back#51), told apart by the keysym
                    seen in -[NextBSDServer _keyEvent:]
   NBInputManager   modes, romaji to kana, segments, candidates, commit
   NBCandidatePanel candidates at the caret
   NBEngineClient   UNIX socket client (PROTOCOL.md)
   │  CONVERT <left context> <kana>
   ▼
 the engine chosen, a server (/tmp/nbime-<uid>/<engine>.sock)
   nbime-mozc      C, drives a mozc_server of its own          ~5 ms, ~30 MB
   nbime-shunti    C++, shuntelligence                         ~12 ms, ~130 MB
   nbime-azookey   Swift, AzooKeyKanaKanjiConverter + Zenzai   ~50 ms, ~150 MB

 state ──► NSDistributedNotificationCenter "org.nextbsd.NBInputMethod.state"
   JapaneseInput.dockextra (dockextra/): the Dock's tile, panel and menu
   JapaneseInput.app (settings/): the settings
```

- No change to libs-back, libs-gui or any app for GNUstep's text views:
  GNUstep loads user AppKit bundles and routes every key through
  NSInputManager.
- The preedit is drawn inline in NSTextViews (underlined; the focused
  segment thick). Clients that take marked text (the patched WebView and
  TerminalView) draw it themselves. The panel at the caret lists the
  candidates.
- The engines are separate processes: GNUstep Foundation (libobjc2) and
  Swift's Foundation never share one, and an engine can be switched or
  restarted without the apps.
- Typed characters come from the event's characters (with Shift):
  NextBSD's back end gives charactersIgnoringModifiers without it.

### Keys

| Key | Composing (reading) | Converting (segments) |
|---|---|---|
| Ctrl+Space, 半角/全角 | toggle (commits first) | toggle (commits first) |
| かな, ひらがな, カタカナ | Japanese on | Japanese on |
| 英数, 無変換 | commit, Japanese off | commit, Japanese off |
| 変換 | convert (as Space) | next candidate |
| right ⌘ / left ⌘ alone (CommandTap) | as かな / 英数 | as かな / 英数 |
| a-z, punctuation | add to the reading | commit, start the next reading |
| Shift+A-Z | the rest of this reading as typed | commit, start such a reading |
| Space | convert into segments | open the list / next candidate |
| Shift+Space, ↑ | | previous candidate |
| ↓, Tab | | open the list / next candidate |
| ← / → | commit, the key acts | the previous / next segment |
| Shift+← / Shift+→ | | shrink / grow the segment |
| 1-9 | | choose from the open list |
| Return | commit the kana | commit every segment |
| BackSpace | delete | back to the reading |
| Esc | cancel | close the list, else back to the reading |
| F6 / Ctrl+U | hiragana | the segment in hiragana |
| F7 / Ctrl+I | katakana | ... katakana |
| F8 / Ctrl+O | half-width katakana | ... half-width katakana |
| F9 / Ctrl+P | full-width romaji (again: UPPER, Capital) | ... |
| F10 / Ctrl+T | half-width romaji (again: UPPER, Capital) | ... |

F6-F10 never commit. The preedit is not undoable and does not mark the
document edited; the commit is one ordinary insertText:. The toggle key
can be changed (ToggleKey: Ctrl+Space, Ctrl+Shift+Space, Alt+\` or none).

### Build and install

On NextBSD, as the desktop user:

```sh
make -C server-mozc
server-mozc/get-mozc.sh       # mozc_server, from FreeBSD's ja-mozc-server
server-azookey/build.sh       # only for azooKey too; see "The azooKey server" below
./install.sh
```

| What | Where |
|---|---|
| nbime-start.sh, nbime-engine.sh | ~/Library/NBIME/bin |
| the engines | ~/Library/NBIME/engines |
| NBInputMethod.bundle | ~/Library/Bundles |
| JapaneseInput.dockextra | ~/Library/DockExtras |
| JapaneseInput.app, Terminal.app | ~/Applications |
| libWebKit.so (Browser.app's pages) | ~/Library/Libraries |

install.sh runs fetch-upstream.sh when `terminal/src` or
`webkit-gnustep/src` is missing. It fetches nextbsd/apps-terminal at
bb8297f and the GNUstep layer of nextbsd/WebKit (branch gnustep,
Source/WebKit/UIProcess/API/wpe/gnustep) at 327cd897, keeps them in
`upstream/` and applies `nbime-input-method.patch` in `src/`.

It then adds the bundle to NSGlobalDomain GSAppKitUserBundles (apps load
it when they next start; ExcludedApps, by default Dock and
WorkspaceBackground, are left out), points the Dock's Terminal at
~/Applications/Terminal.app (Dock.plist.nbime-bak is the one before), and
writes ~/.login_conf with GNUSTEP_STRING_ENCODING=NSUTF8StringEncoding.
GNUstep takes C strings and file names as Latin-1 otherwise, whatever
LANG says, so Japanese file names fail (Workspace can't rename to one).
loginwindow applies ~/.login_conf at the next login.

The Dock loads extras only when it starts, and the login session starts
it once: log in again, or quit the Dock and start
/System/Library/CoreServices/Dock.app/Dock with the session's environment
(GNUstep.sh and GNUSTEP_CONFIG_FILE).

~/Library/Libraries comes before /System/Library/Libraries in the
session's LD_LIBRARY_PATH, so the patched libWebKit.so replaces the
system's for this user only. Remove ~/Library/Libraries/libWebKit.so* to
go back, and after a system update of WebKit.

Undo: turn off "Use Japanese input" in the settings app, and remove the
files above.

### On or off, for each user

Japanese input is on for a user whose NSGlobalDomain GSAppKitUserBundles
has NBInputMethod.bundle. "Use Japanese input" in the settings app
(NBIMESetTurnedOn in `shared/`) adds it to that list or takes it out, and
leaves other bundles there alone; when it was the only one, the key goes.
Another program can do the same (a first-login assistant, say), then post
the distributed notification `org.nextbsd.NBInputMethod.settingsChanged`
with Key `TurnedOn` and Value.

Turned on, apps use it when they next open. Turned off, apps already
running have the bundle until they quit, but it steps aside at once. The
engine servers and the Dock's tile run only for users who have it on.
A list in GlobalDefaults (the NextBSD-ja-input package has one) turns it on
for every user without a list of their own.

The Japanese keys need a libs-back with nextbsd-gnustep-corelibs/libs-back#51.
They reach the input method through the view with the keyboard, so they
switch it where text is typed. NextBSD 27.0 is built from the `beta`
branch, which takes the keys from the back end itself.

Japanese text also needs a font with kana and kanji (for example Noto
Sans JP): the theme's Inter falls back to it through fontconfig.

### Web pages and Terminal

NextBSD's WebView sends keys straight to WebKit and has no input method.
The patch adds a WebKitInputMethodContext subclass that tells WebView when
an editable element has the focus, where the caret is and the text around
it. While one has the focus, keys go through interpretKeyEvents:, marked
text becomes WebKit's preedit and insertText: a commit. A key the input
manager only passes on goes to WebKit as the key, as before. A click while
composing commits first: WebView holds the mouse event until a script's
round trip to the web process is done, or WebKit would drop the text.

NextBSD's Terminal reads keys itself. With the patch, TerminalView takes
marked text: keys go through interpretKeyEvents: first, a key's own
characters and doCommandBySelector: reach the shell as before (escape
sequences unchanged), a commit is sent as typed, and the preedit is drawn
over the cursor cell by cell. Control keys go straight to the shell,
except while composing and Ctrl+Space.

### The engines and their servers

An engine describes itself in engines/NAME/engine.plist, and
engines/NAME/start becomes its server: [ENGINES.md](ENGINES.md). The
settings and the Dock show what is there; the code names none but mozc,
the default. Where the chosen one isn't installed, mozc is used, or else
the first by name.

Only the chosen one runs. Changing engines (NBIMEChooseEngine) starts the
new server, waits until it answers, moves the setting and the apps over,
and then stops the other; when it doesn't answer, everything stays as it
was. test/switchtest goes through them all.

Engines can also be added, updated and removed in the settings, for one
user and without an administrator, from a signed list (nbime-engine.sh,
settings/JICatalog.m; ENGINES.md). No list is published yet.

The server runs under daemon(8), which starts it again 2 s after it
exits (logs: ~/Library/Logs/NBIME-*.log, pid files in /tmp/nbime-UID).
nbime-start.sh is run by the Dock extra when the Dock starts (so at
login), by the IME when it can't reach a server (at most every 30 s; it
then waits up to 3 s), and by the settings app and the Dock extra. It is not a LaunchAgent yet: launchd gives graphical logins no
per-user session (nextbsd/nextbsd-userland#372).

nbime-start.sh takes its directory from where it is: the programs can
also live in /Local/Library/NBIME for every user. NBIMEProgramDir() picks
~/Library/NBIME when bin/nbime-start.sh is there, else /Local/Library/NBIME.

### Settings

All in the defaults domain `org.nextbsd.NBInputMethod`, shared by every
app (shared/NBIMEShared.h lists them): Engine, Punctuation, FullWidthSpace,
StartInJapanese, LiveConversion, CommandTap, Learning, ToggleKey, KeyStyle, ExcludedApps, and the engines' own (azooKey: Zenzai,
ZenzaiModel). A change
posts `org.nextbsd.NBInputMethod.settingsChanged`; apps apply it at once.
An app's own `NBIMEngine` default overrides Engine (the tests use it).
The mode (あ / A) is per app. `defaults write TextEdit NBIMDebug YES` logs
to ~/Library/Logs/NBInputMethod.log.

KeyStyle is a table of Control keys that stand for the keys every style has
(NBIMEShared.m): windows has Ctrl+U, I, O, P, T for F6 to F10; macos has
Ctrl+J, K, ;, L, : for them, and N, P, B, F, I, O, M, H, G for the
candidates, the segments, Return, BackSpace and Escape. They act only while
something is being composed.

Live conversion (LiveConversion, off unless chosen) shows the reading
converted while it is typed. The engine is asked from a thread of its own
(NBLiveConverter), for the newest reading only, so no key waits. Segments
more than 30 characters back stay as they are. Return commits what shows,
Space goes on to the segments, Escape gives the kana back. Nothing is
learned from it.

Learning is the IME's own, for every engine: the candidate chosen for a
segment reading (when it wasn't the first offered) is kept in
~/Library/NBIME/learning.plist, at most 5000 readings. The user dictionary
(~/Library/NBIME/userdict.tsv) goes into the engines (USERDICT,
PROTOCOL.md), so a registered word is found inside a sentence.
JapaneseInput.app's 単語登録… edits it.

### Tests

Real views with synthetic key events (NextBSD's WindowServer refuses
synthetic input from outside):

```sh
gmake -C test
test/obj/nbimetest ~/Library/Bundles/NBInputMethod.bundle     # NSTextView
test/obj/turnontest                                            # on and off for this user
test/obj/switchtest                                            # from engine to engine
test/obj/catalogtest shunti                                    # adds it and removes it; needs a catalog
test/obj/enginestest ~/Library/DockExtras/JapaneseInput.dockextra yes  # or no, when it's off
test/obj/docktest ~/Library/DockExtras/JapaneseInput.dockextra # stand-in Dock
test/obj/webimetest ~/Library/Bundles/NBInputMethod.bundle    # WebView
terminal/test/obj/termimetest ~/Library/Bundles/NBInputMethod.bundle
~/Applications/JapaneseInput.app/JapaneseInput -JISnapshot /tmp/ji.png
```

FreeBSD's timeout(1) kills all its descendants when it ends, servers
included: don't run the tests under it with the servers stopped.

### The Mozc server

nbime-mozc (server-mozc/) starts a mozc_server for itself, with its files
in ~/Library/NBIME/mozc, and turns each request into the keys of a Mozc
session: the reading, Space, and Shift with the arrows for the segments'
lengths. Mozc keeps no history: learning is the IME's (above).
get-mozc.sh takes mozc_server from FreeBSD's ja-mozc-server package
(amd64 and arm64), checked by its SHA-256; it runs on NextBSD as it is.

### The shunti server

    server-shunti/get-shunti.sh && make -C server-shunti && make -C server-shunti check

get-shunti.sh fetches shuntelligence Open v2 (the engine's source, the clean
dictionary and the model S9, each with a pinned SHA-256); nothing in it is
changed. The engine is C++ with no libraries, so nbime-shunti needs only the
base system. `check` compares the engine's output with its author's.
nbime-shunti puts the engine's words together into bunsetsu, and gives it the
user dictionary. The engine's typo correction is off. The model and the
dictionary can't be rebuilt from source. It has been run on amd64 only.

Its license is taken from what its author publishes with the release
(LICENSE.txt, in the package as LICENSES/shuntelligence-open.txt): the clean
dictionary is Mozc's (BSD 3-Clause, IPAdic, public domain) and the rest the
author's own, MIT. The SKK-JISYO.L in upstream's NOTICE is about dict.json,
an older dictionary that isn't used here.

### The azooKey server

server-azookey/build.sh builds nbime-azookey with FreeBSD's swift6
(unpacked into ~/opt/swift-root, environment in ~/opt/swenv.sh) and
azooKey's llama.cpp fork (the revision in its
Native/ZenzBackend/build-xcframework.sh) built as static CPU libraries in
~/Library/NBIME/engines/azookey/llama. It expects
../../AzooKeyKanaKanjiConverter with Package.swift patched to enable the
linked llama back end on FreeBSD (`os(FreeBSD)`), and a clang VFS overlay
(~/opt/icu-overlay.yaml) that hides NextBSD's
/usr/include/_foundation_unicode/module.modulemap. The Zenzai models
(zenz v3.2, CC BY-SA 4.0) go in ~/Library/NBIME/engines/azookey/models.

### The package

pkg/make-input-pkg.sh OUTDIR builds NextBSD-ja-input, which installs all
of this for every user: the servers with the Swift runtime, Mozc and the
Zenzai models in /Local/Library/NBIME, the bundle, the Dock extra, the
app and libWebKit.so under /Local, and
/System/Library/Preferences/GlobalDefaults/NBInputMethod.plist, which
loads the IME in every app. Run it after the build and ./install.sh.

NextBSD's pkg installs only /usr/local and /var for packages that are
not NextBSD's own, so the files are kept in
/usr/local/share/nextbsd-ja-input and pkg/nbjai puts them in place after
installing (and takes them away before removing, stopping the servers
first). The package depends on NextBSD-ja (Japanese localization) and
installs only on the NextBSD build it was made on, since the bundle and
libWebKit use the desktop's private interfaces. The packages are in the
Releases of [nextbsd-ja](https://github.com/wainohito/nextbsd-ja).

This is not an official NextBSD project.

## License

MIT (LICENSE), except the patches in `terminal/` and `webkit-gnustep/`,
which are under the licenses of the projects they change (apps-terminal:
GPL; WebKit). The engines are their own projects: Mozc (BSD 3-Clause;
its dictionary under NAIST's license), AzooKeyKanaKanjiConverter (MIT),
shuntelligence (MIT; its clean dictionary also under Mozc's licenses), the zenz models (CC BY-SA 4.0).
