# NBInputMethod engine protocol (prototype, v0)

Each conversion engine runs as its own server process and listens on a UNIX
stream socket:

    /tmp/nbime-<uid>/<engine>.sock        (directory mode 0700)

e.g. `/tmp/nbime-5000/mozc.sock`, `/tmp/nbime-5000/azookey.sock`.

How an engine is installed and started is in [ENGINES.md](ENGINES.md).

Requests and replies are UTF-8 lines ending in `\n`. Fields are separated by
`\t`; clients replace tabs and newlines inside fields with spaces. A client
may send several requests on one connection.

## PING

    PING
    -> OK <TAB> <engine-name>

## CONVERT

    CONVERT <TAB> <left-context> <TAB> <hiragana>
    -> OK <TAB> <n>
       <candidate 1>
       ...
       <candidate n>

`left-context` is the text before the caret (up to ~40 characters, may be
empty). Mozc gets it as the text before the caret; azooKey passes it to
Zenzai, and shunti gives it to its model. Candidates are whole-reading conversions, best first.

## SEGMENT (v1)

    SEGMENT <TAB> <left-context> <TAB> <hiragana> <TAB> <fixed>
    -> OK <TAB> <n>
       <reading 1> <TAB> <candidate> [<TAB> <candidate> ...]
       ...

Splits the reading into bunsetsu. `fixed` is a comma-separated list of
lengths (characters) the first segments must have, possibly empty; the
engine splits the rest. Each line gives the segment's reading (hiragana)
and its candidates, best first. An engine may give only the best one
(azooKey, shunti); the client then asks CANDIDATES when the user wants the list.

## CANDIDATES (v1)

    CANDIDATES <TAB> <left-context> <TAB> <hiragana>
    -> OK <TAB> <n>
       <candidate 1>
       ...

Every candidate for the reading taken as one segment. The client passes
the text before the segment (the committed text plus the segments before
it) as the left context.

## STATUS, ZENZAI (azooKey only)

    STATUS              -> OK <TAB> zenzai=on|off|none
    ZENZAI <TAB> on|off -> OK <TAB> zenzai=on|off

Zenzai can be switched while the server runs (the model stays loaded);
`none` means no model was given (`--zenz`). The settings use ZENZAI, which
azooKey's engine.plist names.

## USERDICT (v2)

    USERDICT -> OK [<TAB> <n>]

Reads the user dictionary again: `~/Library/NBIME/userdict.tsv`, one word
a line, `reading <TAB> word <TAB> kind` (kind: 名詞, 人名 or 地名; `#`
starts a comment). Servers also read it when they start. azooKey takes
the words as its dynamic user dictionary (and prefers a conversion that
has one over Zenzai's choice when Zenzai left it out); Mozc gets
them as its own user dictionary, written anew each time in
`~/Library/NBIME/mozc`.

## Errors

    -> ERR <TAB> <message>
