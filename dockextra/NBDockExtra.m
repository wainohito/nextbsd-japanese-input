/* JapaneseInput.dockextra: NBInputMethod's tile in the Dock (or its item
   in the menu bar). Shows the mode of the app in front ("あ" Japanese,
   "A" direct; dimmed when that app has no Japanese input). A click opens
   a panel, like the Sound extra's, with the mode, live conversion, the
   engine and the settings app, and the server only when it has stopped; a right click (and the menu bar)
   gives the same as a menu.

   It runs inside the Dock. The apps tell it their state through
   distributed notifications (NBInputManager.h); it asks them back the
   same way, and talks to the engine servers over their sockets
   (PROTOCOL.md). The Dock's extra API is apps-dock's DockExtra.h; the
   few declarations used are repeated here. */
#import <AppKit/AppKit.h>
#import "NBIMEShared.h"

@protocol DockExtraHost <NSObject>
- (void) dockExtraNeedsDisplay: (id)extra;
- (void) dockExtraAvailabilityDidChange: (id)extra;
- (NSRect) dockExtra: (id)extra panelFrameForSize: (NSSize)size;
@optional
- (NSMenuItem *) dockExtraSettingsItemWithTitle: (NSString *)title
				   applications: (NSArray *)names;
@end

/* The panel's layout, in the sizes the theme draws controls at
   (nextbsd-theme AppearanceMetrics.h), as the Dock's Sound panel. */
#define PXMargin 24.0		/* METRICS_CONTENT_SIDE_MARGIN */
#define PXTopMargin 15.0	/* METRICS_CONTENT_TOP_MARGIN */
#define PXBottomMargin 20.0	/* METRICS_CONTENT_BOTTOM_MARGIN */
#define PXLabelGap 6.0
#define PXStackGap 16.0		/* METRICS_SPACE_16 */
#define PXRowHeight 22.0	/* METRICS_TEXT_INPUT_FIELD_HEIGHT */
#define PXCheckHeight 18.0	/* METRICS_RADIO_BUTTON_SIZE */
#define PXCheckLine 22.0	/* METRICS_RADIO_BUTTON_LINE_SPACING + room */
#define PXContentWidth 236.0
#define PXButtonWidth 80.0

@interface NBFlippedView : NSView
@end
@implementation NBFlippedView
- (BOOL) isFlipped { return YES; }
@end

@interface NBDockExtra : NSObject
@end

@implementation NBDockExtra
{
  id _host;
  BOOL _turnedOn;	/* Japanese input is on for this user */
  BOOL _haveClient;	/* the app in front has Japanese input */
  BOOL _enabled;
  int _pid;
  NSString *_app;

  NSPanel *_panel;
  NSArray *_engines;	/* the panel's popup, in order */
  NSString *_changingTo;	/* its server is starting */
  NSString *_failed;	/* its server didn't start */
}

- (id) initWithDockHost: (id)host
{
  if ((self = [super init]) != nil)
    {
      _host = host;
      NSDistributedNotificationCenter *dnc = [NSDistributedNotificationCenter defaultCenter];
      [dnc addObserver: self selector: @selector(_state:)
		  name: NBIMEStateNotification object: nil];
      [dnc addObserver: self selector: @selector(_settingsChanged:)
		  name: NBIMESettingsChanged object: nil];
      /* Whoever is in front, tell us. */
      [dnc postNotificationName: NBIMEQueryRequest object: nil userInfo: nil
	     deliverImmediately: YES];
      /* The Dock starts at login: start the engine servers with it (the
	 script leaves running ones alone), for those who use it. */
      _turnedOn = NBIMETurnedOn();
      if (_turnedOn)
	NBIMERunStartScript(nil);
    }
  return self;
}

- (void) dockExtraWillUnload
{
  [[NSDistributedNotificationCenter defaultCenter] removeObserver: self];
  [_panel close];
}

- (void) dealloc
{
  [[NSDistributedNotificationCenter defaultCenter] removeObserver: self];
}

- (void) _state: (NSNotification *)n
{
  NSDictionary *info = [n userInfo];
  int pid = [[info objectForKey: @"Pid"] intValue];
  if ([[info objectForKey: @"Active"] boolValue])
    {
      _haveClient = YES;
      _pid = pid;
      _enabled = [[info objectForKey: @"Enabled"] boolValue];
      _app = [[info objectForKey: @"App"] copy];
    }
  else if (pid == _pid)
    {
      /* The app went to the back; whatever comes in front says so if it
	 has Japanese input (the two may arrive in either order). Not
	 while our own panel has taken the focus from it. */
      if ([_panel isVisible])
	return;
      _haveClient = NO;
    }
  else
    return;
  [_host dockExtraNeedsDisplay: self];
  [self _updatePanel];
}

- (void) _settingsChanged: (NSNotification *)n
{
  NSDictionary *info = [n userInfo];
  if ([[info objectForKey: @"Key"] isEqual: NBIMETurnedOnKey])
    {
      _turnedOn = [[info objectForKey: @"Value"] boolValue];
      if (!_turnedOn)
	{
	  _haveClient = NO;
	  [_panel orderOut: self];
	}
      [_host dockExtraAvailabilityDidChange: self];
    }
  [_host dockExtraNeedsDisplay: self];
  [self _updatePanel];
}

- (NSString *) _engine
{
  return NBIMESetting(@"Engine");
}

/* ------------------------------------------------------------------ */
/* The tile                                                            */

- (BOOL) isAvailable
{
  return _turnedOn && NBIMEEnginesInstalled();
}

- (NSString *) _glyph
{
  return (_haveClient && _enabled) ? @"あ" : @"A";
}

static NSRect
plate_rect(NSRect cell)
{
  CGFloat inset = floor(NSWidth(cell) * 0.08);
  return NSInsetRect(cell, inset, inset);
}

/* The Dock extras' common look (DockExtraDrawPlate): a dark rounded
   plate, the glyph on it in white, dimmed when not in use. */
- (void) drawInRect: (NSRect)rect
{
  NSRect plate = plate_rect(rect);
  CGFloat radius = floor(NSWidth(plate) * 0.2);
  NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect: plate
						       xRadius: radius yRadius: radius];
  [[NSColor colorWithCalibratedWhite: 0.13 alpha: 0.86] set];
  [path fill];
  [[NSColor colorWithCalibratedWhite: 1.0 alpha: 0.16] set];
  [path setLineWidth: 1.0];
  [path stroke];

  NSString *text = [self _glyph];
  NSDictionary *a = [NSDictionary dictionaryWithObjectsAndKeys:
    [NSFont boldSystemFontOfSize: floor(NSHeight(plate) * 0.5)], NSFontAttributeName,
    [NSColor colorWithCalibratedWhite: 1.0 alpha: _haveClient ? 0.95 : 0.38],
    NSForegroundColorAttributeName, nil];
  NSSize ts = [text sizeWithAttributes: a];
  [text drawAtPoint: NSMakePoint(floor(NSMidX(plate) - ts.width / 2),
				 floor(NSMidY(plate) - ts.height / 2))
     withAttributes: a];
}

/* In the menu bar: the glyph as a title, in the bar's font. */
- (NSString *) statusItemTitle
{
  return [self _glyph];
}

- (NSString *) _engineTitle
{
  return NBIMEEngineName([self _engine]);
}

- (NSString *) _modeTitle
{
  return !_haveClient ? NBIMEString(@"not in this app")
       : _enabled ? NBIMEString(@"Hiragana") : NBIMEString(@"Direct input");
}

- (NSString *) toolTip
{
  return [NSString stringWithFormat: NBIMEString(@"Japanese Input: %@ (%@)"),
		   [self _modeTitle], [self _engineTitle]];
}

/* ------------------------------------------------------------------ */
/* The panel                                                           */

static NSTextField *
label(NSRect frame, NSString *text, NSFont *font)
{
  NSTextField *l = [[NSTextField alloc] initWithFrame: frame];
  [l setStringValue: text];
  [l setEditable: NO];
  [l setSelectable: NO];
  [l setBezeled: NO];
  [l setBordered: NO];
  [l setDrawsBackground: NO];
  if (font != nil)
    [l setFont: font];
  return l;
}

- (NSButton *) _button: (NSRect)frame type: (NSButtonType)type title: (NSString *)title
		action: (SEL)action in: (NSView *)view
{
  NSButton *b = [[NSButton alloc] initWithFrame: frame];
  [b setButtonType: type];
  [b setTitle: title];
  [b setTarget: self];
  [b setAction: action];
  if (type == NSMomentaryPushInButton)
    [b setBezelStyle: NSRoundedBezelStyle];
  [view addSubview: b];
  return b;
}

/* The settings app's "Open ..." item from the Dock: it finds and opens
   the app (nil when it isn't installed). */
- (NSMenuItem *) _settingsItem
{
  if (![_host respondsToSelector: @selector(dockExtraSettingsItemWithTitle:applications:)])
    return nil;
  return [_host dockExtraSettingsItemWithTitle: NBIMEString(@"Open Japanese Input Settings...")
				  applications: [NSArray arrayWithObject: @"JapaneseInput"]];
}

/* "ひらがな" with the toggle key, as set. */
static NSString *
japanese_title(NSString *sep)
{
  NSString *key = NBIMECurrentToggleKeyName();
  if ([NBIMESetting(@"ToggleKey") isEqual: @"none"])
    return NBIMEString(@"Hiragana");
  return [NSString stringWithFormat: NBIMEString(@"Hiragana%@"), [NSString stringWithFormat: sep, key]];
}

/* What the panel has now: the same height for any number of engines. */
- (NSView *) _panelView
{
  NSFont *small = [NSFont systemFontOfSize: [NSFont smallSystemFontSize]];
  NBFlippedView *v = [[NBFlippedView alloc] initWithFrame: NSMakeRect(0, 0, 100, 100)];
  CGFloat w = PXContentWidth, x = PXMargin, y = PXTopMargin;
  NSButton *b;

  [v addSubview: label(NSMakeRect(x, y, w, PXRowHeight),
		       _haveClient ? [NSString stringWithFormat: NBIMEString(@"Mode (%@)"), _app]
				   : NBIMEString(@"Mode (not in this app)"), nil)];
  y += PXRowHeight + PXLabelGap;
  b = [self _button: NSMakeRect(x, y, w, PXCheckHeight) type: NSRadioButton
	      title: japanese_title(@"   %@") action: @selector(chooseJapanese:) in: v];
  [b setEnabled: _haveClient];
  [b setState: (_haveClient && _enabled) ? NSOnState : NSOffState];
  y += PXCheckLine;
  b = [self _button: NSMakeRect(x, y, w, PXCheckHeight) type: NSRadioButton
	      title: NBIMEString(@"Direct input") action: @selector(chooseDirect:) in: v];
  [b setEnabled: _haveClient];
  [b setState: (_haveClient && !_enabled) ? NSOnState : NSOffState];
  y += PXCheckHeight + PXStackGap;

  b = [self _button: NSMakeRect(x, y, w, PXCheckHeight) type: NSSwitchButton
	      title: NBIMEString(@"Live conversion") action: @selector(toggleLive:) in: v];
  [b setState: [NBIMESetting(@"LiveConversion") boolValue] ? NSOnState : NSOffState];
  y += PXCheckHeight + PXStackGap;

  [v addSubview: label(NSMakeRect(x, y, w, PXRowHeight), NBIMEString(@"Conversion Engine"), nil)];
  y += PXRowHeight + PXLabelGap;
  NSString *engine = _changingTo ? _changingTo : [self _engine];
  _engines = NBIMEEngines();
  NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame: NSMakeRect(x, y, w, PXRowHeight)
						   pullsDown: NO];
  for (NSString *e in _engines)
    [popup addItemWithTitle: NBIMEEngineName(e)];
  NSUInteger at = [_engines indexOfObject: engine];
  if (at != NSNotFound)
    [popup selectItemAtIndex: (NSInteger)at];
  [popup setTarget: self];
  [popup setAction: @selector(chooseEngine:)];
  [popup setEnabled: _changingTo == nil];
  [v addSubview: popup];
  y += PXRowHeight;

  /* The server, when there is something to say. */
  NSString *name = NBIMEEngineName(engine), *state = nil;
  BOOL stopped = NO;
  if (_changingTo != nil)
    state = [NSString stringWithFormat: NBIMEString(@"%@: starting..."), name];
  else if (_failed != nil)
    state = [NSString stringWithFormat: NBIMEString(@"%@ did not start"), NBIMEEngineName(_failed)];
  else if ((stopped = ![self _serverUp]))
    state = [NSString stringWithFormat: NBIMEString(@"%@: stopped"), name];
  if (state != nil)
    {
      y += PXLabelGap;
      [v addSubview: label(NSMakeRect(x, y + 3, w - (stopped ? PXButtonWidth + 8 : 0), PXRowHeight - 4),
			   state, small)];
      if (stopped)
	[self _button: NSMakeRect(x + w - PXButtonWidth, y, PXButtonWidth, PXRowHeight)
		 type: NSMomentaryPushInButton title: NBIMEString(@"Start")
	       action: @selector(startServer:) in: v];
      y += PXRowHeight;
    }

  if ([self _settingsItem] != nil)
    {
      y += PXStackGap;
      [self _button: NSMakeRect(x, y, w, PXRowHeight)
	       type: NSMomentaryPushInButton title: NBIMEString(@"Open Japanese Input Settings...")
	     action: @selector(openSettings:) in: v];
      y += PXRowHeight;
    }
  y += PXBottomMargin;
  [v setFrameSize: NSMakeSize(PXContentWidth + 2 * PXMargin, y)];
  return v;
}

- (BOOL) _serverUp
{
  return NBIMEEngineRequest([self _engine], @"PING") != nil;
}

/* Puts the panel's view in, at the place the Dock gives a panel its size. */
- (void) _fillPanel
{
  NSView *v = [self _panelView];
  NSSize size = [v frame].size;
  if (_panel == nil)
    {
      _panel = [[NSPanel alloc] initWithContentRect: NSMakeRect(0, 0, size.width, size.height)
					  styleMask: NSTitledWindowMask | NSClosableWindowMask
						     | NSUtilityWindowMask
					    backing: NSBackingStoreBuffered
					      defer: NO];
      [_panel setTitle: NBIMEString(@"Japanese Input")];
      [_panel setReleasedWhenClosed: NO];
      [_panel setHidesOnDeactivate: YES];
      [_panel setFloatingPanel: YES];
    }
  NSSize framed = [_panel frameRectForContentRect: NSMakeRect(0, 0, size.width, size.height)].size;
  BOOL sized = NSEqualSizes(framed, [_panel frame].size);
  [_panel setContentView: v];
  if (!sized || ![_panel isVisible])
    [_panel setFrame: [_host dockExtra: self panelFrameForSize: framed]
	     display: [_panel isVisible]];
  [v setNeedsDisplay: YES];
}

- (void) _updatePanel
{
  if ([_panel isVisible])
    [self _fillPanel];
}

- (void) _showPanel
{
  if ([_panel isVisible])
    {
      [_panel orderOut: self];
      return;
    }
  _failed = nil;
  [self _fillPanel];
  [_panel orderFront: self];
  [NSApp activateIgnoringOtherApps: YES];
  [_panel makeKeyAndOrderFront: self];
}

/* ------------------------------------------------------------------ */
/* The menu (right click, menu bar)                                    */

/* The theme's check mark is dark and vanishes on its own dark menus: a
   check drawn in the menu text colour instead. */
static NSImage *
check_image(void)
{
  static NSImage *image;
  if (image == nil)
    {
      image = [[NSImage alloc] initWithSize: NSMakeSize(12, 12)];
      [image lockFocus];
      NSBezierPath *p = [NSBezierPath bezierPath];
      [p moveToPoint: NSMakePoint(1.5, 6)];
      [p lineToPoint: NSMakePoint(4.5, 2.5)];
      [p lineToPoint: NSMakePoint(10.5, 10)];
      [p setLineWidth: 2];
      [p setLineCapStyle: NSRoundLineCapStyle];
      [p setLineJoinStyle: NSRoundLineJoinStyle];
      [[NSColor controlTextColor] set];
      [p stroke];
      [image unlockFocus];
    }
  return image;
}

- (NSMenuItem *) _add: (NSMenu *)menu title: (NSString *)title action: (SEL)action
{
  NSMenuItem *item = (NSMenuItem *)[menu addItemWithTitle: title action: action
					     keyEquivalent: @""];
  [item setOnStateImage: check_image()];
  [item setTarget: self];
  [item setEnabled: action != NULL];
  return item;
}

- (NSMenu *) menuForEvent: (NSEvent *)event
{
  if (event != nil && [event type] == NSLeftMouseDown)
    {
      [self _showPanel];
      return nil;
    }

  NSMenu *menu = [[NSMenu alloc] initWithTitle: NBIMEString(@"Japanese Input")];
  [menu setAutoenablesItems: NO];
  NSMenuItem *item;

  /* Mode, for the app in front. */
  item = [self _add: menu title: japanese_title(@"  (%@)")
	     action: _haveClient ? @selector(chooseJapanese:) : NULL];
  [item setState: (_haveClient && _enabled) ? NSOnState : NSOffState];
  item = [self _add: menu title: NBIMEString(@"Direct input")
	     action: _haveClient ? @selector(chooseDirect:) : NULL];
  [item setState: (_haveClient && !_enabled) ? NSOnState : NSOffState];
  if (!_haveClient)
    [self _add: menu title: NBIMEString(@"(No Japanese input in this app)") action: NULL];

  /* Engine. */
  [menu addItem: [NSMenuItem separatorItem]];
  NSString *engine = _changingTo ? _changingTo : [self _engine];
  for (NSString *e in NBIMEEngines())
    {
      item = [self _add: menu title: NBIMEEngineName(e)
		 action: _changingTo == nil ? @selector(chooseEngine:) : NULL];
      [item setRepresentedObject: e];
      [item setState: [e isEqualToString: engine] ? NSOnState : NSOffState];
    }
  if (_changingTo == nil && ![self _serverUp])
    [self _add: menu title: [NSString stringWithFormat: NBIMEString(@"Start %@"), NBIMEEngineName(engine)]
	action: @selector(startServer:)];

  [menu addItem: [NSMenuItem separatorItem]];
  item = [self _add: menu title: NBIMEString(@"Live conversion") action: @selector(toggleLive:)];
  [item setState: [NBIMESetting(@"LiveConversion") boolValue] ? NSOnState : NSOffState];

  item = [self _settingsItem];
  if (item != nil)
    {
      [menu addItem: [NSMenuItem separatorItem]];
      [menu addItem: item];
    }
  return menu;
}

/* ------------------------------------------------------------------ */
/* Actions (from the panel and the menu)                               */

- (void) _setMode: (BOOL)on
{
  NSDictionary *info = [NSDictionary dictionaryWithObjectsAndKeys:
    [NSNumber numberWithBool: on], @"Enabled",
    [NSNumber numberWithInt: _pid], @"Pid", nil];
  [[NSDistributedNotificationCenter defaultCenter]
    postNotificationName: NBIMESetEnabledRequest object: nil userInfo: info
      deliverImmediately: YES];
  /* Shown now; the app's own notification confirms it. */
  _enabled = on;
  [_host dockExtraNeedsDisplay: self];
  [self _updatePanel];
}

- (void) chooseJapanese: (id)sender { [self _setMode: YES]; }
- (void) chooseDirect: (id)sender { [self _setMode: NO]; }

/* From the menu (the item has the engine) or the panel's popup. */
- (void) chooseEngine: (id)sender
{
  NSString *engine = [sender isKindOfClass: [NSPopUpButton class]]
    ? [_engines objectAtIndex: [sender indexOfSelectedItem]] : [sender representedObject];
  if (_changingTo != nil || [engine isEqualToString: [self _engine]])
    return;
  _failed = nil;
  _changingTo = engine;
  [self _updatePanel];
  NBIMEChooseEngine(engine, ^(BOOL ok) {
      _changingTo = nil;
      _failed = ok ? nil : engine;
      [_host dockExtraNeedsDisplay: self];
      [self _updatePanel];
    });
}

- (void) toggleLive: (id)sender
{
  NBIMESetSetting(@"LiveConversion",
		  [NSNumber numberWithBool: ![NBIMESetting(@"LiveConversion") boolValue]]);
  [self _updatePanel];
}

- (void) startServer: (id)sender
{
  _changingTo = [self _engine];
  _failed = nil;
  [self _updatePanel];
  NSString *engine = _changingTo;
  NBIMEChooseEngine(engine, ^(BOOL ok) {
      _changingTo = nil;
      _failed = ok ? nil : engine;
      [self _updatePanel];
    });
}

- (void) openSettings: (id)sender
{
  NSMenuItem *item = [self _settingsItem];
  [_panel orderOut: self];
  if (item != nil)
    [NSApp sendAction: [item action] to: [item target] from: item];
}

@end
