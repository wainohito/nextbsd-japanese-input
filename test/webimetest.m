/* webimetest: NBInputMethod in a web page. A real WebView (WebKit.framework,
   nextbsd/WebKit's GNUstep layer, with the input method bridge from
   ../webkit-gnustep) shows a page with a text field; synthetic keys go to
   the view's keyDown: as AppKit would send them, and the field's value
   is read back with JavaScript.
   usage: webimetest BUNDLE   (run with ../webkit-gnustep/obj first in
   LD_LIBRARY_PATH to test the layer built there) */
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>

static WebView *wv;
static int failures;

static void
spin(double s)
{
  [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: s]];
}

static NSString *
js(NSString *script)
{
  __block NSString *result = nil;
  __block BOOL done = NO;
  [wv evaluateJavaScript: script completionHandler: ^(NSString *r, NSError *e) {
      result = e ? [@"ERROR " stringByAppendingString: [e localizedDescription]] : r;
      done = YES;
    }];
  for (int i = 0; i < 100 && !done; i++)
    spin(0.05);
  return result;
}

static void
key2(NSString *chars, NSString *plain, NSUInteger mods)
{
  for (int up = 0; up < 2; up++)
    {
      NSEvent *e = [NSEvent keyEventWithType: up ? NSKeyUp : NSKeyDown
				    location: NSZeroPoint modifierFlags: mods
				   timestamp: 0 windowNumber: [[wv window] windowNumber]
				     context: nil characters: chars
		 charactersIgnoringModifiers: plain isARepeat: NO
				     keyCode: 30];
      if (up)
	[wv keyUp: e];
      else
	[wv keyDown: e];
    }
  spin(0.05);
}

static void
key(NSString *chars, NSUInteger mods)
{
  key2(chars, chars, mods);
}

/* As NextBSD's backend sends a key with Shift: charactersIgnoringModifiers
   is the key without it. */
static void
shifted(NSString *chars, NSString *plain)
{
  key2(chars, plain, NSShiftKeyMask);
}

static void
click(NSPoint p)
{
  for (int up = 0; up < 2; up++)
    {
      NSPoint w = [wv convertPoint: p toView: nil];
      NSEvent *e = [NSEvent mouseEventWithType: up ? NSLeftMouseUp : NSLeftMouseDown
				      location: w modifierFlags: 0 timestamp: 0
				  windowNumber: [[wv window] windowNumber] context: nil
				   eventNumber: 0 clickCount: 1 pressure: 1];
      if (up)
	[wv mouseUp: e];
      else
	[wv mouseDown: e];
    }
  spin(0.1);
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

static NSString *
value(void)
{
  spin(0.3);
  return js(@"document.getElementById('q').value");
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

static void
clear(void)
{
  js(@"var q = document.getElementById('q'); q.value = ''; q.focus(); 'ok'");
  spin(0.2);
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
	return 1;
      (void)[[[b principalClass] alloc] init];

      NSWindow *w = [[NSWindow alloc] initWithContentRect: NSMakeRect(200, 300, 500, 300)
						 styleMask: NSTitledWindowMask
						   backing: NSBackingStoreBuffered defer: NO];
      wv = [[WebView alloc] initWithFrame: NSMakeRect(0, 0, 500, 300)];
      [w setContentView: wv];
      [w makeFirstResponder: wv];
      [wv loadHTMLString: @"<html><body><p>前の文</p><input id=q autofocus size=40>"
			  @"<script>document.addEventListener('keydown', e => "
			  @"{ window.lastKey = e.key; })</script></body></html>"
		 baseURL: nil];
      for (int i = 0; i < 100; i++)
	{
	  spin(0.1);
	  if ([js(@"document.readyState") isEqualToString: @"complete"])
	    break;
	}
      clear();
      spin(0.5);

      printf("-- direct input (Japanese off)\n");
      type(@"abc");
      check(@"keys reach the page", value(), @"abc");
      special(NSDeleteCharacter);
      check(@"BackSpace reaches the page", value(), @"ab");
      clear();

      printf("-- Japanese\n");
      key(@" ", NSControlKeyMask);			/* Japanese on */
      type(@"nihongo");
      check(@"composing: preedit in the field", value(), @"にほんご");
      special(' ');
      check(@"converted, still composing", value(), @"日本語");
      special(NSCarriageReturnCharacter);
      check(@"committed", value(), @"日本語");
      check(@"Return did not reach the page", js(@"window.lastKey == 'Enter' ? 'yes' : 'no'"), @"no");
      type(@"desu");
      special(NSF7FunctionKey);
      check(@"F7 katakana, not committed", value(), @"日本語デス");
      special(NSCarriageReturnCharacter);
      check(@"committed after text", value(), @"日本語デス");
      clear();

      type(@"kisyadekisyasita"); special(' ');
      check(@"segments", value(), nil);
      special(NSRightArrowFunctionKey); special(' '); special(' ');
      check(@"2nd segment, next candidate", value(), nil);
      if (getenv("WEBIME_SNAP"))
	{
	  spin(0.5);
	  NSData *png = [[wv currentFrameImageRep] representationUsingType: NSPNGFileType
								properties: nil];
	  [png writeToFile: [NSString stringWithUTF8String: getenv("WEBIME_SNAP")]
		atomically: YES];
	}
      special(0x1b); special(0x1b);
      check(@"Escape: back to the reading", value(), @"きしゃできしゃした");
      special(0x1b);
      check(@"Escape: cancelled", value(), @"");
      clear();

      type(@"a"); special(NSCarriageReturnCharacter);
      special(NSDeleteCharacter);
      check(@"BackSpace after commit edits the page", value(), @"");

      printf("-- Shift\n");
      shifted(@"!", @"1");
      check(@"Shift-1 is !", value(), @"！");
      special(NSCarriageReturnCharacter);
      clear();
      shifted(@"A", @"a"); type(@"pple");
      check(@"Shift-A: the rest as typed", value(), @"Apple");
      special(NSCarriageReturnCharacter);
      type(@"ka");
      check(@"next reading is romaji again", value(), @"Appleか");
      special(NSCarriageReturnCharacter);
      clear();

      printf("-- click while composing\n");
      if (getenv("WEBIME_PROBE"))
	{
	  type(@"nihongo");
	  [wv performSelector: @selector(unmarkText)];
	  [[NSInputManager currentInputManager] markedTextAbandoned: wv];
	  check(@"probe: unmarkText alone", value(), nil);
	  click(NSMakePoint(250, 250));
	  check(@"probe: then click", value(), nil);
	  clear();
	}
      type(@"nihongo");
      click(NSMakePoint(250, 250));
      check(@"click keeps the reading as text", value(), @"にほんご");
      clear();
      type(@"nihongo"); special(' ');
      click(NSMakePoint(250, 250));
      check(@"click keeps the conversion", value(), @"日本語");
      js(@"document.getElementById('q').focus(); 'ok'");
      spin(0.2);
      type(@"ka");
      check(@"typing after the click composes anew", value(), @"日本語か");
      special(0x1b);
      clear();

      key(@" ", NSControlKeyMask);			/* Japanese off */
      type(@"ok");
      check(@"direct again", value(), @"ok");

      printf("%s (%d failures)\n", failures ? "FAILED" : "PASSED", failures);
      return failures ? 1 : 0;
    }
}
