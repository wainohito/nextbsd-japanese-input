/* nbimetest: drives NBInputMethod.bundle through a real NSTextView with
   synthetic key events (interpretKeyEvents:, as NSTextView's keyDown:
   does), and checks the text in the view: the inline preedit while
   composing, and what is committed.
   usage: nbimetest BUNDLE   (engine: the nbimetest NBIMEngine default) */
#import <AppKit/AppKit.h>
#import <GNUstepGUI/GSDisplayServer.h>
#include <WindowServer/WSTypes.h>
#include <string.h>

static NSTextView *tv;
static int failures;
static NSString *learningPath;
static NSData *savedLearning;

static void
restore_learning(void)
{
  if (savedLearning)
    [savedLearning writeToFile: learningPath atomically: YES];
  else
    [[NSFileManager defaultManager] removeItemAtPath: learningPath error: NULL];
}

/* A text field's owner, as Workspace's name editor: the name is the
   field's stringValue when Return sends the action or editing ends. */
@interface FieldOwner : NSObject
@property (copy) NSString *acted;
@property (copy) NSString *ended;
@property (copy) NSString *atReturn;
@end
@implementation FieldOwner
- (void) act: (NSTextField *)f { self.acted = [f stringValue]; }
- (void) controlTextDidEndEditing: (NSNotification *)n
{ self.ended = [[n object] stringValue]; }
/* As Workspace's folder windows: the name is taken at Return. */
- (BOOL) control: (NSControl *)c textView: (NSTextView *)v doCommandBySelector: (SEL)sel
{
  if (sel_isEqual(sel, @selector(insertNewline:)) && getenv("FIELD_PROBE"))
    self.atReturn = [c stringValue];
  return NO;
}
@end

static void
key(NSString *chars, NSUInteger mods)
{
  NSEvent *e = [NSEvent keyEventWithType: NSKeyDown
				location: NSZeroPoint
			   modifierFlags: mods
			       timestamp: 0
			    windowNumber: [[tv window] windowNumber]
				 context: nil
			      characters: chars
	     charactersIgnoringModifiers: chars
			       isARepeat: NO
				 keyCode: 0];
  [tv interpretKeyEvents: [NSArray arrayWithObject: e]];
}

/* The XKB keycodes of the keys used here (evdev). */
static unsigned
keycode_for(unsigned keysym)
{
  switch (keysym)
    {
    case 0xff2a: case 0xfe52: return 49;	/* 半角/全角; ^ (dead) on a
						   German keyboard */
    case 0xff23: return 100;
    case 0xff22: return 102;
    case 0xff31: return 130;
    case 0xff34: return 131;
    case 0xffeb: return 133;
    case 0xffec: return 134;
    case 0xffe1: return 50;
    }
  return 0;
}

/* A key from WindowServer with no text (the Japanese keys), into the
   backend as it reads one. */
static void
wsevent(int type, unsigned keysym)
{
  ws_event_t ev;
  memset(&ev, 0, sizeof ev);
  void (*send)(id, SEL, const ws_event_t *) = (void (*)(id, SEL, const ws_event_t *))
    [GSCurrentServer() methodForSelector: @selector(_keyEvent:)];
  ev.hdr.type = type;
  ev.u.key.keysym = keysym;
  ev.u.key.keycode = keycode_for(keysym);
  if (keysym == 0xffeb || keysym == 0xffec)
    ev.u.key.modifiers = WS_MOD_COMMAND;
  send(GSCurrentServer(), @selector(_keyEvent:), &ev);
}

/* What the backend made of it, as the app's event loop hands it to the
   text view. */
static int delivered;

static void
deliver(void)
{
  NSEvent *e;
  delivered = 0;
  while ((e = [NSApp nextEventMatchingMask: NSKeyDownMask | NSKeyUpMask
				 untilDate: [NSDate dateWithTimeIntervalSinceNow: 0.05]
				    inMode: NSDefaultRunLoopMode
				   dequeue: YES]) != nil)
    if ([e type] == NSKeyDown)
      {
	delivered++;
	[tv keyDown: e];
      }
}

static void
wskey(unsigned keysym)
{
  wsevent(WS_EVENT_KEY_DOWN, keysym);
  wsevent(WS_EVENT_KEY_UP, keysym);
  deliver();
}

static void
type(NSString *s)
{
  for (NSUInteger i = 0; i < [s length]; i++)
    key([s substringWithRange: NSMakeRange(i, 1)], 0);
}

static void
special(unichar c)
{
  key([NSString stringWithCharacters: &c length: 1], 0);
}

static void
special_mods(unichar c, NSUInteger mods)
{
  key([NSString stringWithCharacters: &c length: 1], mods);
}

/* Segments as shown inline: runs of the underline attribute, the thick
   one is the focused segment, in [brackets]. */
static NSString *
segments(void)
{
  NSTextStorage *ts = [tv textStorage];
  NSMutableString *out = [NSMutableString string];
  NSUInteger i = 0;
  while (i < [ts length])
    {
      NSRange r;
      NSNumber *seg = [ts attribute: @"NBSegment" atIndex: i
		     longestEffectiveRange: &r inRange: NSMakeRange(i, [ts length] - i)];
      NSNumber *u = [ts attribute: NSUnderlineStyleAttributeName atIndex: i effectiveRange: NULL];
      if (seg == nil)
	u = nil;
      NSString *s = [[ts string] substringWithRange: r];
      if (u == nil || [u intValue] == 0)
	[out appendString: s];
      else if ([u intValue] == NSUnderlineStyleThick)
	[out appendFormat: @"[%@]", s];
      else
	[out appendFormat: @"(%@)", s];
      i = NSMaxRange(r);
    }
  return out;
}

static void
check(NSString *what, NSString *got, NSString *want)
{
  BOOL ok = want == nil || [got isEqualToString: want];
  if (!ok)
    failures++;
  printf("%s %-36s => \"%s\"%s%s%s\n", want == nil ? "    " : ok ? "OK  " : "FAIL",
	 [what UTF8String], [got UTF8String],
	 ok ? "" : " (want \"", ok ? "" : [want UTF8String], ok ? "" : "\")");
}

/* The committed text; clears the view for the next case. */
static void
expect(NSString *what, NSString *want)
{
  check(what, [[tv string] copy], want);
  [tv setString: @""];
}

static void
wait_for(NSTimeInterval t)
{
  [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: t]];
}

/* As NBIMESetTurnedOn tells the apps, from the settings app. */
static void
turned_on(BOOL on)
{
  [[NSDistributedNotificationCenter defaultCenter]
    postNotificationName: @"org.nextbsd.NBInputMethod.settingsChanged" object: nil
		userInfo: @{@"Key": @"TurnedOn", @"Value": [NSNumber numberWithBool: on]}
      deliverImmediately: YES];
  [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.5]];
}

int
main(int argc, char **argv)
{
  @autoreleasepool
    {
      setvbuf(stdout, NULL, _IOLBF, 0);
      [NSApplication sharedApplication];
      NSBundle *b = [NSBundle bundleWithPath: [NSString stringWithUTF8String: argv[1]]];
      if (![b load])
	{
	  fprintf(stderr, "can't load %s\n", argv[1]);
	  return 1;
	}
      (void)[[[b principalClass] alloc] init];
      if (![[NSInputManager currentInputManager] respondsToSelector: @selector(engine)])
	{
	  printf("the IME is not active here (ExcludedApps?)\n");
	  return 1;
	}
      /* The tests learn: keep the user's learning out of it, and put it
	 back at the end. */
      learningPath = [NSHomeDirectory() stringByAppendingPathComponent:
					  @"Library/NBIME/learning.plist"];
      savedLearning = [NSData dataWithContentsOfFile: learningPath];
      [[NSFileManager defaultManager] removeItemAtPath: learningPath error: NULL];
      atexit(restore_learning);

      printf("input manager: %s, engine: %s\n",
	     [NSStringFromClass([[NSInputManager currentInputManager] class]) UTF8String],
	     [[(id)[NSInputManager currentInputManager] performSelector: @selector(engine)] UTF8String]);

      NSWindow *w = [[NSWindow alloc] initWithContentRect: NSMakeRect(200, 300, 400, 200)
						 styleMask: NSTitledWindowMask
						   backing: NSBackingStoreBuffered
						     defer: NO];
      tv = [[NSTextView alloc] initWithFrame: NSMakeRect(0, 0, 400, 200)];
      [w setContentView: tv];
      [w makeFirstResponder: tv];
      [tv setAllowsUndo: YES];
      [[tv undoManager] removeAllActions];

      key(@" ", NSControlKeyMask);			/* Japanese on */

      printf("-- inline preedit\n");
      [tv insertText: @"前"];
      type(@"nihong");
      check(@"composing shows inline", segments(), @"前(にほんg)");
      check(@"caret at the end of preedit", NSStringFromRange([tv selectedRange]), @"{location=5, length=0}");
      type(@"o"); special(' ');
      check(@"converting shows inline", segments(), @"前[日本語]");
      special(NSCarriageReturnCharacter);
      check(@"committed, no underline left", segments(), @"前日本語");
      expect(@"text after commit", @"前日本語");

      printf("-- forms do not commit\n");
      type(@"nihongo"); special(NSF7FunctionKey);
      check(@"F7 katakana, still composing", segments(), @"[ニホンゴ]");
      special(NSF8FunctionKey);
      check(@"F8 half-width katakana", segments(), @"[ﾆﾎﾝｺﾞ]");
      special(NSF6FunctionKey);
      check(@"F6 hiragana", segments(), @"[にほんご]");
      special(NSF10FunctionKey);
      check(@"F10 half-width romaji", segments(), @"[nihongo]");
      special(NSF10FunctionKey);
      check(@"F10 again: upper case", segments(), @"[NIHONGO]");
      special(NSF10FunctionKey);
      check(@"F10 again: capitalized", segments(), @"[Nihongo]");
      special(NSF9FunctionKey);
      check(@"F9 full-width romaji", segments(), @"[ｎｉｈｏｎｇｏ]");
      key(@"i", NSControlKeyMask);
      check(@"Control-I katakana", segments(), @"[ニホンゴ]");
      special(NSCarriageReturnCharacter);
      expect(@"Return commits the form", @"ニホンゴ");

      type(@"tokyo"); special(NSF7FunctionKey); special(NSDeleteCharacter);
      check(@"BackSpace after F7: reading again", segments(), @"(ときょ)");
      special(0x1b);
      expect(@"Escape cancels", @"");

      printf("-- segments\n");
      type(@"watasihanihongowohanasimasu"); special(' ');
      NSString *first = segments();
      check(@"segments", first, nil);
      special(NSRightArrowFunctionKey);
      check(@"Right moves the focus", segments(), nil);
      special_mods(NSLeftArrowFunctionKey, NSShiftKeyMask);
      check(@"Shift-Left shrinks the segment", segments(), nil);
      special_mods(NSRightArrowFunctionKey, NSShiftKeyMask);
      check(@"Shift-Right grows it back", segments(), nil);
      special(' ');
      check(@"Space opens the list (2nd cand)", segments(), nil);
      special(' ');
      check(@"Space again (3rd cand)", segments(), nil);
      special(0x1b);
      check(@"Escape closes the list", segments(), nil);
      special(NSCarriageReturnCharacter);
      expect(@"Return commits all segments", nil);

      type(@"kisyadekisyasita"); special(' ');
      check(@"homophones", segments(), nil);
      special(NSRightArrowFunctionKey); special(' ');
      NSString *before = segments();
      special(' ');
      check(@"cycle the 2nd segment", segments(), nil);
      if ([before isEqualToString: segments()])
	{
	  failures++;
	  printf("FAIL the 2nd segment did not change\n");
	}
      special(NSCarriageReturnCharacter);
      expect(@"committed", nil);

      printf("-- context\n");
      [tv insertText: @"取材を終えた記者は、"];
      type(@"kisyadekisyasita"); special(' ');
      check(@"with left context", segments(), nil);
      special(NSCarriageReturnCharacter);
      expect(@"committed", nil);

      printf("-- undo\n");
      NSUndoManager *um = [tv undoManager];
      [um removeAllActions];
      type(@"nihongo");
      check(@"composing records no undo", [um canUndo] ? @"YES" : @"NO", @"NO");
      special(' '); special(NSRightArrowFunctionKey); special(NSF7FunctionKey);
      check(@"converting records no undo", [um canUndo] ? @"YES" : @"NO", @"NO");
      special(NSCarriageReturnCharacter);
      check(@"the commit is undoable", [um canUndo] ? @"YES" : @"NO", @"YES");
      expect(@"committed", nil);

      printf("-- settings\n");
      {
	/* As the settings app does, from another process: the file, then
	   the notification. */
	NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:
			     @"Library/Preferences/org.nextbsd.NBInputMethod.plist"];
	NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile: path];
	void (^set)(NSDictionary *) = ^(NSDictionary *extra) {
	  NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary: saved];
	  [m addEntriesFromDictionary: extra];
	  [m writeToFile: path atomically: YES];
	  [[NSDistributedNotificationCenter defaultCenter]
	    postNotificationName: @"org.nextbsd.NBInputMethod.settingsChanged"
			  object: nil userInfo: nil deliverImmediately: YES];
	  [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.5]];
	};
	set(@{@"Punctuation": @1, @"FullWidthSpace": @YES});
	type(@"a,i."); special(NSCarriageReturnCharacter);
	expect(@"punctuation ，．", @"あ，い．");
	type(@"a"); special(NSCarriageReturnCharacter);
	special(' ');
	special_mods(' ', NSShiftKeyMask);
	expect(@"space: full, Shift half", @"あ\u3000 ");
	set(@{@"Punctuation": @0, @"FullWidthSpace": @NO});
	type(@"a,"); special(NSCarriageReturnCharacter); special(' ');
	expect(@"punctuation 、 and half space", @"あ、 ");
	/* The toggle key. Japanese is on here. */
	set(@{@"ToggleKey": @"alt-grave"});
	key(@" ", NSControlKeyMask);		/* not the toggle now */
	type(@"ka"); special(NSCarriageReturnCharacter);
	expect(@"Ctrl+Space no longer toggles", @"か");
	key(@"`", NSAlternateKeyMask);		/* off */
	type(@"ka");
	expect(@"Alt+` toggles", @"ka");
	key(@"`", NSAlternateKeyMask);		/* on again */
	set(@{@"ToggleKey": @"none"});
	key(@" ", NSControlKeyMask);
	key(@"`", NSAlternateKeyMask);
	type(@"ka"); special(NSCarriageReturnCharacter);
	expect(@"none: no key toggles (Alt+` types)", @"`か");
	set(@{@"ToggleKey": @"ctrl-space"});

	/* The Mac's Control keys. */
	set(@{@"KeyStyle": @"macos"});
	void (^ctrl)(NSString *) = ^(NSString *k) { key(k, NSControlKeyMask); };
	type(@"nihongo"); ctrl(@"k");
	check(@"macOS: Ctrl+K katakana", segments(), @"[ニホンゴ]");
	ctrl(@";");
	check(@"Ctrl+; half-width katakana", segments(), @"[ﾆﾎﾝｺﾞ]");
	ctrl(@"l");
	check(@"Ctrl+L full-width letters", segments(), @"[ｎｉｈｏｎｇｏ]");
	ctrl(@":");
	check(@"Ctrl+: half-width letters", segments(), @"[nihongo]");
	ctrl(@"'");
	check(@"Ctrl+' again: upper case", segments(), @"[NIHONGO]");
	key(@";", NSControlKeyMask | NSShiftKeyMask);
	check(@"Ctrl+Shift+; is Ctrl+:", segments(), @"[Nihongo]");
	ctrl(@"j");
	check(@"Ctrl+J hiragana", segments(), @"[にほんご]");
	ctrl(@"m");
	expect(@"Ctrl+M commits", @"にほんご");
	type(@"watasihanihongowohanasimasu"); special(' ');
	NSString *a = segments();
	special(NSRightArrowFunctionKey);
	NSString *b = segments();
	special(NSLeftArrowFunctionKey);
	ctrl(@"f");
	check(@"Ctrl+F: next segment", segments(), b);
	ctrl(@"b");
	check(@"Ctrl+B: back", segments(), a);
	special_mods(NSLeftArrowFunctionKey, NSShiftKeyMask);
	b = segments();
	special_mods(NSRightArrowFunctionKey, NSShiftKeyMask);
	ctrl(@"i");
	check(@"Ctrl+I shrinks", segments(), b);
	ctrl(@"o");
	check(@"Ctrl+O grows", segments(), a);
	special(0x1b); special(0x1b); [tv setString: @""];
	type(@"kisya"); special(' ');
	a = segments();
	special(NSDownArrowFunctionKey);
	b = segments();
	special(NSUpArrowFunctionKey);
	ctrl(@"n");
	check(@"Ctrl+N: next candidate", segments(), b);
	ctrl(@"p");
	check(@"Ctrl+P: the one before", segments(), a);
	ctrl(@"g"); ctrl(@"g");
	check(@"Ctrl+G twice: the reading", segments(), @"(きしゃ)");
	ctrl(@"h");
	check(@"Ctrl+H deletes", segments(), @"(きし)");
	ctrl(@"g");
	expect(@"Ctrl+G cancels", @"");
	type(@"nihongo"); ctrl(@"u");
	check(@"Ctrl+U isn't its key: commits", segments(), @"にほんご");
	[tv setString: @""];
	set(@{@"KeyStyle": @"windows"});
	type(@"nihongo"); ctrl(@"t");
	check(@"Windows: Ctrl+T", segments(), @"[nihongo]");
	ctrl(@"u");
	check(@"Ctrl+U", segments(), @"[にほんご]");
	special(NSCarriageReturnCharacter); [tv setString: @""];
	type(@"nihongo"); ctrl(@"k");
	check(@"Ctrl+K isn't its key: commits", [segments() hasPrefix: @"("] ? @"no" : @"yes", @"yes");
	[tv setString: @""];
	if (saved != nil)
	  [saved writeToFile: path atomically: YES];
	else
	  [[NSFileManager defaultManager] removeItemAtPath: path error: NULL];
	[[NSDistributedNotificationCenter defaultCenter]
	  postNotificationName: @"org.nextbsd.NBInputMethod.settingsChanged"
			object: nil userInfo: nil deliverImmediately: YES];
      }

      printf("-- learning\n");
      {
	[[NSFileManager defaultManager] removeItemAtPath: learningPath error: NULL];
	type(@"kisya"); special(' ');
	NSString *first = [[tv string] copy];
	special(' '); special(' ');		/* the list, its 3rd */
	NSString *second = [[tv string] copy];
	special(NSCarriageReturnCharacter);
	expect(@"chose another candidate", second);
	type(@"kisya"); special(' ');
	check(@"learned: comes first", [[tv string] copy], second);
	special(' ');				/* the list: the next one */
	check(@"then the engine's first", [[tv string] copy], first);
	special(NSCarriageReturnCharacter);
	expect(@"choosing it learns it back", first);
	type(@"kisya"); special(' ');
	check(@"learned back", [[tv string] copy], first);
	special(NSCarriageReturnCharacter);
	[tv setString: @""];
	[[NSFileManager defaultManager] removeItemAtPath: learningPath error: NULL];
	/* F7 is a display form: not learned. */
	type(@"nihongo"); special(' '); special(NSF7FunctionKey);
	special(NSCarriageReturnCharacter);
	[tv setString: @""];
	type(@"nihongo"); special(' ');
	check(@"F7 not learned", [[tv string] copy], @"日本語");
	special(0x1b); special(0x1b);
	[tv setString: @""];
	[[NSFileManager defaultManager] removeItemAtPath: learningPath error: NULL];
	printf("     (first %s, second %s)\n", [first UTF8String], [second UTF8String]);
      }

      printf("-- live conversion\n");
      {
	NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:
			     @"Library/Preferences/org.nextbsd.NBInputMethod.plist"];
	NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile: path];
	void (^live)(BOOL) = ^(BOOL on) {
	  NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary: saved];
	  [m setObject: [NSNumber numberWithBool: on] forKey: @"LiveConversion"];
	  [m writeToFile: path atomically: YES];
	  [[NSDistributedNotificationCenter defaultCenter]
	    postNotificationName: @"org.nextbsd.NBInputMethod.settingsChanged"
			  object: nil userInfo: nil deliverImmediately: YES];
	  wait_for(0.5);
	};
	type(@"nihongo"); wait_for(0.3);
	check(@"off: kana while typing", segments(), @"(にほんご)");
	special(0x1b);
	live(YES);
	[[tv undoManager] removeAllActions];
	[tv insertText: @"前"];
	[[tv undoManager] removeAllActions];
	type(@"nihongo"); wait_for(0.3);
	check(@"kanji while typing", segments(), @"前(日本語)");
	check(@"caret at the end", NSStringFromRange([tv selectedRange]), @"{location=4, length=0}");
	check(@"records no undo", [[tv undoManager] canUndo] ? @"YES" : @"NO", @"NO");
	type(@"g");
	check(@"the next romaji goes after it", segments(), @"前(日本語g)");
	special(NSDeleteCharacter);
	special(NSCarriageReturnCharacter);
	expect(@"Return commits what shows", @"前日本語");
	wait_for(0.2);

	type(@"nihongo"); special(NSCarriageReturnCharacter);
	expect(@"Return before the result", @"日本語");
	type(@"nihongo"); special(NSCarriageReturnCharacter);
	type(@"a"); wait_for(0.3);
	check(@"a late result stays out", segments(), @"日本語(あ)");
	special(0x1b); [tv setString: @""];
	type(@"nihongo"); special(0x1b); wait_for(0.3);
	check(@"nor after Escape", segments(), @"");

	type(@"nihongo"); wait_for(0.3); special(0x1b);
	check(@"Escape: the kana", segments(), @"(にほんご)");
	type(@"wo"); wait_for(0.3);
	check(@"which stay", segments(), @"(にほんごを)");
	special(0x1b);
	expect(@"Escape again cancels", @"");

	type(@"nihongo"); wait_for(0.3); special(' ');
	check(@"Space: its segments", segments(), @"[日本語]");
	special(' ');
	check(@"another candidate", [segments() isEqualToString: @"[日本語]"] ? @"same" : @"other", @"other");
	special(0x1b); special(0x1b);
	check(@"back to the kana", segments(), @"(にほんご)");
	special(0x1b);
	expect(@"cancelled", @"");

	type(@"nihongoga"); wait_for(0.3); special(NSDeleteCharacter); wait_for(0.3);
	check(@"BackSpace takes a kana", segments(), @"(日本語)");
	special(NSF7FunctionKey);
	check(@"F7: all of it in katakana", segments(), @"[ニホンゴ]");
	special(NSCarriageReturnCharacter);
	expect(@"committed", @"ニホンゴ");
	type(@"ki"); wait_for(0.3);
	check(@"one kana stays", segments(), @"(き)");
	special(0x1b);
	type(@"sinbun"); wait_for(0.2);
	special(NSCarriageReturnCharacter);
	expect(@"the last n", @"新聞");
	type(@"nihongotoNextBSD");
	check(@"a word in capitals as typed", segments(), @"(日本語とNextBSD)");
	special(NSCarriageReturnCharacter);
	expect(@"committed", @"日本語とNextBSD");
	check(@"nothing learned", [NSData dataWithContentsOfFile: learningPath] ? @"YES" : @"NO", @"NO");

	/* A long text, 12 keys a second and as fast as it goes. */
	NSString *text = @"watasihakyounoasahayakuokitedensyaninottekaisyaniikimasitaga"
	  @"totyuudeamegahuttekitanodekasawokaimasita.gogokarakyakusakini"
	  @"dekakeruyoteidesugazikangatarirukadoukasukosisinnpaisiteimasu.";
	for (int fast = 0; fast < 2; fast++)
	  {
	    NSTimeInterval longest = 0, total = 0;
	    NSMutableSet *starts = [NSMutableSet set];
	    for (NSUInteger i = 0; i < [text length]; i++)
	      {
		NSDate *t0 = [NSDate date];
		type([text substringWithRange: NSMakeRange(i, 1)]);
		NSTimeInterval d = -[t0 timeIntervalSinceNow];
		total += d;
		longest = MAX(longest, d);
		wait_for(fast ? 0.001 : 0.08);
		if (i > 120)
		  [starts addObject: [[tv string] substringToIndex: 10]];
	      }
	    NSDate *t0 = [NSDate date];
	    special(NSCarriageReturnCharacter);
	    printf("     %s: %.1f ms a key, longest %.1f ms, Return %.1f ms\n     %s\n", fast ? "fast" : "12 keys/s",
		   total * 1000 / [text length], longest * 1000, -[t0 timeIntervalSinceNow] * 1000,
		   [[tv string] UTF8String]);
	    check(@"no key waits", longest < 0.05 ? @"YES" : @"NO", @"YES");
	    check(@"the start doesn't change late", [starts count] == 1 ? @"YES" : @"NO", @"YES");
	    check(@"converted to the end", [[tv string] hasSuffix: @"心配しています。"] ? @"YES" : @"NO", @"YES");
	    [tv setString: @""];
	  }
	if (saved != nil)
	  [saved writeToFile: path atomically: YES];
	else
	  [[NSFileManager defaultManager] removeItemAtPath: path error: NULL];
	[[NSDistributedNotificationCenter defaultCenter]
	  postNotificationName: @"org.nextbsd.NBInputMethod.settingsChanged"
			object: nil userInfo: nil deliverImmediately: YES];
	wait_for(0.5);
      }

      printf("-- password field\n");
      {
	NSSecureTextField *field = [[NSSecureTextField alloc]
				     initWithFrame: NSMakeRect(10, 40, 200, 22)];
	[field setStringValue: @""];
	[tv addSubview: field];
	[[field cell] setControlView: field];
	[w makeFirstResponder: field];
	NSTextView *saved = tv;
	tv = (NSTextView *)[w firstResponder];
	check(@"password editor", NSStringFromClass([tv class]), @"NSSecureTextView");
	type(@"nihongo"); special(' ');
	check(@"password typed as is, Japanese on", [[tv string] copy], @"nihongo ");
	check(@"nothing marked in it", [tv hasMarkedText] ? @"YES" : @"NO", @"NO");
	[w makeFirstResponder: saved];
	tv = saved;
	[field removeFromSuperview];
      }

      printf("-- text field (field editor)\n");
      {
	NSTextField *field = [[NSTextField alloc] initWithFrame: NSMakeRect(10, 10, 200, 22)];
	FieldOwner *owner = [FieldOwner new];
	[field setStringValue: @"New Folder"];
	[field setDelegate: (id)owner];
	[field setTarget: owner];
	[field setAction: @selector(act:)];
	[tv addSubview: field];
	/* Drawn, as on screen: the cell knows its control, and its
	   stringValue takes the field editor's text. */
	[[field cell] setControlView: field];
	[w makeFirstResponder: field];
	NSTextView *saved = tv;
	tv = (NSTextView *)[w firstResponder];
	[tv selectAll: nil];
	type(@"nihongo"); special(' ');
	special(NSCarriageReturnCharacter);	/* commits */
	check(@"field editor text", [[tv string] copy], @"日本語");
	check(@"field stringValue before Return", [field stringValue], @"日本語");
	special(NSCarriageReturnCharacter);	/* ends editing */
	check(@"action got", owner.acted ? owner.acted : @"(none)", @"日本語");
	check(@"end editing got", owner.ended ? owner.ended : @"(none)", @"日本語");
	if (getenv("FIELD_PROBE"))
	  {
	    [field setStringValue: @"New Folder"];
	    [w makeFirstResponder: field];
	    tv = (NSTextView *)[w firstResponder];
	    [tv selectAll: nil];
	    key(@" ", NSControlKeyMask);	/* off */
	    type(@"abc");
	    check(@"probe: ascii stringValue", [field stringValue], nil);
	    key(@" ", NSControlKeyMask);	/* on */
	    [tv insertText: @"X"];
	    check(@"probe: insertText stringValue", [field stringValue], nil);
	    type(@"a");
	    check(@"probe: preedit stringValue", [field stringValue], nil);
	    special(NSCarriageReturnCharacter);
	    check(@"probe: committed stringValue", [field stringValue], nil);
	    owner.atReturn = nil;
	    key(@" ", NSControlKeyMask);	/* off */
	    type(@"xyz");
	    special(NSCarriageReturnCharacter);
	    check(@"probe: ASCII, IME off, at Return", owner.atReturn ?: @"(none)", nil);
	  }
	tv = saved;
	[field removeFromSuperview];
	[w makeFirstResponder: tv];
      }

      printf("-- Japanese keys (backend)\n");
      wskey(0xff34);				/* 英数 (Hangul_Hanja) */
      type(@"ka");
      expect(@"英数: direct", @"ka");
      wskey(0xff31);				/* かな (Hangul) */
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"かな: Japanese", @"か");
      wskey(0xff31);
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"かな again: still Japanese", @"か");
      wskey(0xff2a);				/* 半角/全角 */
      type(@"ka");
      expect(@"半角/全角: direct", @"ka");
      wskey(0xff2a);
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"半角/全角: Japanese", @"か");
      type(@"nihongo");
      wskey(0xff22);				/* 無変換: off, commits */
      type(@"x");
      expect(@"無変換: commits, direct", @"にほんごx");
      wskey(0xff23);				/* 変換: on */
      type(@"nihongo");
      wskey(0xff23);				/* 変換 while composing: convert */
      special(NSCarriageReturnCharacter);
      expect(@"変換: on, then converts", @"日本語");
      wskey(0xfe52);				/* a dead key, on 半角/全角's code */
      check(@"a dead key reaches the app", delivered == 1 ? @"YES" : @"NO", @"YES");
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"and doesn't switch", @"か");

      printf("-- turned off for this user\n");
      type(@"nihongo");
      turned_on(NO);
      expect(@"off: what was typed is kept", @"にほんご");
      key(@" ", NSControlKeyMask);
      wskey(0xff31);
      wskey(0xffec);
      [tv setString: @""];
      type(@"ka");
      expect(@"off: no key turns it on", @"ka");
      turned_on(YES);
      wskey(0xff31);
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"on again", @"か");

      printf("-- Command alone (US keyboard)\n");
      wskey(0xffeb);				/* left ⌘ */
      type(@"ka");
      expect(@"left ⌘ alone: direct", @"ka");
      wskey(0xffec);				/* right ⌘ */
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"right ⌘ alone: Japanese", @"か");
      wsevent(WS_EVENT_KEY_DOWN, 0xffeb);	/* left ⌘ + Shift: a chord */
      wskey(0xffe1);
      wsevent(WS_EVENT_KEY_UP, 0xffeb);
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"left ⌘ in a chord: no switch", @"か");
      wsevent(WS_EVENT_KEY_DOWN, 0xffeb);	/* left ⌘ held */
      [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.8]];
      wsevent(WS_EVENT_KEY_UP, 0xffeb);
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"left ⌘ held: no switch", @"か");

      key(@" ", NSControlKeyMask);			/* Japanese off */
      type(@"abc");
      expect(@"direct input when off", @"abc");

      printf("%s (%d failures)\n", failures ? "FAILED" : "PASSED", failures);
      return failures ? 1 : 0;
    }
}
