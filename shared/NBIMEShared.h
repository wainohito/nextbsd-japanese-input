/* What the IME (frontend), the Dock extra and the settings app share:
   the settings, the notifications between them, and the engine servers.
   Each of them compiles NBIMEShared.m in (Shared.m includes it). */
#import <Foundation/Foundation.h>

/* The IME and the extra are both loaded into the Dock: each has to use its
   own copy (its own strings), not the one loaded first. */
#pragma GCC visibility push(hidden)

/* The settings: the defaults domain org.nextbsd.NBInputMethod.
     Engine           NSString  an engine's folder name     (mozc)
                                (NBIMESettings gives one that is
                                installed)
                                Engines have settings of their own
                                too (Options, ENGINES.md)
     Punctuation      NSInteger NBIMEPunctuation...         (0: 、。)
     FullWidthSpace   BOOL      Space types U+3000 in
                                Japanese mode               (YES)
     StartInJapanese  BOOL      new apps start in Japanese  (NO)
     LiveConversion   BOOL      the reading turns into kanji while
                                it is typed                (NO)
     CommandTap       BOOL      left ⌘ alone: off (英数), right
                                ⌘ alone: on (かな)             (YES)
     Learning         BOOL      remember the candidates chosen (YES)
     ToggleKey        NSString  the key that switches Japanese input
                                on and off (NBIMEToggleKeys)  (ctrl-space)
     KeyStyle         NSString  the Control keys while composing:
                                windows | macos            (windows)
     ExcludedApps     NSArray   process names the IME stays
                                out of, though loaded in
                                every app (NBIMEDefaultExcludedApps) */
extern NSString * const NBIMEDomain;

/* The text on screen, from this bundle's Localizable.strings (the extra
   runs inside the Dock, so not the main bundle's). Shared.m names the
   bundle with NBIME_BUNDLE. */
NSString *NBIMEString(NSString *key);

/* Apps the IME stays out of by default: the Dock (its own extra shows the
   state of the app in front, which the Dock is not), the desktop, and
   Terminal (its view reads keys itself, past the input manager). */
NSArray *NBIMEDefaultExcludedApps(void);
/* YES when this process is one of ExcludedApps, or runs as root (the
   login window). */
BOOL NBIMEExcludedHere(void);

/* Distributed notifications. */
extern NSString * const NBIMEStateNotification;	/* app -> Dock */
extern NSString * const NBIMESetEngineRequest;		/* -> apps */
extern NSString * const NBIMESetEnabledRequest;		/* -> one app */
extern NSString * const NBIMEQueryRequest;		/* -> the app in front */
extern NSString * const NBIMESettingsChanged;		/* -> apps, Dock */

/* The Dock's own: show or hide an extra (apps-dock DockExtrasSettings.h). */
extern NSString * const NBIMEDockExtraIdentifier;
extern NSString * const NBIMEDockSetExtraHidden;
extern NSString * const NBIMEDockExtrasChanged;

/* The punctuation styles: what "," and "." type. */
enum { NBIMEPunctuationJapanese = 0,	/* 、。 */
       NBIMEPunctuationFullWidth,	/* ，． */
       NBIMEPunctuationMixed1,		/* ，。 */
       NBIMEPunctuationMixed2,		/* 、． */
       NBIMEPunctuationCount };
NSString *NBIMEPunctuationComma(NSInteger style);
NSString *NBIMEPunctuationPeriod(NSInteger style);

/* Japanese input is each user's choice: libs-gui loads the bundles in the
   user's NSGlobalDomain GSAppKitUserBundles into every app they start, and
   the IME is one of them once it is turned on. A bundle can't be unloaded:
   apps already running stop using it when it is turned off, and start
   using it when they next open.
     NBIMETurnedOn      YES when the user's list (or, without one, the
                        system's GlobalDefaults) has the IME.
     NBIMESetTurnedOn   puts it in the user's list or takes it out, leaving
                        the other bundles there, tells the apps and the Dock
                        (NBIMESettingsChanged with Key NBIMETurnedOnKey and
                        Value), and starts or stops the engine servers. NO
                        when the bundle isn't installed. */
BOOL NBIMETurnedOn(void);
BOOL NBIMESetTurnedOn(BOOL on);
extern NSString * const NBIMETurnedOnKey;

/* The settings, read again from disk; with the defaults filled in. */
NSDictionary *NBIMESettings(void);
id NBIMESetting(NSString *key);
/* Writes one setting and tells the apps and the Dock. */
void NBIMESetSetting(NSString *key, id value);

/* One request line to an engine server, the first reply line or nil
   (no server). 1 s timeouts: fine on a main thread. */
NSString *NBIMEEngineRequest(NSString *engine, NSString *line);
/* Where the servers, dictionaries and models are, the first of these that
   has bin/nbime-start.sh: ~/Library/NBIME (install.sh),
   /Local/Library/NBIME, /usr/local/lib/nbime (a package). The user's own
   files (learning, user dictionary) are always in ~/Library/NBIME. */
NSString *NBIMEProgramDir(void);
/* NO when none of them has it. The desktop ships without the engines; then
   the IME leaves every app alone and the Dock shows no extra. */
BOOL NBIMEEnginesInstalled(void);
/* The engines installed, in the order to show them: the folders in
   ~/Library/NBIME/engines, the user's own, and NBIMEProgramDir()/engines
   with an engine.plist (ENGINES.md). Nothing else knows their names,
   except that Mozc is the default. */
NSArray *NBIMEEngines(void);
BOOL NBIMEEngineInstalled(NSString *engine);
/* The user added it (it can be taken away without an administrator). */
BOOL NBIMEEngineIsOwn(NSString *engine);
/* An engine's engine.plist, and from it: its name on screen, a line on
   what it is like, and the memory it takes in MB (0: not said). */
NSDictionary *NBIMEEngineInfo(NSString *engine);
NSString *NBIMEEngineName(NSString *engine);
NSString *NBIMEEngineSummary(NSString *engine);
NSInteger NBIMEEngineMemory(NSString *engine);
/* A text in engine.plist: a string, or one for each language (en, ja). */
NSString *NBIMEEngineText(id text);
/* The same from an engine.plist's contents, for one not installed. */
NSArray *NBIMESortedEngines(NSDictionary *infos);	/* name -> contents */
/* Its own settings (Options), those that can be used: a choice has only
   the Choices whose File is there. NBIMEEngineOptionValue is what is set,
   NSNumber or NSString. NBIMESetEngineOption writes it and tells the
   server, or starts it again when the option has no Request. */
NSArray *NBIMEEngineOptions(NSString *engine);
id NBIMEEngineOptionValue(NSDictionary *option);
void NBIMESetEngineOption(NSString *engine, NSDictionary *option, id value);

/* Changes the engine: starts its server, waits for it, moves the setting
   and the apps over, and stops the server from before. `done` is called
   on the main thread, with NO when the server didn't come up; then
   everything is as it was. NO at once for one that isn't installed. */
void NBIMEChooseEngine(NSString *engine, void (^done)(BOOL ok));

/* Runs NBIMEProgramDir()/bin/nbime-start.sh [arg] (nil: the chosen
   engine, if it isn't running; "restart", "stop"). NO when it isn't
   installed. */
BOOL NBIMERunStartScript(NSString *arg);

/* The Japanese Input extra shown in the Dock (not in its
   DockExtrasHidden list), and showing or hiding it. */
BOOL NBIMEDockExtraShown(void);
void NBIMESetDockExtraShown(BOOL shown);

/* The user dictionary: ~/Library/NBIME/userdict.tsv, one word a line,
   reading (hiragana) TAB word TAB kind (名詞, 人名, 地名). The engine
   servers read it when they start and on USERDICT (PROTOCOL.md). */
NSArray *NBIMEUserDictKinds(void);
/* Dictionaries with Reading, Word and Kind, in file order. */
NSArray *NBIMEUserDictEntries(void);
/* Writes them and tells the running servers. */
BOOL NBIMESetUserDictEntries(NSArray *entries);

/* Learning (the IME's, for every engine): ~/Library/NBIME/learning.plist. */
NSString *NBIMELearningPath(void);
void NBIMEResetLearning(void);

/* ToggleKey values: ctrl-space, ctrl-shift-space, alt-grave, none. */
NSArray *NBIMEToggleKeys(void);

/* KeyStyle values: windows (Ctrl+U, I, O, P, T for the forms, as MS-IME)
   and macos (Ctrl+J, K, L... and more, as the Mac's). A style is a table of
   Control keys that stand for the keys every style has (F6 to F10, the
   arrows, Return...): NBIMEKeyForControl gives that key, and whether with
   Shift, for Control and `c` (lower case) while composing or converting; 0
   when it stands for none. NBIMEControlKeysFor names those for a key, as
   "Ctrl+K", or nil. */
NSArray *NBIMEKeyStyles(void);
NSString *NBIMEKeyStyleName(NSString *style);
unichar NBIMEKeyForControl(NSString *style, unichar c, BOOL *shift, BOOL converting);
NSString *NBIMEControlKeysFor(NSString *style, unichar key, BOOL shift);
/* How a ToggleKey value is written ("Ctrl+Space"; "なし" for none). */
NSString *NBIMEToggleKeyName(NSString *key);
/* The current one's name. */
NSString *NBIMECurrentToggleKeyName(void);

#pragma GCC visibility pop
