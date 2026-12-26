/* enginestest: what the input method does with and without the conversion
   engines installed (NBIMEEnginesInstalled).
   usage: enginestest NBInputMethod.bundle JapaneseInput.dockextra yes|no
   HOME decides whether ~/Library/NBIME counts; the test only looks. */
#import <AppKit/AppKit.h>

@interface NSObject (Extra)
- (id) initWithDockHost: (id)host;
- (BOOL) isAvailable;
- (NSString *) toolTip;
@end

int
main(int argc, char **argv)
{
  @autoreleasepool
    {
      if (argc < 4)
	return 2;
      BOOL want = strcmp(argv[3], "yes") == 0, ok = YES;
      [NSApplication sharedApplication];
      IMP before = [NSInputManager methodForSelector: @selector(currentInputManager)];
      NSBundle *b = [NSBundle bundleWithPath: [NSString stringWithUTF8String: argv[1]]];
      id loader = [[[b principalClass] alloc] init];
      BOOL hooked = [NSInputManager methodForSelector: @selector(currentInputManager)] != before;
      ok = ok && loader != nil && hooked == want;
      printf("%s input manager %s\n", hooked == want ? "OK  " : "FAIL", hooked ? "replaced" : "left alone");
      b = [NSBundle bundleWithPath: [NSString stringWithUTF8String: argv[2]]];
      id extra = [[[b principalClass] alloc] initWithDockHost: nil];
      BOOL shown = [extra isAvailable];
      ok = ok && extra != nil && shown == want;
      printf("%s Dock extra %s: %s\n", shown == want ? "OK  " : "FAIL", shown ? "shown" : "not shown",
	     [[extra toolTip] UTF8String]);
      return ok ? 0 : 1;
    }
}
