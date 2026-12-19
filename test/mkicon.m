/* mkicon: draws JapaneseInput.app's icon (a rounded plate with "あ") to
   the PNG file given. Run once; the PNG is kept in settings/Resources. */
#import <AppKit/AppKit.h>

int
main(int argc, char **argv)
{
  @autoreleasepool
    {
      [NSApplication sharedApplication];
      CGFloat s = 128;
      NSImage *img = [[NSImage alloc] initWithSize: NSMakeSize(s, s)];
      [img lockFocus];
      [[NSColor clearColor] set];
      NSRectFill(NSMakeRect(0, 0, s, s));
      NSRect plate = NSInsetRect(NSMakeRect(0, 0, s, s), 8, 8);
      NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect: plate xRadius: 24 yRadius: 24];
      NSGradient *g = [[NSGradient alloc]
			initWithStartingColor: [NSColor colorWithCalibratedRed: 0.16 green: 0.42 blue: 0.56 alpha: 1]
				  endingColor: [NSColor colorWithCalibratedRed: 0.08 green: 0.20 blue: 0.30 alpha: 1]];
      [g drawInBezierPath: p angle: -90];
      [[NSColor colorWithCalibratedWhite: 1 alpha: 0.25] set];
      [p setLineWidth: 2];
      [p stroke];
      NSDictionary *a = [NSDictionary dictionaryWithObjectsAndKeys:
	[NSFont boldSystemFontOfSize: 64], NSFontAttributeName,
	[NSColor whiteColor], NSForegroundColorAttributeName, nil];
      NSString *t = @"あ";
      NSSize ts = [t sizeWithAttributes: a];
      [t drawAtPoint: NSMakePoint(floor((s - ts.width) / 2), floor((s - ts.height) / 2) + 2)
      withAttributes: a];
      NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithFocusedViewRect: NSMakeRect(0, 0, s, s)];
      [img unlockFocus];
      [[rep representationUsingType: NSPNGFileType properties: nil]
	writeToFile: [NSString stringWithUTF8String: argv[1]] atomically: YES];
    }
  return 0;
}
