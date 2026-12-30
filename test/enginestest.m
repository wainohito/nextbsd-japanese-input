/* enginestest: what an app and the Dock get as things are for this user:
   the input method and the Dock extra only with a conversion engine
   installed (NBIMEEnginesInstalled) and Japanese input turned on
   (NBIMETurnedOn).
   usage: enginestest JapaneseInput.dockextra yes|no
   The app loads the bundle by itself, from GSAppKitUserBundles, or not. */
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
      if (argc < 3)
	return 2;
      BOOL want = strcmp(argv[2], "yes") == 0, ok = YES;
      [NSApplication sharedApplication];
      BOOL there = [[NSInputManager currentInputManager]
		     respondsToSelector: @selector(engine)];
      ok = ok && there == want;
      printf("%s input method %s\n", there == want ? "OK  " : "FAIL",
	     there ? "in the app" : "not in the app");
      NSBundle *b = [NSBundle bundleWithPath: [NSString stringWithUTF8String: argv[1]]];
      id extra = [[[b principalClass] alloc] initWithDockHost: nil];
      BOOL shown = [extra isAvailable];
      ok = ok && extra != nil && shown == want;
      printf("%s Dock extra %s: %s\n", shown == want ? "OK  " : "FAIL", shown ? "shown" : "not shown",
	     [[extra toolTip] UTF8String]);
      return ok ? 0 : 1;
    }
}
