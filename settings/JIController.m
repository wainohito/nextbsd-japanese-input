/* JapaneseInput.app: NBInputMethod's settings, laid out like NextBSD's
   settings apps (apps-settings, Mouse.app): the theme's metrics, NeXT
   style groups, one window that is rebuilt when what it shows changes.

   Every choice is saved at once in the defaults domain
   org.nextbsd.NBInputMethod (NBIMEShared.h) and the apps and the Dock
   are told; the engine and its own options also act on its server. */
#import "JIController.h"
#import "NBIMEShared.h"
#import "JICatalog.h"

/* Layout, in points: AppearanceMetrics.h (nextbsd/nextbsd#871). */
#define JIMargin 24.0		/* METRICS_CONTENT_SIDE_MARGIN */
#define JITopMargin 15.0	/* METRICS_CONTENT_TOP_MARGIN */
#define JIBottomMargin 20.0	/* METRICS_CONTENT_BOTTOM_MARGIN */
#define JIWindowWidth 560.0
#define JIIconSize 48.0
#define JIButtonWidth 100.0	/* METRICS_BUTTON_MIN_WIDTH */
#define JIButtonHeight 22.0
#define JIRowGap 12.0
#define JIGroupGap 20.0		/* METRICS_SPACE_20 */
#define JIBoxInset 16.0		/* METRICS_SPACE_16 */
#define JISwitchHeight 18.0	/* METRICS_RADIO_BUTTON_SIZE */
#define JILine 22.0
#define JILabelWidth 130.0
#define JIPopupWidth 220.0
#define JIIndent 20.0		/* an option or note under a switch */

#define JIEngineNameWidth 110.0
#define JIMemoryWidth 70.0
#define JIRowButtonWidth 64.0
#define JIRow 26.0		/* a line with a button at its end */

@interface JIFlippedView : NSView
@end
@implementation JIFlippedView
- (BOOL) isFlipped { return YES; }
@end

static NSTextField *
JILabel(NSRect frame, NSString *text, NSFont *font)
{
  NSTextField *l = [[NSTextField alloc] initWithFrame: frame];
  [l setStringValue: text ? text : @""];
  [l setEditable: NO];
  [l setSelectable: NO];
  [l setBordered: NO];
  [l setBezeled: NO];
  [l setDrawsBackground: NO];
  if (font != nil)
    [l setFont: font];
  return l;
}

static NSFont *
JISmallFont(void)
{
  return [NSFont systemFontOfSize: [NSFont smallSystemFontSize]];
}

/* A label right-aligned in the label column, for a control beside it. */
static NSTextField *
JIRowLabel(CGFloat y, NSString *text)
{
  NSTextField *l = JILabel(NSMakeRect(0, y + 2, JILabelWidth, 20), text, nil);
  [l setAlignment: NSRightTextAlignment];
  return l;
}

/* A NeXT-style group: a titled box around inner. */
static NSBox *
JIGroup(NSString *title, NSView *inner, CGFloat width)
{
  NSBox *box = [[NSBox alloc] initWithFrame: NSMakeRect(0, 0, width, 100)];
  [box setTitle: title];
  [box setTitlePosition: NSAtTop];
  [box setBorderType: NSGrooveBorder];
  [box setContentViewMargins: NSMakeSize(JIBoxInset, JIBoxInset)];
  [box setContentView: inner];
  [box sizeToFit];
  return box;
}

/* The inside width of a group as wide as the window's content. */
static CGFloat
JIGroupInnerWidth(void)
{
  NSBox *box = [[NSBox alloc] initWithFrame: NSMakeRect(0, 0, 400, 100)];
  [box setTitle: @"X"];
  [box setTitlePosition: NSAtTop];
  [box setBorderType: NSGrooveBorder];
  [box setContentViewMargins: NSMakeSize(JIBoxInset, JIBoxInset)];
  return JIWindowWidth - 2 * JIMargin - (400 - NSWidth([[box contentView] frame]));
}

@implementation JIController
{
  NSWindow *_window;
  NSString *_shown;		/* what the window shows, to rebuild on change */
  NSArray *_engines;		/* the engine rows, by tag */
  NSArray *_options;		/* the chosen engine's, by tag */
  NSString *_changingTo;	/* its server is starting */
  JICatalog *_catalog;		/* engines to add */
  NSArray *_offers;		/* those rows, by tag */
  NSPanel *_keysPanel;
  NSTimer *_timer;
  /* The user dictionary window. */
  NSPanel *_dictPanel;
  NSTableView *_dictTable;
  NSMutableArray *_dictEntries;
  NSTextField *_dictReading, *_dictWord;
  NSPopUpButton *_dictKind;
  /* The excluded apps window. */
  NSPanel *_appsPanel;
  NSTableView *_appsTable;
  NSMutableArray *_apps;
  NSTextField *_appName;
}

/* ------------------------------------------------------------------ */

- (void) applicationDidFinishLaunching: (NSNotification *)n
{
  NSImage *icon = [NSImage imageNamed: @"JapaneseInput.png"];
  if (icon != nil)
    [NSApp setApplicationIconImage: icon];
  [self _buildMenu];
  _window = [[NSWindow alloc]
	      initWithContentRect: NSMakeRect(200, 200, JIWindowWidth, 300)
			styleMask: NSTitledWindowMask | NSClosableWindowMask
				   | NSMiniaturizableWindowMask
			  backing: NSBackingStoreBuffered
			    defer: NO];
  [_window setTitle: NBIMEString(@"Japanese Input")];
  [_window setReleasedWhenClosed: NO];
  [_window setFrameAutosaveName: @"JapaneseInput"];

  NSDistributedNotificationCenter *dnc = [NSDistributedNotificationCenter defaultCenter];
  [dnc addObserver: self selector: @selector(_reload)
	      name: NBIMESettingsChanged object: nil];
  [dnc addObserver: self selector: @selector(_reload)
	      name: NBIMEDockExtrasChanged object: nil];
  /* The servers' state: no notification for it, so look now and then. */
  _timer = [NSTimer scheduledTimerWithTimeInterval: 2.0 target: self
					  selector: @selector(_reload)
					  userInfo: nil repeats: YES];
  _catalog = [[JICatalog alloc] initWithTarget: self action: @selector(_catalogChanged:)];
  [self _reload];
  [_window makeKeyAndOrderFront: self];

  /* For checking the layout without a screen grab:
     JapaneseInput -JISnapshot /tmp/x.png draws the window and quits. */
  NSString *snap = [[NSUserDefaults standardUserDefaults] stringForKey: @"JISnapshot"];
  if (snap != nil)
    {
      /* With -JICatalog YES, after looking for engines to add. */
      if ([[NSUserDefaults standardUserDefaults] boolForKey: @"JICatalog"])
	{
	  [_catalog find];
	  while ([_catalog isBusy])
	    [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.1]];
	}
      NSView *v = [_window contentView];
      NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect: [v bounds]];
      [v cacheDisplayInRect: [v bounds] toBitmapImageRep: rep];
      [[rep representationUsingType: NSPNGFileType properties: nil]
	writeToFile: snap atomically: YES];
      /* And the keys window, beside it: FILE-keys.png. */
      [self showKeys: nil];
      v = [_keysPanel contentView];
      rep = [v bitmapImageRepForCachingDisplayInRect: [v bounds]];
      [v cacheDisplayInRect: [v bounds] toBitmapImageRep: rep];
      [[rep representationUsingType: NSPNGFileType properties: nil]
	writeToFile: [[[snap stringByDeletingPathExtension] stringByAppendingString: @"-keys"]
		       stringByAppendingPathExtension: @"png"]
	 atomically: YES];
      /* And the excluded apps window: FILE-apps.png. */
      [self showApps: nil];
      v = [_appsPanel contentView];
      rep = [v bitmapImageRepForCachingDisplayInRect: [v bounds]];
      [v cacheDisplayInRect: [v bounds] toBitmapImageRep: rep];
      [[rep representationUsingType: NSPNGFileType properties: nil]
	writeToFile: [[[snap stringByDeletingPathExtension] stringByAppendingString: @"-apps"]
		       stringByAppendingPathExtension: @"png"]
	 atomically: YES];
      /* And the dictionary window: FILE-dict.png. */
      [self showDictionary: nil];
      v = [_dictPanel contentView];
      rep = [v bitmapImageRepForCachingDisplayInRect: [v bounds]];
      [v cacheDisplayInRect: [v bounds] toBitmapImageRep: rep];
      [[rep representationUsingType: NSPNGFileType properties: nil]
	writeToFile: [[[snap stringByDeletingPathExtension] stringByAppendingString: @"-dict"]
		       stringByAppendingPathExtension: @"png"]
	 atomically: YES];
      [NSApp terminate: self];
    }
}

- (BOOL) applicationShouldTerminateAfterLastWindowClosed: (NSApplication *)app
{
  return YES;
}

- (void) applicationWillTerminate: (NSNotification *)n
{
  [_timer invalidate];
  [[NSDistributedNotificationCenter defaultCenter] removeObserver: self];
}

- (void) _buildMenu
{
  NSMenu *menu = [[NSMenu alloc] initWithTitle: NBIMEString(@"Japanese Input")];
  NSMenu *windows = [[NSMenu alloc] initWithTitle: NBIMEString(@"Windows")];
  [menu addItemWithTitle: NBIMEString(@"Info Panel...")
		  action: @selector(orderFrontStandardAboutPanel:) keyEquivalent: @""];
  /* The windows beside the main one, and the learning reset. */
  NSMenu *tools = [[NSMenu alloc] initWithTitle: NBIMEString(@"Dictionary & Settings")];
  [[tools addItemWithTitle: NBIMEString(@"Word List...") action: @selector(showDictionary:)
	     keyEquivalent: @"d"] setTarget: self];
  [[tools addItemWithTitle: NBIMEString(@"Apps Without Japanese Input...") action: @selector(showApps:)
	     keyEquivalent: @""] setTarget: self];
  [[tools addItemWithTitle: NBIMEString(@"Keys...") action: @selector(showKeys:)
	     keyEquivalent: @"k"] setTarget: self];
  [[tools addItemWithTitle: NBIMEString(@"Reset Learning...") action: @selector(resetLearning:)
	     keyEquivalent: @""] setTarget: self];
  id <NSMenuItem> item = [menu addItemWithTitle: NBIMEString(@"Dictionary & Settings") action: NULL keyEquivalent: @""];
  [menu setSubmenu: tools forItem: item];
  item = [menu addItemWithTitle: NBIMEString(@"Windows") action: NULL keyEquivalent: @""];
  [windows addItemWithTitle: NBIMEString(@"Miniaturize Window") action: @selector(performMiniaturize:)
	      keyEquivalent: @"m"];
  [windows addItemWithTitle: NBIMEString(@"Close Window") action: @selector(performClose:) keyEquivalent: @"w"];
  [menu setSubmenu: windows forItem: item];
  [NSApp setWindowsMenu: windows];
  [menu addItemWithTitle: NBIMEString(@"Hide") action: @selector(hide:) keyEquivalent: @"h"];
  [menu addItemWithTitle: NBIMEString(@"Quit") action: @selector(terminate:) keyEquivalent: @"q"];
  [NSApp setMainMenu: menu];
}

/* ------------------------------------------------------------------ */
/* State                                                               */

- (NSString *) _stateOf: (NSString *)engine
{
  return NBIMEEngineRequest(engine, @"PING") ? NBIMEString(@"running") : NBIMEString(@"stopped");
}

/* Rebuilds the window when anything it shows has changed. */
- (void) _reload
{
  NSMutableString *state = [NSMutableString stringWithFormat: @"%@\n%@\n%@\n%d %d",
				  NBIMESettings(), [self _stateOf: NBIMESetting(@"Engine")],
				  _changingTo, (int)NBIMEDockExtraShown(), (int)NBIMETurnedOn()];
  /* An engine was installed, removed or updated. */
  for (NSString *e in NBIMEEngines())
    [state appendFormat: @"\n%@ %@ %@", e, NBIMEEngineInfo(e), NBIMEEngineOptions(e)];
  if ([state isEqualToString: _shown])
    return;
  _shown = state;
  [self _rebuild];
}

- (void) _rebuild
{
  CGFloat inner = JIGroupInnerWidth();
  CGFloat groupWidth = JIWindowWidth - 2 * JIMargin;
  NSArray *sections = [NSArray arrayWithObjects:
    [self _header: groupWidth],
    JIGroup(NBIMEString(@"Conversion Engine"), [self _engineSection: inner], groupWidth),
    JIGroup(NBIMEString(@"Typing"), [self _inputSection: inner], groupWidth),
    JIGroup(NBIMEString(@"Dictionary and Learning"), [self _dictSection: inner], groupWidth),
    JIGroup(@"Dock", [self _dockSection: inner], groupWidth), nil];

  CGFloat height = JITopMargin;
  for (NSView *s in sections)
    height += NSHeight([s frame]) + JIGroupGap;
  height += JIBottomMargin - JIGroupGap;

  JIFlippedView *content = [[JIFlippedView alloc]
			     initWithFrame: NSMakeRect(0, 0, JIWindowWidth, height)];
  CGFloat y = JITopMargin;
  for (NSView *s in sections)
    {
      [s setFrameOrigin: NSMakePoint(JIMargin, y)];
      [content addSubview: s];
      y += NSHeight([s frame]) + JIGroupGap;
    }

  /* No taller than the screen: past that, the content scrolls. */
  NSRect screen = [[_window screen] ? [_window screen] : [NSScreen mainScreen] visibleFrame];
  CGFloat chrome = NSHeight([_window frameRectForContentRect: NSMakeRect(0, 0, 100, 100)]) - 100;
  CGFloat maxHeight = floor(NSHeight(screen) - chrome);
  /* JIMaxHeight: a smaller screen, for checking the scrolling. */
  CGFloat forced = [[NSUserDefaults standardUserDefaults] floatForKey: @"JIMaxHeight"];
  if (forced > 0 && forced < maxHeight)
    maxHeight = forced;
  NSView *view = content;
  CGFloat width = JIWindowWidth;
  if (height > maxHeight)
    {
      NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:
				NSMakeRect(0, 0, JIWindowWidth, maxHeight)];
      [scroll setHasVerticalScroller: YES];
      [scroll setHasHorizontalScroller: NO];
      [scroll setBorderType: NSNoBorder];
      [scroll setDrawsBackground: NO];
      width = JIWindowWidth + NSWidth([[scroll verticalScroller] frame]);
      [scroll setFrameSize: NSMakeSize(width, maxHeight)];
      [scroll setDocumentView: content];
      /* The top first (the content is flipped). */
      [[scroll contentView] scrollToPoint: NSZeroPoint];
      [scroll reflectScrolledClipView: [scroll contentView]];
      view = scroll;
      height = maxHeight;
    }

  /* Keep the window's top left where it is, on the screen. */
  NSRect frame = [_window frame];
  NSRect newFrame = [_window frameRectForContentRect: NSMakeRect(0, 0, width, height)];
  newFrame.origin.x = frame.origin.x;
  newFrame.origin.y = NSMaxY(frame) - newFrame.size.height;
  if (NSMaxY(newFrame) > NSMaxY(screen))
    newFrame.origin.y = NSMaxY(screen) - NSHeight(newFrame);
  if (NSMinY(newFrame) < NSMinY(screen))
    newFrame.origin.y = NSMinY(screen);
  [_window setContentView: view];
  [_window setFrame: newFrame display: YES];
}

/* ------------------------------------------------------------------ */
/* Sections                                                            */

- (NSButton *) _button: (NSRect)frame type: (NSButtonType)type title: (NSString *)title
		 state: (BOOL)on action: (SEL)action in: (NSView *)view
{
  NSButton *b = [[NSButton alloc] initWithFrame: frame];
  [b setButtonType: type];
  [b setTitle: title];
  [b setState: on ? NSOnState : NSOffState];
  [b setTarget: self];
  [b setAction: action];
  if (type == NSMomentaryPushInButton)
    [b setBezelStyle: NSRoundedBezelStyle];
  [view addSubview: b];
  return b;
}

- (NSPopUpButton *) _popup: (NSRect)frame items: (NSArray *)items selected: (NSInteger)i
		    action: (SEL)action in: (NSView *)view
{
  NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame: frame pullsDown: NO];
  [p addItemsWithTitles: items];
  [p selectItemAtIndex: i];
  [p setTarget: self];
  [p setAction: action];
  [view addSubview: p];
  return p;
}

static CGFloat
add_note(NSView *view, CGFloat x, CGFloat y, CGFloat width, NSString *text)
{
  NSTextField *note = JILabel(NSMakeRect(x, y, width, 16), text, JISmallFont());
  [view addSubview: note];
  return 16;
}

- (NSView *) _header: (CGFloat)width
{
  JIFlippedView *v = [[JIFlippedView alloc] initWithFrame: NSMakeRect(0, 0, width, JIIconSize)];
  NSImageView *icon = [[NSImageView alloc] initWithFrame: NSMakeRect(0, 0, JIIconSize, JIIconSize)];
  [icon setImage: [NSApp applicationIconImage]];
  [icon setImageScaling: NSScaleProportionally];
  [icon setEditable: NO];
  [v addSubview: icon];
  CGFloat x = JIIconSize + 16, bw = 0;
  [v addSubview: JILabel(NSMakeRect(x, 4, width - x - bw - 8, 20), NBIMEString(@"Japanese Input"),
			 [NSFont boldSystemFontOfSize: 13])];
  [v addSubview: JILabel(NSMakeRect(x, 26, width - x - bw - 8, 18),
			 [NBIMESetting(@"ToggleKey") isEqual: @"none"]
			   ? NBIMEString(@"Switch Japanese input on and off in the Dock or with the Command keys.")
			   : [NSString stringWithFormat: NBIMEString(@"%@ switches Japanese input on and off."),
				       NBIMECurrentToggleKeyName()],
			 JISmallFont())];
  /* The keys, the excluded apps: in the 辞書と設定 menu. */

  /* On or off for this user; the rest of the window is how it works. */
  CGFloat y = JIIconSize + 10;
  [self _button: NSMakeRect(x, y, width - x, JISwitchHeight) type: NSSwitchButton
	  title: NBIMEString(@"Use Japanese input") state: NBIMETurnedOn()
	 action: @selector(toggleTurnedOn:) in: v];
  y += JILine;
  y += add_note(v, x + JIIndent, y, width - x - JIIndent,
		NBIMEString(@"Only for you. Apps start using it when they next open."));
  [v setFrameSize: NSMakeSize(width, y)];
  return v;
}

- (void) _engineRow: (NSString *)name info: (NSDictionary *)info size: (NSString *)size
		at: (CGFloat)y width: (CGFloat)width in: (NSView *)v
{
  CGFloat x = JIIndent + JIEngineNameWidth, right = width - JIRowButtonWidth - 8;
  [v addSubview: JILabel(NSMakeRect(x, y + 4, right - x - JIMemoryWidth, 16),
			 NBIMEEngineText([info objectForKey: @"Summary"]), JISmallFont())];
  NSTextField *m = JILabel(NSMakeRect(right - JIMemoryWidth, y + 4, JIMemoryWidth, 16),
			   size, JISmallFont());
  [m setAlignment: NSRightTextAlignment];
  [v addSubview: m];
}

- (NSButton *) _rowButton: (NSString *)title at: (CGFloat)y width: (CGFloat)width
		   action: (SEL)action tag: (NSUInteger)tag in: (NSView *)v
{
  NSButton *b = [self _button: NSMakeRect(width - JIRowButtonWidth, y + 1, JIRowButtonWidth, JIButtonHeight)
			 type: NSMomentaryPushInButton title: title state: NO action: action in: v];
  [b setTag: (NSInteger)tag];
  return b;
}

/* A row for each engine and each that can be added, then what the chosen
   one can be set to, and its server. Everything about an engine comes from
   its engine.plist. */
- (NSView *) _engineSection: (CGFloat)width
{
  JIFlippedView *v = [[JIFlippedView alloc] initWithFrame: NSMakeRect(0, 0, width, 100)];
  BOOL any = NBIMEEnginesInstalled(), canFind = [JICatalog available];
  NSString *chosen = _changingTo ? _changingTo : NBIMESetting(@"Engine");
  BOOL idle = _changingTo == nil && ![_catalog isBusy];
  CGFloat y = 0;
  _engines = NBIMEEngines();
  if (!any)
    y += add_note(v, 0, y, width, canFind
      ? NBIMEString(@"No conversion engine is installed. Find one to add.")
      : NBIMEString(@"No conversion engine is installed. Install the nbime-mozc package and log in again.")) + 8;
  for (NSUInteger i = 0; any && i < [_engines count]; i++)
    {
      NSString *e = [_engines objectAtIndex: i];
      NSButton *b = [self _button: NSMakeRect(0, y + 3, JIIndent + JIEngineNameWidth, JISwitchHeight)
			     type: NSRadioButton
			    title: NBIMEEngineName(e) state: [e isEqualToString: chosen]
			   action: @selector(chooseEngine:) in: v];
      [b setTag: (NSInteger)i];
      [b setEnabled: idle];
      NSInteger mb = NBIMEEngineMemory(e);
      [self _engineRow: e info: NBIMEEngineInfo(e)
		  size: mb > 0 ? [NSString stringWithFormat: NBIMEString(@"%ld MB"), (long)mb] : @""
		    at: y width: width in: v];
      /* What the user added. The one in use stays. */
      if ([_catalog hasUpdateFor: e])
	[[self _rowButton: NBIMEString(@"Update") at: y width: width
		   action: @selector(updateEngine:) tag: i in: v] setEnabled: idle];
      else if (NBIMEEngineIsOwn(e))
	[[self _rowButton: NBIMEString(@"Remove") at: y width: width
		   action: @selector(removeEngine:) tag: i in: v]
	  setEnabled: idle && ![e isEqualToString: chosen]];
      y += JIRow;
    }

  if (canFind)
    {
      _offers = [_catalog offers];
      for (NSUInteger i = 0; i < [_offers count]; i++)
	{
	  NSString *e = [_offers objectAtIndex: i];
	  NSDictionary *info = [_catalog infoFor: e];
	  NSTextField *name = JILabel(NSMakeRect(JIIndent, y + 4, JIEngineNameWidth, 18),
				      NBIMEEngineText([info objectForKey: @"Name"]), nil);
	  [name setTextColor: [NSColor disabledControlTextColor]];
	  [v addSubview: name];
	  [self _engineRow: e info: info
		      size: [NSString stringWithFormat: @"\u2193 %lld MB", [_catalog sizeOf: e] / 1000000 + 1]
			at: y width: width in: v];
	  [[self _rowButton: NBIMEString(@"Add") at: y width: width
		     action: @selector(addEngine:) tag: i in: v] setEnabled: idle];
	  y += JIRow;
	}
      y += 6;
      BOOL stop = [_catalog isBusy];
      [[self _button: NSMakeRect(0, y, 150, JIButtonHeight) type: NSMomentaryPushInButton
	       title: stop ? NBIMEString(@"Stop") : NBIMEString(@"Find Engines...") state: NO
	      action: stop ? @selector(stopCatalog:) : @selector(findEngines:) in: v]
	setEnabled: _changingTo == nil];
      if ([_catalog message] != nil)
	[v addSubview: JILabel(NSMakeRect(158, y + 4, width - 158, 16), [_catalog message], JISmallFont())];
      y += JIButtonHeight + 6;
    }
  if (!any)
    {
      [v setFrameSize: NSMakeSize(width, y)];
      return v;
    }
  y += 4;
  NSBox *line = [[NSBox alloc] initWithFrame: NSMakeRect(0, y, width, 2)];
  [line setBoxType: NSBoxSeparator];
  [v addSubview: line];
  y += 2 + JIRowGap;

  _options = NBIMEEngineOptions(chosen);
  NSMutableSet *off = [NSMutableSet set];
  for (NSUInteger i = 0; i < [_options count]; i++)
    {
      NSDictionary *o = [_options objectAtIndex: i];
      id value = NBIMEEngineOptionValue(o);
      NSString *title = NBIMEEngineText([o objectForKey: @"Title"]);
      BOOL usable = _changingTo == nil && ![off containsObject: [o objectForKey: @"Requires"]];
      if ([[o objectForKey: @"Type"] isEqual: @"switch"])
	{
	  NSButton *b = [self _button: NSMakeRect(0, y, width, JISwitchHeight) type: NSSwitchButton
				title: title state: [value boolValue]
			       action: @selector(toggleOption:) in: v];
	  [b setTag: (NSInteger)i];
	  [b setEnabled: usable];
	  if (![value boolValue])
	    [off addObject: [o objectForKey: @"Key"]];
	  y += JILine + 4;
	}
      else
	{
	  NSArray *choices = [o objectForKey: @"Choices"];
	  NSMutableArray *titles = [NSMutableArray array];
	  for (NSDictionary *c in choices)
	    [titles addObject: NBIMEEngineText([c objectForKey: @"Title"])];
	  [v addSubview: JILabel(NSMakeRect(JIIndent, y + 3, 130, 20), title, nil)];
	  NSPopUpButton *p = [self _popup: NSMakeRect(JIIndent + 130, y, JIPopupWidth, JIButtonHeight)
				    items: titles
				 selected: [[choices valueForKey: @"Value"] indexOfObject: value]
				   action: @selector(chooseOption:) in: v];
	  [p setTag: (NSInteger)i];
	  [p setEnabled: usable];
	  y += JIButtonHeight + JIRowGap;
	}
    }

  /* The server. */
  NSString *state = _changingTo ? NBIMEString(@"starting...")
    : !NBIMETurnedOn() ? NBIMEString(@"not in use") : [self _stateOf: chosen];
  [v addSubview: JILabel(NSMakeRect(0, y + 3, width - JIButtonWidth - 8, 18),
			 [NSString stringWithFormat: @"%@: %@", NBIMEEngineName(chosen), state],
			 JISmallFont())];
  [[self _button: NSMakeRect(width - JIButtonWidth, y, JIButtonWidth, JIButtonHeight)
	    type: NSMomentaryPushInButton title: NBIMEString(@"Restart") state: NO
	  action: @selector(restartServers:) in: v]
    setEnabled: NBIMETurnedOn() && _changingTo == nil];
  y += JIButtonHeight;

  [v setFrameSize: NSMakeSize(width, y)];
  return v;
}

- (NSView *) _inputSection: (CGFloat)width
{
  NSDictionary *s = NBIMESettings();
  JIFlippedView *v = [[JIFlippedView alloc] initWithFrame: NSMakeRect(0, 0, width, 100)];
  CGFloat y = 0, x = JILabelWidth + 8;

  NSMutableArray *styles = [NSMutableArray array];
  for (NSInteger i = 0; i < NBIMEPunctuationCount; i++)
    [styles addObject: [NSString stringWithFormat: @"%@  %@",
				 NBIMEPunctuationComma(i), NBIMEPunctuationPeriod(i)]];
  [v addSubview: JIRowLabel(y, NBIMEString(@"Punctuation:"))];
  [self _popup: NSMakeRect(x, y, 120, JIButtonHeight) items: styles
      selected: [[s objectForKey: @"Punctuation"] integerValue]
	action: @selector(choosePunctuation:) in: v];
  y += JIButtonHeight + JIRowGap;

  [v addSubview: JIRowLabel(y, NBIMEString(@"Space:"))];
  [self _popup: NSMakeRect(x, y, 120, JIButtonHeight)
	 items: [NSArray arrayWithObjects: NBIMEString(@"Full width"), NBIMEString(@"Half width"), nil]
      selected: [[s objectForKey: @"FullWidthSpace"] boolValue] ? 0 : 1
	action: @selector(chooseSpace:) in: v];
  [v addSubview: JILabel(NSMakeRect(x + 128, y + 4, width - x - 128, 16),
			 NBIMEString(@"Shift+Space: the other"), JISmallFont())];
  y += JIButtonHeight + JIRowGap;

  [v addSubview: JIRowLabel(y, NBIMEString(@"Switch with:"))];
  NSMutableArray *names = [NSMutableArray array];
  for (NSString *k in NBIMEToggleKeys())
    [names addObject: NBIMEToggleKeyName(k)];
  NSUInteger sel = [NBIMEToggleKeys() indexOfObject: [s objectForKey: @"ToggleKey"]];
  [self _popup: NSMakeRect(x, y, 160, JIButtonHeight) items: names
      selected: sel == NSNotFound ? 0 : sel
	action: @selector(chooseToggleKey:) in: v];
  y += JIButtonHeight + JIRowGap;

  [v addSubview: JIRowLabel(y, NBIMEString(@"Keys:"))];
  NSMutableArray *looks = [NSMutableArray array];
  for (NSString *k in NBIMEKeyStyles())
    [looks addObject: NBIMEKeyStyleName(k)];
  sel = [NBIMEKeyStyles() indexOfObject: [s objectForKey: @"KeyStyle"]];
  [self _popup: NSMakeRect(x, y, 160, JIButtonHeight) items: looks
      selected: sel == NSNotFound ? 0 : sel
	action: @selector(chooseKeyStyle:) in: v];
  [self _button: NSMakeRect(x + 168, y, JIButtonWidth, JIButtonHeight)
	   type: NSMomentaryPushInButton title: NBIMEString(@"Show Keys...") state: NO
	 action: @selector(showKeys:) in: v];
  y += JIButtonHeight + JIRowGap + 4;

  [self _button: NSMakeRect(0, y, width, JISwitchHeight) type: NSSwitchButton
	  title: NBIMEString(@"Live conversion: kanji as you type")
	  state: [[s objectForKey: @"LiveConversion"] boolValue]
	 action: @selector(toggleLiveConversion:) in: v];
  y += JISwitchHeight;

  [self _button: NSMakeRect(0, y, width, JISwitchHeight) type: NSSwitchButton
	  title: NBIMEString(@"Start new apps in Japanese")
	  state: [[s objectForKey: @"StartInJapanese"] boolValue]
	 action: @selector(toggleStartInJapanese:) in: v];
  y += JISwitchHeight;

  [self _button: NSMakeRect(0, y, width, JISwitchHeight) type: NSSwitchButton
	  title: NBIMEString(@"Left Command alone: English, right Command alone: kana")
	  state: [[s objectForKey: @"CommandTap"] boolValue]
	 action: @selector(toggleCommandTap:) in: v];
  y += JISwitchHeight;

  [v setFrameSize: NSMakeSize(width, y)];
  return v;
}

- (NSView *) _dictSection: (CGFloat)width
{
  JIFlippedView *v = [[JIFlippedView alloc] initWithFrame: NSMakeRect(0, 0, width, 100)];
  [self _button: NSMakeRect(0, 0, width, JISwitchHeight) type: NSSwitchButton
	  title: NBIMEString(@"Learn from conversions")
	  state: [NBIMESetting(@"Learning") boolValue]
	 action: @selector(toggleLearning:) in: v];
  CGFloat y = JILine;
  y += add_note(v, JIIndent, y, width - JIIndent,
		NBIMEString(@"Candidates you choose come first the next time, in every app."));
  y += 8;
  [self _button: NSMakeRect(0, y, 130, JIButtonHeight) type: NSMomentaryPushInButton
	  title: NBIMEString(@"Word List...") state: NO action: @selector(showDictionary:) in: v];
  [self _button: NSMakeRect(140, y, 130, JIButtonHeight) type: NSMomentaryPushInButton
	  title: NBIMEString(@"Reset") state: NO action: @selector(resetLearning:) in: v];
  [v addSubview: JILabel(NSMakeRect(280, y + 4, width - 280, 16),
			 [NSString stringWithFormat: NBIMEString(@"Words: %lu"),
				   (unsigned long)[NBIMEUserDictEntries() count]],
			 JISmallFont())];
  y += JIButtonHeight;
  [v setFrameSize: NSMakeSize(width, y)];
  return v;
}

- (NSView *) _dockSection: (CGFloat)width
{
  JIFlippedView *v = [[JIFlippedView alloc] initWithFrame: NSMakeRect(0, 0, width, 100)];
  [self _button: NSMakeRect(0, 0, width, JISwitchHeight) type: NSSwitchButton
	  title: NBIMEString(@"Show Japanese Input in Dock") state: NBIMEDockExtraShown()
	 action: @selector(toggleDock:) in: v];
  CGFloat y = JILine;
  y += add_note(v, JIIndent, y, width - JIIndent,
		NBIMEString(@"Shows the mode as あ or A. Click it for a panel to switch."));
  [v setFrameSize: NSMakeSize(width, y)];
  return v;
}

/* The keys, for reference (not settable yet). */
- (NSView *) _keysSection: (CGFloat)width
{
  /* The keys every style has, what they are in code, and what they do; the
     style's Control keys for them go after them. */
  static const struct { const char *name; unichar keys[2]; BOOL shift; const char *does; } rows[] = {
    { "", { 0 }, NO, "Japanese input on / off" },	/* the toggle key, as set */
    { "Space", { 0 }, NO, "Convert, next candidate (twice: the list)" },
    { "↓", { NSDownArrowFunctionKey }, NO, "Next candidate" },
    { "Shift+Space, ↑", { NSUpArrowFunctionKey }, NO, "Previous candidate" },
    { "← →", { NSLeftArrowFunctionKey, NSRightArrowFunctionKey }, NO, "Move between segments" },
    { "Shift+← →", { NSLeftArrowFunctionKey, NSRightArrowFunctionKey }, YES,
      "Shrink or grow the segment" },
    { "1–9", { 0 }, NO, "Choose from the list" },
    { "Return", { '\r' }, NO, "Commit" },
    { "Esc", { 0x1b }, NO, "Back to the reading (Esc closes the list)" },
    { "BackSpace", { 0x7f }, NO, "Delete, or back to the reading" },
    { "F6", { NSF6FunctionKey }, NO, "Hiragana" },
    { "F7", { NSF7FunctionKey }, NO, "Katakana" },
    { "F8", { NSF8FunctionKey }, NO, "Half-width katakana" },
    { "F9", { NSF9FunctionKey }, NO, "Full-width letters (again: UPPER, Capital)" },
    { "F10", { NSF10FunctionKey }, NO, "Half-width letters (the same)" },
    { NULL }
  };
  NSString *style = NBIMESetting(@"KeyStyle");
  JIFlippedView *v = [[JIFlippedView alloc] initWithFrame: NSMakeRect(0, 0, width, 100)];
  CGFloat y = 0, kw = 190;
  [v addSubview: JILabel(NSMakeRect(0, y, width, 18), NBIMEKeyStyleName(style), nil)];
  y += 24;
  for (int i = 0; rows[i].name != NULL; i++)
    {
      NSMutableArray *names = [NSMutableArray array];
      [names addObject: rows[i].name[0] ? [NSString stringWithUTF8String: rows[i].name]
					: NBIMECurrentToggleKeyName()];
      for (int k = 0; k < 2 && rows[i].keys[k] != 0; k++)
	{
	  NSString *n = NBIMEControlKeysFor(style, rows[i].keys[k], rows[i].shift);
	  if (n != nil)
	    [names addObject: n];
	}
      [v addSubview: JILabel(NSMakeRect(0, y, kw, 17), [names componentsJoinedByString: @", "],
			     JISmallFont())];
      [v addSubview: JILabel(NSMakeRect(kw, y, width - kw, 17),
			     NBIMEString([NSString stringWithUTF8String: rows[i].does]), JISmallFont())];
      y += 17;
    }
  [v setFrameSize: NSMakeSize(width, y)];
  return v;
}

/* ------------------------------------------------------------------ */
/* Actions                                                             */

- (void) toggleTurnedOn: (id)sender
{
  if (!NBIMESetTurnedOn([sender state] == NSOnState))
    NSBeep();
  _shown = nil;			/* the switch as it is now */
  [self _reload];
}

- (void) chooseEngine: (id)sender
{
  NSString *engine = [_engines objectAtIndex: [sender tag]];
  if (_changingTo != nil || [_catalog isBusy])
    return;
  if ([engine isEqualToString: NBIMESetting(@"Engine")])
    {
      _shown = nil;		/* the click turned it off */
      [self _reload];
      return;
    }
  NSString *name = NBIMEEngineName(engine);
  _changingTo = engine;
  [self _reload];
  NBIMEChooseEngine(engine, ^(BOOL ok) {
      _changingTo = nil;
      _shown = nil;
      [self _reload];
      if (!ok)
	NSRunAlertPanel(NBIMEString(@"The Engine Did Not Start"),
			NBIMEString(@"%@ did not answer. The engine from before stays in use."),
			@"OK", nil, nil, name);
    });
}

- (void) _catalogChanged: (id)sender
{
  _shown = nil;
  [self _reload];
}

- (void) findEngines: (id)sender { [_catalog find]; }
- (void) stopCatalog: (id)sender { [_catalog cancel]; }

- (void) addEngine: (id)sender
{
  NSString *engine = [_offers objectAtIndex: [sender tag]];
  NSDictionary *info = [_catalog infoFor: engine];
  NSString *name = NBIMEEngineText([info objectForKey: @"Name"]);
  if (NSRunAlertPanel(NBIMEString(@"Add a Conversion Engine"),
		      NBIMEString(@"%@ is a download of %d MB, and takes about %d MB of memory while in use. License: %@. It is added only for you."),
		      NBIMEString(@"Add"), NBIMEString(@"Cancel"), nil, name,
		      (int)([_catalog sizeOf: engine] / 1000000 + 1),
		      [[info objectForKey: @"Memory"] intValue],
		      NBIMEEngineText([info objectForKey: @"License"])) == NSAlertDefaultReturn)
    [_catalog add: engine];
}

- (void) updateEngine: (id)sender
{
  [_catalog add: [_engines objectAtIndex: [sender tag]]];
}

- (void) removeEngine: (id)sender
{
  NSString *engine = [_engines objectAtIndex: [sender tag]];
  if (NSRunAlertPanel(NBIMEString(@"Remove the Conversion Engine?"),
		      NBIMEString(@"%@ is removed from this computer for you. What was learned and your own words stay."),
		      NBIMEString(@"Remove"), NBIMEString(@"Cancel"), nil,
		      NBIMEEngineName(engine)) == NSAlertDefaultReturn)
    [_catalog remove: engine];
}

- (void) toggleOption: (id)sender
{
  NBIMESetEngineOption(NBIMESetting(@"Engine"), [_options objectAtIndex: [sender tag]],
		       [NSNumber numberWithBool: [sender state] == NSOnState]);
  [self _reload];
}

- (void) chooseOption: (id)sender
{
  NSDictionary *o = [_options objectAtIndex: [sender tag]];
  NSString *value = [[[o objectForKey: @"Choices"] objectAtIndex: [sender indexOfSelectedItem]]
		      objectForKey: @"Value"];
  if (![value isEqual: NBIMEEngineOptionValue(o)])
    NBIMESetEngineOption(NBIMESetting(@"Engine"), o, value);
  [self _reload];
}

- (void) choosePunctuation: (id)sender
{
  NBIMESetSetting(@"Punctuation", [NSNumber numberWithInteger: [sender indexOfSelectedItem]]);
}

- (void) chooseSpace: (id)sender
{
  NBIMESetSetting(@"FullWidthSpace", [NSNumber numberWithBool: [sender indexOfSelectedItem] == 0]);
}

- (void) toggleLiveConversion: (id)sender
{
  NBIMESetSetting(@"LiveConversion", [NSNumber numberWithBool: [sender state] == NSOnState]);
}

- (void) toggleStartInJapanese: (id)sender
{
  NBIMESetSetting(@"StartInJapanese", [NSNumber numberWithBool: [sender state] == NSOnState]);
}

- (void) chooseToggleKey: (id)sender
{
  NBIMESetSetting(@"ToggleKey",
		  [NBIMEToggleKeys() objectAtIndex: [sender indexOfSelectedItem]]);
  [self _keysChanged];
}

- (void) chooseKeyStyle: (id)sender
{
  NBIMESetSetting(@"KeyStyle",
		  [NBIMEKeyStyles() objectAtIndex: [sender indexOfSelectedItem]]);
  [self _keysChanged];
}

/* The keys window shows them: made again, in its place, if it is open. */
- (void) _keysChanged
{
  if (_keysPanel == nil)
    return;
  BOOL open = [_keysPanel isVisible];
  NSRect f = [_keysPanel frame];
  [_keysPanel close];
  _keysPanel = nil;
  if (open)
    {
      [self showKeys: nil];
      [_keysPanel setFrameTopLeftPoint: NSMakePoint(NSMinX(f), NSMaxY(f))];
    }
}

- (void) toggleCommandTap: (id)sender
{
  NBIMESetSetting(@"CommandTap", [NSNumber numberWithBool: [sender state] == NSOnState]);
}

- (void) toggleLearning: (id)sender
{
  NBIMESetSetting(@"Learning", [NSNumber numberWithBool: [sender state] == NSOnState]);
}

- (void) resetLearning: (id)sender
{
  if (NSRunAlertPanel(NBIMEString(@"Reset Learning?"),
		      NBIMEString(@"Every choice remembered so far is forgotten. Your own words stay."),
		      NBIMEString(@"Reset"), NBIMEString(@"Cancel"), nil) != NSAlertDefaultReturn)
    return;
  NBIMEResetLearning();
}

/* ---- the user dictionary window ---- */

- (void) _saveDictionary
{
  NBIMESetUserDictEntries(_dictEntries);
  [_dictTable reloadData];
  _shown = nil;			/* the count in the main window */
  [self _reload];
}

- (NSInteger) numberOfRowsInTableView: (NSTableView *)t
{
  return t == _appsTable ? [_apps count] : [_dictEntries count];
}

- (id) tableView: (NSTableView *)t objectValueForTableColumn: (NSTableColumn *)c row: (NSInteger)row
{
  if (t == _appsTable)
    return [_apps objectAtIndex: row];
  return [[_dictEntries objectAtIndex: row] objectForKey: [c identifier]];
}

- (void) addWord: (id)sender
{
  NSString *reading = [[_dictReading stringValue] stringByTrimmingCharactersInSet:
			 [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  NSString *word = [[_dictWord stringValue] stringByTrimmingCharactersInSet:
		      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([reading length] == 0 || [word length] == 0)
    {
      NSBeep();
      return;
    }
  NSDictionary *e = [NSDictionary dictionaryWithObjectsAndKeys:
				    reading, @"Reading", word, @"Word",
				  [_dictKind titleOfSelectedItem], @"Kind", nil];
  /* The same reading and word again: the new kind replaces it. */
  for (NSUInteger i = 0; i < [_dictEntries count]; i++)
    {
      NSDictionary *o = [_dictEntries objectAtIndex: i];
      if ([[o objectForKey: @"Reading"] isEqual: reading]
	  && [[o objectForKey: @"Word"] isEqual: word])
	{
	  [_dictEntries removeObjectAtIndex: i];
	  break;
	}
    }
  [_dictEntries addObject: e];
  [_dictReading setStringValue: @""];
  [_dictWord setStringValue: @""];
  [_dictPanel makeFirstResponder: _dictReading];
  [self _saveDictionary];
}

- (void) removeWord: (id)sender
{
  NSInteger row = [_dictTable selectedRow];
  if (row < 0 || row >= (NSInteger)[_dictEntries count])
    {
      NSBeep();
      return;
    }
  [_dictEntries removeObjectAtIndex: row];
  [self _saveDictionary];
}

- (void) showDictionary: (id)sender
{
  _dictEntries = [NSMutableArray arrayWithArray: NBIMEUserDictEntries()];
  if (_dictPanel == nil)
    {
      CGFloat w = 460, h = 360, m = 16;
      JIFlippedView *v = [[JIFlippedView alloc] initWithFrame: NSMakeRect(0, 0, w, h)];
      NSScrollView *sv = [[NSScrollView alloc]
			   initWithFrame: NSMakeRect(m, m, w - 2 * m, h - 2 * m - 70)];
      [sv setHasVerticalScroller: YES];
      [sv setBorderType: NSBezelBorder];
      _dictTable = [[NSTableView alloc] initWithFrame: [[sv contentView] bounds]];
      NSArray *ids = [NSArray arrayWithObjects: @"Reading", @"Word", @"Kind", nil];
      NSArray *titles = [NSArray arrayWithObjects: NBIMEString(@"Reading"), NBIMEString(@"Word"), NBIMEString(@"Kind"), nil];
      CGFloat widths[] = { 160, 170, 70 };
      for (NSUInteger i = 0; i < 3; i++)
	{
	  NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier: [ids objectAtIndex: i]];
	  [[c headerCell] setStringValue: [titles objectAtIndex: i]];
	  [c setWidth: widths[i]];
	  [c setEditable: NO];
	  [_dictTable addTableColumn: c];
	}
      [_dictTable setDataSource: (id)self];
      [_dictTable setAllowsEmptySelection: YES];
      [sv setDocumentView: _dictTable];
      [v addSubview: sv];

      CGFloat y = h - m - 58;
      [v addSubview: JILabel(NSMakeRect(m, y + 4, 40, 16), NBIMEString(@"Reading"), JISmallFont())];
      _dictReading = [[NSTextField alloc] initWithFrame: NSMakeRect(m + 40, y, 140, 22)];
      [v addSubview: _dictReading];
      [v addSubview: JILabel(NSMakeRect(m + 190, y + 4, 40, 16), NBIMEString(@"Word"), JISmallFont())];
      _dictWord = [[NSTextField alloc] initWithFrame: NSMakeRect(m + 230, y, 130, 22)];
      [_dictWord setTarget: self];
      [_dictWord setAction: @selector(addWord:)];
      [v addSubview: _dictWord];
      _dictKind = [self _popup: NSMakeRect(m + 368, y, w - 2 * m - 368, 22)
			 items: NBIMEUserDictKinds() selected: 0 action: NULL in: v];
      y += 32;
      [self _button: NSMakeRect(w - m - 100, y, 100, JIButtonHeight)
	      type: NSMomentaryPushInButton title: NBIMEString(@"Add") state: NO
	    action: @selector(addWord:) in: v];
      [self _button: NSMakeRect(w - m - 210, y, 100, JIButtonHeight)
	      type: NSMomentaryPushInButton title: NBIMEString(@"Remove") state: NO
	    action: @selector(removeWord:) in: v];
      [v addSubview: JILabel(NSMakeRect(m, y + 4, w - 2 * m - 220, 16),
			     NBIMEString(@"Type the reading in hiragana."), JISmallFont())];

      _dictPanel = [[NSPanel alloc] initWithContentRect: NSMakeRect(0, 0, w, h)
					      styleMask: NSTitledWindowMask | NSClosableWindowMask
								 | NSUtilityWindowMask
						backing: NSBackingStoreBuffered defer: NO];
      [_dictPanel setTitle: NBIMEString(@"Word List")];
      [_dictPanel setReleasedWhenClosed: NO];
      [_dictPanel setContentView: v];
      NSRect f = [_window frame];
      [_dictPanel setFrameTopLeftPoint: NSMakePoint(NSMaxX(f) + 8, NSMaxY(f))];
    }
  [_dictTable reloadData];
  [_dictPanel makeKeyAndOrderFront: self];
  [_dictPanel makeFirstResponder: _dictReading];
}

/* ---- the excluded apps window ---- */

- (void) _saveApps
{
  NBIMESetSetting(@"ExcludedApps", [NSArray arrayWithArray: _apps]);
  [_appsTable reloadData];
}

- (void) _addApp: (NSString *)name
{
  name = [name stringByTrimmingCharactersInSet:
		 [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([name length] == 0 || [_apps containsObject: name])
    {
      NSBeep();
      return;
    }
  [_apps addObject: name];
  [self _saveApps];
}

- (void) addApp: (id)sender
{
  [self _addApp: [_appName stringValue]];
  [_appName setStringValue: @""];
}

/* An app from the file system: its process name is its executable's. */
- (void) chooseApp: (id)sender
{
  NSOpenPanel *op = [NSOpenPanel openPanel];
  [op setCanChooseDirectories: NO];
  [op setAllowsMultipleSelection: NO];
  [op setTreatsFilePackagesAsDirectories: NO];
  [op setDirectory: @"/System/Applications"];
  if ([op runModalForTypes: [NSArray arrayWithObject: @"app"]] != NSOKButton)
    return;
  NSBundle *b = [NSBundle bundleWithPath: [op filename]];
  NSString *name = [[b infoDictionary] objectForKey: @"NSExecutable"];
  if (name == nil)
    name = [[[b executablePath] lastPathComponent] stringByDeletingPathExtension];
  if (name == nil)
    name = [[[op filename] lastPathComponent] stringByDeletingPathExtension];
  [self _addApp: name];
}

- (void) removeApp: (id)sender
{
  NSInteger row = [_appsTable selectedRow];
  if (row < 0 || row >= (NSInteger)[_apps count])
    {
      NSBeep();
      return;
    }
  [_apps removeObjectAtIndex: row];
  [self _saveApps];
}

- (void) defaultApps: (id)sender
{
  _apps = [NSMutableArray arrayWithArray: NBIMEDefaultExcludedApps()];
  [self _saveApps];
}

- (void) showApps: (id)sender
{
  _apps = [NSMutableArray arrayWithArray: NBIMESetting(@"ExcludedApps")];
  if (_appsPanel == nil)
    {
      CGFloat w = 400, h = 330, m = 16;
      JIFlippedView *v = [[JIFlippedView alloc] initWithFrame: NSMakeRect(0, 0, w, h)];
      CGFloat y = m;
      y += add_note(v, m, y, w - 2 * m,
		    NBIMEString(@"Japanese input stays out of the apps listed here."));
      y += add_note(v, m, y, w - 2 * m,
		    NBIMEString(@"Names are process names. Apps follow when they next start."));
      y += 6;
      NSScrollView *sv = [[NSScrollView alloc]
			   initWithFrame: NSMakeRect(m, y, w - 2 * m, h - y - m - 70)];
      [sv setHasVerticalScroller: YES];
      [sv setBorderType: NSBezelBorder];
      _appsTable = [[NSTableView alloc] initWithFrame: [[sv contentView] bounds]];
      NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier: @"App"];
      [[c headerCell] setStringValue: NBIMEString(@"App")];
      [c setWidth: w - 2 * m - 20];
      [c setEditable: NO];
      [_appsTable addTableColumn: c];
      [_appsTable setDataSource: (id)self];
      [sv setDocumentView: _appsTable];
      [v addSubview: sv];

      y = h - m - 58;
      _appName = [[NSTextField alloc] initWithFrame: NSMakeRect(m, y, w - 2 * m - 110, 22)];
      [_appName setTarget: self];
      [_appName setAction: @selector(addApp:)];
      [v addSubview: _appName];
      [self _button: NSMakeRect(w - m - 100, y, 100, JIButtonHeight)
	      type: NSMomentaryPushInButton title: NBIMEString(@"Add") state: NO
	    action: @selector(addApp:) in: v];
      y += 32;
      [self _button: NSMakeRect(m, y, 120, JIButtonHeight)
	      type: NSMomentaryPushInButton title: NBIMEString(@"Choose App...") state: NO
	    action: @selector(chooseApp:) in: v];
      [self _button: NSMakeRect(m + 128, y, 120, JIButtonHeight)
	      type: NSMomentaryPushInButton title: NBIMEString(@"Restore Defaults") state: NO
	    action: @selector(defaultApps:) in: v];
      [self _button: NSMakeRect(w - m - 100, y, 100, JIButtonHeight)
	      type: NSMomentaryPushInButton title: NBIMEString(@"Remove") state: NO
	    action: @selector(removeApp:) in: v];

      _appsPanel = [[NSPanel alloc] initWithContentRect: NSMakeRect(0, 0, w, h)
					      styleMask: NSTitledWindowMask | NSClosableWindowMask
								 | NSUtilityWindowMask
						backing: NSBackingStoreBuffered defer: NO];
      [_appsPanel setTitle: NBIMEString(@"Apps Without Japanese Input")];
      [_appsPanel setReleasedWhenClosed: NO];
      [_appsPanel setContentView: v];
      NSRect f = [_window frame];
      [_appsPanel setFrameTopLeftPoint: NSMakePoint(NSMaxX(f) + 8, NSMaxY(f) - 40)];
    }
  [_appsTable reloadData];
  [_appsPanel makeKeyAndOrderFront: self];
}

- (void) toggleDock: (id)sender
{
  NBIMESetDockExtraShown([sender state] == NSOnState);
}

- (void) restartServers: (id)sender
{
  NBIMERunStartScript(@"restart");
}

/* The keys, in a window of their own beside the settings. */
- (void) showKeys: (id)sender
{
  if (_keysPanel == nil)
    {
      CGFloat width = 470;
      NSView *keys = [self _keysSection: width];
      NSSize size = NSMakeSize(width + 2 * JIMargin,
			       NSHeight([keys frame]) + JITopMargin + JIBottomMargin);
      JIFlippedView *v = [[JIFlippedView alloc]
			   initWithFrame: NSMakeRect(0, 0, size.width, size.height)];
      [keys setFrameOrigin: NSMakePoint(JIMargin, JITopMargin)];
      [v addSubview: keys];
      _keysPanel = [[NSPanel alloc] initWithContentRect: NSMakeRect(0, 0, size.width, size.height)
					      styleMask: NSTitledWindowMask | NSClosableWindowMask
								 | NSUtilityWindowMask
						backing: NSBackingStoreBuffered
						  defer: NO];
      [_keysPanel setTitle: NBIMEString(@"Keys")];
      [_keysPanel setReleasedWhenClosed: NO];
      [_keysPanel setContentView: v];
      NSRect f = [_window frame];
      [_keysPanel setFrameTopLeftPoint: NSMakePoint(NSMaxX(f) + 8, NSMaxY(f))];
    }
  [_keysPanel makeKeyAndOrderFront: self];
}

@end
