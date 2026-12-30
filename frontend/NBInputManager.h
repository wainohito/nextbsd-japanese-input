/* NBInputManager: GNUstep's NSInputManager with a Japanese composer in
   front of it. NBIMLoader makes +[NSInputManager currentInputManager]
   return the shared instance, so every NSResponder's interpretKeyEvents:
   comes here first; keys it doesn't take go on to the normal bindings. */
#import <AppKit/AppKit.h>

/* Posted on the distributed notification center whenever the mode or
   the engine changes and when the app becomes or stops being active, for
   the Dock's Japanese Input extra. userInfo: Enabled (NSNumber BOOL),
   Engine (NSString), Pid (NSNumber), Active (NSNumber BOOL), App
   (NSString). Requests the other way: ...setEnabled (Enabled, Pid),
   ...setEngine (Engine), ...query (the active app answers with state). */
extern NSString * const NBInputMethodStateNotification;

@interface NBInputManager : NSInputManager

+ (instancetype) sharedManager;

@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly) NSString *engine;

- (void) setEnabled: (BOOL)flag;
/* The Japanese keys, which type nothing (their events have no
   characters): Zenkaku/Hankaku, Kanji (toggle); Kana, Hiragana,
   Katakana, the Mac's かな (Hangul, LANG1) (on); Eisu, the Mac's 英数
   (Hangul_Hanja, LANG2), Muhenkan (off); Henkan (convert while composing,
   else on). YES when it was one of them. */
- (BOOL) handleModeKeysym: (unsigned)keysym;
- (void) setEngine: (NSString *)engine;

@end

/* The X keysym of the key last pressed with this keycode, 0 when unknown
   (NBIMLoader). */
unsigned NBKeysymForKeyCode(unsigned short code);
