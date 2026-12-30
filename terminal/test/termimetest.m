/* termimetest: NBInputMethod in Terminal. Terminal's own view (built from
   ../src, with its input method support) in a window, with no shell:
   what the terminal would send to the shell is recorded instead. Keys go
   to the view's keyDown: as AppKit would send them.
   usage: termimetest BUNDLE */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <GNUstepGUI/GSDisplayServer.h>
#include <WindowServer/WSTypes.h>
#include <string.h>
#import "TerminalView.h"

static TerminalView *tv;
static NSMutableData *sent;
static int failures;

/* In place of -[TerminalView ts_sendCString:length:]: record, don't send. */
static void
record(id self, SEL _cmd, const char *bytes, int length)
{
  [sent appendBytes: bytes length: length];
}

static void
spin(double s)
{
  [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: s]];
}

static void
key(NSString *chars, NSUInteger mods)
{
  NSEvent *e = [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint
			   modifierFlags: mods timestamp: 0
			    windowNumber: [[tv window] windowNumber] context: nil
			      characters: chars charactersIgnoringModifiers: chars
			       isARepeat: NO keyCode: 30];
  /* Control keys come by way of key equivalents, as in Terminal. */
  if (!(mods & NSControlKeyMask) || ![tv performKeyEquivalent: e])
    [tv keyDown: e];
  spin(0.03);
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

/* A key from WindowServer with no text, through the backend. */
static void
wskey(unsigned keycode, unsigned keysym)
{
  for (int up = 0; up < 2; up++)
    {
      ws_event_t ev;
      memset(&ev, 0, sizeof(ev));
      ev.hdr.type = up ? WS_EVENT_KEY_UP : WS_EVENT_KEY_DOWN;
      ev.u.key.keycode = keycode;
      ev.u.key.keysym = keysym;
      id server = GSCurrentServer();
      SEL s = @selector(_keyEvent:);
      ((void (*)(id, SEL, const ws_event_t *))[server methodForSelector: s])(server, s, &ev);
    }
  NSEvent *e;
  while ((e = [NSApp nextEventMatchingMask: NSKeyDownMask | NSKeyUpMask
				 untilDate: [NSDate dateWithTimeIntervalSinceNow: 0.05]
				    inMode: NSDefaultRunLoopMode dequeue: YES]) != nil)
    if ([e type] == NSKeyDown)
      [tv keyDown: e];
}

/* What was sent since the last call, escapes shown as \e. */
static NSString *
output(void)
{
  spin(0.1);
  NSString *s = [[NSString alloc] initWithData: sent encoding: NSUTF8StringEncoding];
  [sent setLength: 0];
  NSMutableString *m = [NSMutableString string];
  for (NSUInteger i = 0; i < [s length]; i++)
    {
      unichar c = [s characterAtIndex: i];
      if (c == 033)
	[m appendString: @"\\e"];
      else if (c == '\r')
	[m appendString: @"\\r"];
      else if (c < 32 || c == 127)
	[m appendFormat: @"^%c", c == 127 ? '?' : c + 64];
      else
	[m appendFormat: @"%C", c];
    }
  return m;
}

static void
check(NSString *what, NSString *got, NSString *want)
{
  BOOL ok = want == nil || [got isEqualToString: want];
  if (!ok)
    failures++;
  printf("%s %-40s => \"%s\"%s%s%s\n", want == nil ? "    " : ok ? "OK  " : "FAIL",
	 [what UTF8String], [got UTF8String],
	 ok ? "" : " (want \"", ok ? "" : [want UTF8String], ok ? "" : "\")");
}

static NSString *
marked(void)
{
  return [tv hasMarkedText] ? [[tv valueForKey: @"_marked"] string] : @"(none)";
}

int
main(int argc, char **argv)
{
  @autoreleasepool
    {
      setvbuf(stdout, NULL, _IOLBF, 0);
      if (argc < 2)
	return 2;
      [NSApplication sharedApplication];
      NSBundle *b = [NSBundle bundleWithPath: [NSString stringWithUTF8String: argv[1]]];
      if (![b load])
	return 1;
      (void)[[[b principalClass] alloc] init];
      sent = [NSMutableData data];
      class_replaceMethod([TerminalView class], @selector(ts_sendCString:length:),
			  (IMP)record, "v@:*i");

      NSWindow *w = [[NSWindow alloc] initWithContentRect: NSMakeRect(200, 300, 500, 300)
						 styleMask: NSTitledWindowMask
						   backing: NSBackingStoreBuffered defer: NO];
      tv = [[TerminalView alloc] initWithFrame: NSMakeRect(0, 0, 500, 300)];
      [w setContentView: tv];
      [w makeFirstResponder: tv];
      [w orderFront: nil];
      spin(0.5);

      printf("-- direct input (Japanese off)\n");
      type(@"ls");
      special('\r');
      check(@"keys reach the shell", output(), @"ls\\r");
      key(@"c", NSControlKeyMask);
      check(@"Control-C", output(), @"^C");
      {
	NSEvent *e = [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint
				 modifierFlags: NSControlKeyMask timestamp: 0
				  windowNumber: [[tv window] windowNumber] context: nil
				    characters: @"\003" charactersIgnoringModifiers: @"c"
				     isARepeat: NO keyCode: 30];
	[tv performKeyEquivalent: e];
	check(@"Control-C as the backend sends it", output(), @"^C");
      }
      special(NSUpArrowFunctionKey);
      check(@"arrow: escape sequence", output(), nil);

      printf("-- Japanese\n");
      key(@" ", NSControlKeyMask);			/* Japanese on */
      check(@"toggle key sends nothing", output(), @"");
      type(@"nihongo");
      check(@"composing: nothing sent", output(), @"");
      check(@"composing: marked text", marked(), @"にほんご");
      special(' ');
      check(@"converted: still nothing sent", output(), @"");
      check(@"converted: marked text", marked(), @"日本語");
      special('\r');
      check(@"Return commits, without a newline", output(), @"日本語");
      check(@"no marked text after", marked(), @"(none)");
      special('\r');
      check(@"Return with nothing composed", output(), @"\\r");

      type(@"desu");
      special(NSF7FunctionKey);
      check(@"F7: katakana, not committed", marked(), @"デス");
      check(@"F7: nothing sent", output(), @"");
      special('\r');
      check(@"committed", output(), @"デス");

      type(@"kak");
      special(NSDeleteCharacter);
      check(@"BackSpace edits the composition", marked(), @"か");
      special(NSDeleteCharacter);
      check(@"BackSpace to empty: nothing sent", output(), @"");
      special(NSDeleteCharacter);
      check(@"BackSpace with nothing composed", output(), @"^?");

      type(@"kisyadekisyasita"); special(' ');
      check(@"segments", marked(), nil);
      if (getenv("TERMIME_SNAP"))
	{
	  [tv display];
	  NSBitmapImageRep *rep = [tv bitmapImageRepForCachingDisplayInRect: [tv bounds]];
	  [tv cacheDisplayInRect: [tv bounds] toBitmapImageRep: rep];
	  [[rep representationUsingType: NSPNGFileType properties: nil]
	    writeToFile: [NSString stringWithUTF8String: getenv("TERMIME_SNAP")]
	     atomically: YES];
	}
      special(0x1b);
      check(@"Escape: back to the reading", marked(), @"きしゃできしゃした");
      special(0x1b);
      check(@"Escape cancels: nothing sent", output(), @"");
      check(@"Escape cancels: no marked text", marked(), @"(none)");
      special(0x1b);
      check(@"Escape with nothing composed", output(), @"\\e");
      output();

      type(@"a,");
      key(@"c", NSControlKeyMask);
      check(@"Control-C while composing", output(), nil);
      check(@"  marked after", marked(), nil);
      output();

      printf("-- click commits\n");
      type(@"aiu");
      NSEvent *e = [NSEvent mouseEventWithType: NSLeftMouseDown location: NSMakePoint(10, 10)
				 modifierFlags: 0 timestamp: 0
				  windowNumber: [w windowNumber] context: nil
				   eventNumber: 0 clickCount: 1 pressure: 1];
      [tv mouseDown: e];
      check(@"click commits", output(), @"あいう");
      check(@"no marked text after click", marked(), @"(none)");

      printf("-- Japanese keys (they type nothing)\n");
      wskey(131, 0xff34);			/* 英数 */
      type(@"ka");
      check(@"英数: direct", output(), @"ka");
      wskey(130, 0xff31);			/* かな */
      type(@"nihongo");
      wskey(100, 0xff23);			/* 変換 */
      check(@"かな, 変換: converted", marked(), @"日本語");
      special('\r');
      check(@"committed", output(), @"日本語");

      printf("-- Japanese off\n");
      key(@" ", NSControlKeyMask);
      type(@"ka");
      check(@"direct again", output(), @"ka");

      printf(failures ? "FAILED (%d failures)\n" : "PASSED (0 failures)\n", failures);
      return failures != 0;
    }
}
