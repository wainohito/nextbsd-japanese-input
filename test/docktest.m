/* docktest: loads JapaneseInput.dockextra with a stand-in Dock, sends it
   the apps' state notifications and prints its tooltip and menu; writes
   the tile, as drawn in each state, to /tmp/docktest-*.png.
   usage: docktest EXTRA */
#import <AppKit/AppKit.h>

@protocol DockExtraLike
- (id) initWithDockHost: (id)host;
- (void) drawInRect: (NSRect)rect;
- (NSString *) toolTip;
- (NSMenu *) menuForEvent: (NSEvent *)event;
- (NSString *) statusItemTitle;
@end

@interface FakeHost : NSObject
@property int redraws;
@end
@implementation FakeHost
- (void) dockExtraNeedsDisplay: (id)e { _redraws++; }
- (void) dockExtraAvailabilityDidChange: (id)e {}
- (NSRect) dockExtra: (id)e panelFrameForSize: (NSSize)size
{
  return NSMakeRect(300, 300, size.width, size.height);
}
@end

@interface Recorder : NSObject
@property NSDictionary *info;
@end
@implementation Recorder
- (void) got: (NSNotification *)n { _info = [n userInfo]; }
@end

static id <DockExtraLike> extra;
static FakeHost *host;

static void
spin(void)
{
  [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.5]];
}

static void
post(NSDictionary *info)
{
  [[NSDistributedNotificationCenter defaultCenter]
    postNotificationName: @"org.nextbsd.NBInputMethod.state" object: nil
		userInfo: info deliverImmediately: YES];
  spin();
}

static void
show(NSString *label)
{
  printf("== %s (redraws %d)\n  tooltip: %s\n  title: %s\n", [label UTF8String], [host redraws],
	 [[extra toolTip] UTF8String], [[extra statusItemTitle] UTF8String]);
  NSMenu *m = [extra menuForEvent: nil];
  for (NSMenuItem *i in [m itemArray])
    printf("  %s %s%s\n", [i state] == NSOnState ? "✓" : " ",
	   [i isSeparatorItem] ? "-----" : [[i title] UTF8String],
	   [i isEnabled] || [i isSeparatorItem] ? "" : "  (disabled)");
  NSImage *img = [[NSImage alloc] initWithSize: NSMakeSize(64, 64)];
  [img lockFocus];
  [[NSColor colorWithCalibratedRed: 0.3 green: 0.4 blue: 0.5 alpha: 1] set];
  NSRectFill(NSMakeRect(0, 0, 64, 64));
  [(id <DockExtraLike>)extra drawInRect: NSMakeRect(0, 0, 64, 64)];
  NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithFocusedViewRect: NSMakeRect(0, 0, 64, 64)];
  [img unlockFocus];
  NSString *path = [NSString stringWithFormat: @"/tmp/docktest-%@.png", label];
  [[rep representationUsingType: NSPNGFileType properties: nil] writeToFile: path atomically: YES];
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
      host = [FakeHost new];
      extra = [(id <DockExtraLike>)[[b principalClass] alloc] initWithDockHost: host];
      spin();
      show(@"start");
      post(@{@"Pid": @4242, @"Active": @YES, @"Enabled": @YES, @"Engine": @"azookey", @"App": @"TextEdit"});
      show(@"japanese");
      post(@{@"Pid": @4242, @"Active": @YES, @"Enabled": @NO, @"Engine": @"azookey", @"App": @"TextEdit"});
      show(@"direct");
      post(@{@"Pid": @4242, @"Active": @NO, @"Enabled": @NO, @"Engine": @"azookey", @"App": @"TextEdit"});
      show(@"noclient");

      /* The mode request names the app. */
      post(@{@"Pid": @4242, @"Active": @YES, @"Enabled": @NO, @"Engine": @"azookey", @"App": @"TextEdit"});
      Recorder *r = [Recorder new];
      [[NSDistributedNotificationCenter defaultCenter]
	addObserver: r selector: @selector(got:)
	       name: @"org.nextbsd.NBInputMethod.setEnabled" object: nil];
      NSMenu *m = [extra menuForEvent: nil];
      NSMenuItem *jp = [m itemAtIndex: 0];
      [NSApp sendAction: [jp action] to: [jp target] from: jp];
      spin();
      printf("== setEnabled request: %s\n", [[[r info] description] UTF8String]);
      /* The panel a click opens, drawn to a PNG. */
      NSEvent *click = [NSEvent mouseEventWithType: NSLeftMouseDown location: NSZeroPoint
				     modifierFlags: 0 timestamp: 0 windowNumber: 0
					   context: nil eventNumber: 0 clickCount: 1
					  pressure: 1];
      printf("== click gives a menu: %s\n", [extra menuForEvent: click] ? "yes" : "no");
      spin();
      for (NSWindow *w in [NSApp windows])
	if ([w isKindOfClass: [NSPanel class]] && [w isVisible])
	  {
	    NSView *v = [w contentView];
	    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect: [v bounds]];
	    [v cacheDisplayInRect: [v bounds] toBitmapImageRep: rep];
	    [[rep representationUsingType: NSPNGFileType properties: nil]
	      writeToFile: @"/tmp/docktest-panel.png" atomically: YES];
	    printf("== panel \"%s\" %.0fx%.0f\n", [[w title] UTF8String],
		   [v bounds].size.width, [v bounds].size.height);
	  }

      /* The menu's engines: to another one and back, with the servers. */
      NSString *first = nil;
      for (int turn = 0; turn < 2; turn++)
	{
	  NSMenuItem *pick = nil;
	  for (NSMenuItem *i in [[extra menuForEvent: nil] itemArray])
	    if ([i representedObject] != nil)
	      {
		if ([i state] == NSOnState && first == nil)
		  first = [i representedObject];
		else if (turn == 0 ? [i state] != NSOnState && pick == nil
				   : [[i representedObject] isEqual: first])
		  pick = i;
	      }
	  if (pick == nil)
	    break;
	  [NSApp sendAction: [pick action] to: [pick target] from: pick];
	  for (int n = 0; n < 8; n++)
	    spin();
	  printf("== chose %s: %s\n", [[pick title] UTF8String], [[extra toolTip] UTF8String]);
	}

      /* The check mark, magnified on the menu's background. */
      NSImage *check = [[[extra menuForEvent: nil] itemAtIndex: 0] onStateImage];
      NSImage *big = [[NSImage alloc] initWithSize: NSMakeSize(48, 48)];
      [big lockFocus];
      [[NSColor controlBackgroundColor] set];
      NSRectFill(NSMakeRect(0, 0, 48, 48));
      [check drawInRect: NSMakeRect(6, 6, 36, 36) fromRect: NSZeroRect
	      operation: NSCompositeSourceOver fraction: 1];
      NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithFocusedViewRect: NSMakeRect(0, 0, 48, 48)];
      [big unlockFocus];
      [[rep representationUsingType: NSPNGFileType properties: nil]
	writeToFile: @"/tmp/docktest-check.png" atomically: YES];
      return 0;
    }
}
