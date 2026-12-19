/* JapaneseInput.dockextra: NBInputMethod's tile in the Dock (or its item
   in the menu bar). Shows the mode of the app in front ("あ" Japanese,
   "A" direct; dimmed when that app has no Japanese input). A click opens
   a panel, like the Sound extra's, with the mode, the engine, Zenzai,
   the servers and the settings app; a right click (and the menu bar)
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
#define PXIndent 20.0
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
  BOOL _haveClient;	/* the app in front has Japanese input */
  BOOL _enabled;
  int _pid;
  NSString *_app;

  NSPanel *_panel;
  NSTextField *_modeLabel, *_serverLabel;
  NSButton *_japanese, *_direct, *_azookey, *_anthy, *_zenzai;
  NSButton *_restart, *_settings;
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
	 script leaves running ones alone). */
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
  return YES;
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
  if ([[self _engine] isEqualToString: @"azookey"])
    return [NBIMESetting(@"Zenzai") boolValue] ? @"azooKey + Zenzai" : @"azooKey";
  return @"anthy";
}

- (NSString *) _modeTitle
{
  return !_haveClient ? @"このアプリでは使えません"
       : _enabled ? @"ひらがな" : @"直接入力";
}

- (NSString *) toolTip
{
  return [NSString stringWithFormat: @"日本語入力: %@ (%@)",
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
  return [_host dockExtraSettingsItemWithTitle: @"日本語入力の設定…"
				  applications: [NSArray arrayWithObject: @"JapaneseInput"]];
}

/* "ひらがな" with the toggle key, as set. */
static NSString *
japanese_title(NSString *sep)
{
  NSString *key = NBIMECurrentToggleKeyName();
  if ([NBIMESetting(@"ToggleKey") isEqual: @"none"])
    return @"ひらがな";
  return [NSString stringWithFormat: @"ひらがな%@", [NSString stringWithFormat: sep, key]];
}

- (void) _makePanel
{
  NSFont *small = [NSFont systemFontOfSize: [NSFont smallSystemFontSize]];
  NBFlippedView *v = [[NBFlippedView alloc] initWithFrame: NSMakeRect(0, 0, 100, 100)];
  CGFloat w = PXContentWidth, x = PXMargin, y = PXTopMargin;

  _modeLabel = label(NSMakeRect(x, y, w, PXRowHeight), @"入力モード", nil);
  [v addSubview: _modeLabel];
  y += PXRowHeight + PXLabelGap;
  _japanese = [self _button: NSMakeRect(x, y, w, PXCheckHeight) type: NSRadioButton
		      title: japanese_title(@"   %@") action: @selector(chooseJapanese:) in: v];
  y += PXCheckLine;
  _direct = [self _button: NSMakeRect(x, y, w, PXCheckHeight) type: NSRadioButton
		    title: @"直接入力" action: @selector(chooseDirect:) in: v];
  y += PXCheckHeight + PXStackGap;

  [v addSubview: label(NSMakeRect(x, y, w, PXRowHeight), @"変換エンジン", nil)];
  y += PXRowHeight + PXLabelGap;
  _azookey = [self _button: NSMakeRect(x, y, w, PXCheckHeight) type: NSRadioButton
		     title: @"azooKey（賢さ優先）" action: @selector(chooseEngine:) in: v];
  y += PXCheckLine;
  _zenzai = [self _button: NSMakeRect(x + PXIndent, y, w - PXIndent, PXCheckHeight)
		     type: NSSwitchButton title: @"Zenzai（AI で文脈を考慮）"
		   action: @selector(toggleZenzai:) in: v];
  y += PXCheckLine;
  _anthy = [self _button: NSMakeRect(x, y, w, PXCheckHeight) type: NSRadioButton
		   title: @"anthy（軽さ優先）" action: @selector(chooseEngine:) in: v];
  y += PXCheckHeight + PXStackGap;

  _serverLabel = label(NSMakeRect(x, y + 3, w - PXButtonWidth - 8, PXRowHeight - 4),
		       @"変換サーバ", small);
  [v addSubview: _serverLabel];
  _restart = [self _button: NSMakeRect(x + w - PXButtonWidth, y, PXButtonWidth, PXRowHeight)
		      type: NSMomentaryPushInButton title: @"再起動"
		    action: @selector(restartServers:) in: v];
  y += PXRowHeight;

  if ([self _settingsItem] != nil)
    {
      y += PXStackGap;
      _settings = [self _button: NSMakeRect(x, y, w, PXRowHeight)
			   type: NSMomentaryPushInButton title: @"日本語入力の設定…"
			 action: @selector(openSettings:) in: v];
      y += PXRowHeight;
    }
  y += PXBottomMargin;

  NSSize size = NSMakeSize(PXContentWidth + 2 * PXMargin, y);
  [v setFrameSize: size];
  _panel = [[NSPanel alloc] initWithContentRect: NSMakeRect(0, 0, size.width, size.height)
				      styleMask: NSTitledWindowMask | NSClosableWindowMask
						 | NSUtilityWindowMask
					backing: NSBackingStoreBuffered
					  defer: NO];
  [_panel setTitle: @"日本語入力"];
  [_panel setReleasedWhenClosed: NO];
  [_panel setHidesOnDeactivate: YES];
  [_panel setFloatingPanel: YES];
  [_panel setContentView: v];
}

- (void) _updatePanel
{
  if (![_panel isVisible])
    return;
  [_japanese setTitle: japanese_title(@"   %@")];
  NSString *engine = [self _engine];
  BOOL azookey = [engine isEqualToString: @"azookey"];
  NSString *zenzai = NBIMEZenzaiState();
  BOOL anthyUp = NBIMEEngineRequest(@"anthy", @"PING") != nil;

  [_modeLabel setStringValue: _haveClient
	      ? [NSString stringWithFormat: @"入力モード（%@）", _app]
	      : @"入力モード（このアプリでは使えません）"];
  [_japanese setEnabled: _haveClient];
  [_direct setEnabled: _haveClient];
  [_japanese setState: (_haveClient && _enabled) ? NSOnState : NSOffState];
  [_direct setState: (_haveClient && !_enabled) ? NSOnState : NSOffState];

  [_azookey setState: azookey ? NSOnState : NSOffState];
  [_anthy setState: azookey ? NSOffState : NSOnState];
  [_zenzai setEnabled: azookey && zenzai != nil && ![zenzai isEqualToString: @"none"]];
  [_zenzai setState: [zenzai isEqualToString: @"on"] ? NSOnState : NSOffState];

  BOOL up = azookey ? zenzai != nil : anthyUp;
  [_serverLabel setStringValue: up ? @"変換サーバ: 動作中" : @"変換サーバ: 停止中"];
  [_restart setTitle: (zenzai != nil && anthyUp) ? @"再起動" : @"起動"];
}

- (void) _showPanel
{
  if ([_panel isVisible])
    {
      [_panel orderOut: self];
      return;
    }
  if (_panel == nil)
    [self _makePanel];
  [_panel setFrame: [_host dockExtra: self panelFrameForSize: [_panel frame].size]
	   display: NO];
  [_panel orderFront: self];
  [self _updatePanel];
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

  NSMenu *menu = [[NSMenu alloc] initWithTitle: @"日本語入力"];
  [menu setAutoenablesItems: NO];
  NSMenuItem *item;

  /* Mode, for the app in front. */
  item = [self _add: menu title: japanese_title(@"  (%@)")
	     action: _haveClient ? @selector(chooseJapanese:) : NULL];
  [item setState: (_haveClient && _enabled) ? NSOnState : NSOffState];
  item = [self _add: menu title: @"直接入力"
	     action: _haveClient ? @selector(chooseDirect:) : NULL];
  [item setState: (_haveClient && !_enabled) ? NSOnState : NSOffState];
  if (!_haveClient)
    [self _add: menu title: @"(このアプリでは日本語入力を使えません)" action: NULL];

  /* Engine. */
  [menu addItem: [NSMenuItem separatorItem]];
  NSString *engine = [self _engine];
  BOOL anthy = NBIMEEngineRequest(@"anthy", @"PING") != nil;
  NSString *zenzai = NBIMEZenzaiState();
  item = [self _add: menu title: zenzai ? @"azooKey (賢さ優先)" : @"azooKey (賢さ優先) — 停止中"
	     action: @selector(chooseEngine:)];
  [item setRepresentedObject: @"azookey"];
  [item setState: [engine isEqualToString: @"azookey"] ? NSOnState : NSOffState];
  item = [self _add: menu title: anthy ? @"anthy (軽さ優先)" : @"anthy (軽さ優先) — 停止中"
	     action: @selector(chooseEngine:)];
  [item setRepresentedObject: @"anthy"];
  [item setState: [engine isEqualToString: @"anthy"] ? NSOnState : NSOffState];

  /* Zenzai: azooKey's neural re-ranking, when a model is loaded. */
  BOOL hasModel = zenzai != nil && ![zenzai isEqualToString: @"none"];
  item = [self _add: menu title: @"Zenzai (AI で文脈を考慮)"
	     action: hasModel && [engine isEqualToString: @"azookey"]
			? @selector(toggleZenzai:) : NULL];
  [item setState: [zenzai isEqualToString: @"on"] ? NSOnState : NSOffState];

  [menu addItem: [NSMenuItem separatorItem]];
  [self _add: menu title: (anthy && zenzai) ? @"変換サーバを再起動" : @"変換サーバを起動"
      action: @selector(restartServers:)];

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

- (void) chooseEngine: (id)sender
{
  NSString *engine = [sender respondsToSelector: @selector(representedObject)]
    ? [sender representedObject] : nil;
  if (engine == nil)
    engine = (sender == _azookey) ? @"azookey" : @"anthy";
  NBIMESetSetting(@"Engine", engine);
  [[NSDistributedNotificationCenter defaultCenter]
    postNotificationName: NBIMESetEngineRequest object: nil
		userInfo: [NSDictionary dictionaryWithObject: engine forKey: @"Engine"]
      deliverImmediately: YES];
  [_host dockExtraNeedsDisplay: self];
  [self _updatePanel];
}

- (void) toggleZenzai: (id)sender
{
  /* The panel's checkbox has already changed; the menu item not. */
  BOOL on = (sender == _zenzai) ? [sender state] == NSOnState
				: [sender state] != NSOnState;
  NBIMESetSetting(@"Zenzai", [NSNumber numberWithBool: on]);
  NBIMEEngineRequest(@"azookey", on ? @"ZENZAI\ton" : @"ZENZAI\toff");
  [self _updatePanel];
}

- (void) restartServers: (id)sender
{
  NBIMERunStartScript(@"restart");
  [_serverLabel setStringValue: @"変換サーバ: 起動中…"];
  [self performSelector: @selector(_updatePanel) withObject: nil afterDelay: 3.0];
}

- (void) openSettings: (id)sender
{
  NSMenuItem *item = [self _settingsItem];
  [_panel orderOut: self];
  if (item != nil)
    [NSApp sendAction: [item action] to: [item target] from: item];
}

@end
