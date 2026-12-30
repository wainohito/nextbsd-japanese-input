#import "NBInputManager.h"
#import "NBRomaji.h"
#import "NBEngineClient.h"
#import "NBCandidatePanel.h"
#import "NBIMEShared.h"
#import "NBLearning.h"
#import "NBLiveConverter.h"

NSString * const NBInputMethodStateNotification = @"org.nextbsd.NBInputMethod.state";
static NSString * const NBEngineChangeRequest = @"org.nextbsd.NBInputMethod.setEngine";
static NSString * const NBModeChangeRequest = @"org.nextbsd.NBInputMethod.setEnabled";
static NSString * const NBStateQuery = @"org.nextbsd.NBInputMethod.query";

#define LEFT_CONTEXT_LENGTH 40
/* Live conversion: the segments this far before the end of the reading
   stay as they are, so a long text costs no more and doesn't flicker. */
#define LIVE_WINDOW 30

typedef enum { NBIdle, NBComposing, NBConverting } NBState;

/* The forms F6..F10 (and Control-U, I, O, P, T) turn the reading into. */
typedef enum {
  NBFormNone = 0, NBFormHiragana, NBFormKatakana, NBFormHalfKatakana,
  NBFormFullAlnum, NBFormHalfAlnum
} NBForm;

static void
nblog(NSString *fmt, ...)
{
  static BOOL checked, on;
  if (!checked)
    {
      on = [[NSUserDefaults standardUserDefaults] boolForKey: @"NBIMDebug"];
      checked = YES;
    }
  if (!on)
    return;
  va_list ap;
  va_start(ap, fmt);
  NSString *s = [[NSString alloc] initWithFormat: fmt arguments: ap];
  va_end(ap);
  NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:
				       @"Library/Logs/NBInputMethod.log"];
  FILE *f = fopen([path fileSystemRepresentation], "a");
  if (f != NULL)
    {
      fprintf(f, "[%s %d] %s\n", [[[NSProcessInfo processInfo] processName] UTF8String],
	      (int)getpid(), [s UTF8String]);
      fclose(f);
    }
}

@implementation NBInputManager
{
  BOOL _enabled;
  BOOL _fullWidthSpace;
  NSString *_toggleKey;		/* ToggleKey */
  NSString *_engineName;
  NBEngineClient *_client;

  NBState _state;
  NBRomaji *_romaji;
  NSMutableArray *_segments;	/* NBSegment, while converting */
  BOOL _turnedOff;		/* NBIMESetTurnedOn(NO) since the app started */
  NSInteger _focus;		/* the segment being worked on */
  BOOL _showList;		/* the candidate list is open */
  NBForm _lastForm;		/* for F9/F10 case cycling */
  NSInteger _formStep;

  /* Live conversion (LiveConversion): the reading is shown converted
     while it is typed. _state stays NBComposing. */
  BOOL _live;
  BOOL _liveOff;		/* Escape: this composition is in kana */
  NSMutableArray *_liveSegments;	/* for the first part of the reading */
  NSUInteger _composition;	/* tells a late result from another's */
  NBLiveConverter *_liveConverter;

  id _target;			/* the text client we compose for */
  NSString *_context;		/* text before the composition */

  /* Inline (on-the-spot) preedit, for NSTextView clients. */
  BOOL _inline;
  /* Other clients that take marked text (NSTextInput: WebKit's WebView)
     draw the preedit themselves. */
  BOOL _marked;
  /* A letter was typed with Shift: the rest of this reading is typed as
     it is (Mozc's and MS-IME's temporary alphanumeric input). */
  BOOL _alphaRun;
  NSRange _markedRange;
  NSDictionary *_typingAttributes;
}

+ (instancetype) sharedManager
{
  static NBInputManager *shared;
  if (shared == nil)
    shared = [[NBInputManager alloc] initWithName: nil host: nil];
  return shared;
}

- (NSInputManager *) initWithName: (NSString *)name host: (NSString *)host
{
  if ((self = (NBInputManager *)[super initWithName: name host: host]) != nil)
    {
      /* The app's own NBIMEngine default (for tests) wins over the
	 shared setting the Dock extra writes. */
      NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
      _engineName = NBIMESetting(@"Engine");
      if ([[d persistentDomainForName: [[NSProcessInfo processInfo] processName]]
	    objectForKey: @"NBIMEngine"] != nil)
	_engineName = [d stringForKey: @"NBIMEngine"];
      if (_engineName == nil)
	_engineName = @"mozc";
      _romaji = [NBRomaji new];
      _client = [[NBEngineClient alloc] initWithEngine: _engineName];
      _state = NBIdle;
      _markedRange = NSMakeRange(NSNotFound, 0);
      _enabled = [NBIMESetting(@"StartInJapanese") boolValue];
      [self _applySettings];
      NSDistributedNotificationCenter *dnc = [NSDistributedNotificationCenter defaultCenter];
      [dnc addObserver: self selector: @selector(_engineRequest:)
		  name: NBEngineChangeRequest object: nil];
      [dnc addObserver: self selector: @selector(_modeRequest:)
		  name: NBModeChangeRequest object: nil];
      [dnc addObserver: self selector: @selector(_queryRequest:)
		  name: NBStateQuery object: nil];
      [dnc addObserver: self selector: @selector(_settingsChanged:)
		  name: NBIMESettingsChanged object: nil];
      /* The Dock shows the state of the app in front. */
      NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
      [nc addObserver: self selector: @selector(_appActivity:)
		 name: NSApplicationDidBecomeActiveNotification object: nil];
      [nc addObserver: self selector: @selector(_appActivity:)
		 name: NSApplicationDidResignActiveNotification object: nil];
      nblog(@"loaded, engine %@", _engineName);
    }
  return self;
}

- (BOOL) isEnabled { return _enabled; }

- (void) _settingsChanged: (NSNotification *)n
{
  NSDictionary *info = [n userInfo];
  if ([[info objectForKey: @"Key"] isEqual: NBIMETurnedOnKey])
    {
      /* Turned off for this user: this app has the bundle until it quits,
	 so it steps aside. */
      BOOL on = [[info objectForKey: @"Value"] boolValue];
      if (!on)
	[self setEnabled: NO];
      _turnedOff = !on;
      if (on && [NSApp isActive])
	[self _postStateActive: YES];
    }
  [self _applySettings];
}

/* The settings app's choices that act here (the engine comes with its
   own request). */
- (void) _applySettings
{
  NSDictionary *s = NBIMESettings();
  NSInteger p = [[s objectForKey: @"Punctuation"] integerValue];
  [NBRomaji setComma: NBIMEPunctuationComma(p) period: NBIMEPunctuationPeriod(p)];
  _fullWidthSpace = [[s objectForKey: @"FullWidthSpace"] boolValue];
  _toggleKey = [[s objectForKey: @"ToggleKey"] copy];
  _live = [[s objectForKey: @"LiveConversion"] boolValue];
}
- (NSString *) engine { return _engineName; }

- (void) _postStateActive: (BOOL)active
{
  NSDictionary *info = [NSDictionary dictionaryWithObjectsAndKeys:
    [NSNumber numberWithBool: _enabled], @"Enabled",
    _engineName, @"Engine",
    [NSNumber numberWithInt: getpid()], @"Pid",
    [NSNumber numberWithBool: active], @"Active",
    [[NSProcessInfo processInfo] processName], @"App", nil];
  nblog(@"state %@", info);
  [[NSDistributedNotificationCenter defaultCenter]
    postNotificationName: NBInputMethodStateNotification
		  object: nil userInfo: info deliverImmediately: YES];
}

- (void) _postState
{
  [self _postStateActive: [NSApp isActive]];
}

- (void) _appActivity: (NSNotification *)n
{
  BOOL active = [[n name] isEqualToString: NSApplicationDidBecomeActiveNotification];
  if (!active)
    [self _commitAll];
  [self _postStateActive: active];
}

- (void) _queryRequest: (NSNotification *)n
{
  if ([NSApp isActive])
    [self _postStateActive: YES];
}

- (BOOL) handleModeKeysym: (unsigned)keysym
{
  switch (keysym)
    {
    case 0xff2a:	/* Zenkaku_Hankaku */
    case 0xff21:	/* Kanji (Alt+` on a JIS keyboard) */
      nblog(@"key %#x: toggle", keysym);
      [self setEnabled: !_enabled];
      return YES;
    case 0xff31:	/* Hangul: the Mac's かな (LANG1) */
    case 0xff27:	/* Hiragana_Katakana */
    case 0xff25:	/* Hiragana */
    case 0xff26:	/* Katakana */
    case 0xff2e:	/* Kana_Shift */
      nblog(@"key %#x: on", keysym);
      [self setEnabled: YES];
      return YES;
    case 0xff34:	/* Hangul_Hanja: the Mac's 英数 (LANG2) */
    case 0xff30:	/* Eisu_toggle */
    case 0xff2f:	/* Eisu_Shift */
    case 0xff22:	/* Muhenkan */
      nblog(@"key %#x: off", keysym);
      [self setEnabled: NO];
      return YES;
    case 0xff23:	/* Henkan */
      if (_enabled && _state != NBIdle && _target != nil)
	{
	  /* As Space: convert, or the next candidate. */
	  NSEvent *e = [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint
				   modifierFlags: 0 timestamp: 0 windowNumber: 0
					 context: nil characters: @" "
		     charactersIgnoringModifiers: @" " isARepeat: NO keyCode: 0];
	  [self _handleKey: e client: _target];
	}
      else
	[self setEnabled: YES];
      return YES;
    }
  return NO;
}

- (void) setEnabled: (BOOL)flag
{
  if (flag == _enabled || (flag && _turnedOff))
    return;
  if (!flag)
    [self _commitAll];
  _enabled = flag;
  nblog(@"mode %@", flag ? @"Japanese" : @"direct");
  /* From the keyboard or the Dock's menu for this app: it is the one the
     Dock shows, even while the Dock's menu has the focus. */
  [self _postStateActive: YES];
}

- (void) setEngine: (NSString *)engine
{
  if ([engine isEqualToString: _engineName])
    return;
  [self _commitAll];
  _engineName = [engine copy];
  _client = [[NBEngineClient alloc] initWithEngine: _engineName];
  [_liveConverter stop];
  _liveConverter = nil;
  nblog(@"engine %@", _engineName);
  [self _postState];
}

- (void) _engineRequest: (NSNotification *)n
{
  NSString *e = [[n userInfo] objectForKey: @"Engine"];
  if (e != nil)
    [self setEngine: e];
}

- (void) _modeRequest: (NSNotification *)n
{
  /* The Dock names the app whose state it showed; without a pid, the
     active app follows. */
  NSNumber *pid = [[n userInfo] objectForKey: @"Pid"];
  if (pid != nil ? [pid intValue] == getpid() : [NSApp isActive])
    [self setEnabled: [[[n userInfo] objectForKey: @"Enabled"] boolValue]];
}

/* ------------------------------------------------------------------ */
/* The text client                                                     */

- (NSString *) _textBefore: (NSUInteger)loc inClient: (id)client
{
  if (loc == NSNotFound || loc == 0
      || ![client respondsToSelector: @selector(attributedSubstringFromRange:)])
    return @"";
  NSUInteger start = loc > LEFT_CONTEXT_LENGTH ? loc - LEFT_CONTEXT_LENGTH : 0;
  NSAttributedString *as = [client attributedSubstringFromRange:
				     NSMakeRange(start, loc - start)];
  return as ? [as string] : @"";
}

/* Starts a composition for `client`: remembers what is before it, and for
   an NSTextView, where the inline preedit goes. */
- (void) _beginWithClient: (id)client
{
  _target = client;
  _inline = [client isKindOfClass: [NSTextView class]];
  _marked = !_inline
    && [client respondsToSelector: @selector(setMarkedText:selectedRange:)]
    && [client respondsToSelector: @selector(unmarkText)];
  NSUInteger loc = [client respondsToSelector: @selector(selectedRange)]
    ? [client selectedRange].location : NSNotFound;
  if (_inline)
    {
      NSTextView *tv = client;
      /* The composition replaces the selection, as typing would. */
      if ([tv selectedRange].length > 0)
	[tv insertText: @""];
      loc = [tv selectedRange].location;
      _markedRange = NSMakeRange(loc, 0);
      _typingAttributes = [[tv typingAttributes] copy];
    }
  _context = [self _textBefore: loc inClient: client];
  _state = NBComposing;
}

/* Replaces the inline preedit with `as` and puts the caret at `caret`
   (an offset into it). Not undoable and not a user change: the text
   only becomes the document's at the commit. */
- (void) _setInline: (NSAttributedString *)as caret: (NSUInteger)caret
{
  NSTextView *tv = _target;
  NSTextStorage *ts = [tv textStorage];
  if (_markedRange.location == NSNotFound || NSMaxRange(_markedRange) > [ts length])
    return;
  NSUndoManager *um = [tv undoManager];
  [um disableUndoRegistration];
  [ts beginEditing];
  [ts replaceCharactersInRange: _markedRange withAttributedString: as];
  [ts endEditing];
  [um enableUndoRegistration];
  _markedRange.length = [as length];
  [tv setSelectedRange: NSMakeRange(_markedRange.location + caret, 0)];
  [tv setNeedsDisplay: YES];
}

- (void) _clearInline
{
  if (_marked && _target != nil)
    {
      [_target setMarkedText: @"" selectedRange: NSMakeRange(0, 0)];
      return;
    }
  if (!_inline || _markedRange.location == NSNotFound)
    return;
  NSTextView *tv = _target;
  [self _setInline: [[NSAttributedString alloc] initWithString: @""] caret: 0];
  if (_typingAttributes != nil)
    [tv setTypingAttributes: _typingAttributes];
  _markedRange = NSMakeRange(NSNotFound, 0);
}

- (NSRect) _screenRectForIndex: (NSUInteger)index
{
  if ([_target isKindOfClass: [NSTextView class]])
    {
      NSTextView *tv = _target;
      NSLayoutManager *lm = [tv layoutManager];
      NSTextContainer *tc = [tv textContainer];
      NSRect r = NSZeroRect;
      if (lm != nil && tc != nil && index != NSNotFound)
	r = [lm insertionPointRectForCharacterIndex: (unsigned)index inTextContainer: tc];
      if (r.size.height <= 0)
	r = NSMakeRect(0, 0, 1, 16);
      NSPoint o = [tv textContainerOrigin];
      r.origin.x += o.x;
      r.origin.y += o.y;
      r = [tv convertRect: r toView: nil];
      return [[tv window] convertRectToScreen: r];
    }
  if ([_target respondsToSelector: @selector(firstRectForCharacterRange:)]
      && [_target respondsToSelector: @selector(selectedRange)])
    {
      NSRect r = [_target firstRectForCharacterRange: [_target selectedRange]];
      if (!NSIsEmptyRect(r))
	return r;
    }
  NSWindow *w = [NSApp keyWindow];
  NSRect f = w ? [w frame] : NSMakeRect(100, 100, 1, 1);
  return NSMakeRect(NSMinX(f) + 20, NSMinY(f) + 40, 1, 16);
}

/* ------------------------------------------------------------------ */
/* Display                                                             */

/* Attributes of preedit segment `index` (-1: the reading being typed).
   Neighbouring segments alternate the underline colour so their
   boundaries show; NBSegment marks them for tests and tools. */
- (NSDictionary *) _attrs: (BOOL)focused segment: (NSInteger)index
{
  NSMutableDictionary *a = [NSMutableDictionary dictionaryWithDictionary:
					_typingAttributes ? _typingAttributes : [NSDictionary dictionary]];
  [a setObject: [NSNumber numberWithInt: focused ? NSUnderlineStyleThick : NSUnderlineStyleSingle]
	forKey: NSUnderlineStyleAttributeName];
  /* Colours from the theme (and the client's own text colour), so the
     preedit reads on dark and light themes alike. Neighbouring segments
     alternate the underline colour so their boundaries show. */
  NSColor *fg = [a objectForKey: NSForegroundColorAttributeName];
  if (fg == nil)
    fg = [NSColor textColor];
  [a setObject: (focused || index < 0 || index % 2 == 0) ? fg
		: [NSColor disabledControlTextColor]
	forKey: NSUnderlineColorAttributeName];
  [a setObject: [NSNumber numberWithInteger: index] forKey: @"NBSegment"];
  if (focused)
    {
      [a setObject: [NSColor selectedTextBackgroundColor]
	    forKey: NSBackgroundColorAttributeName];
      [a setObject: [NSColor selectedTextColor]
	    forKey: NSForegroundColorAttributeName];
      [a setObject: [NSColor selectedTextColor]
	    forKey: NSUnderlineColorAttributeName];
    }
  else
    [a removeObjectForKey: NSBackgroundColorAttributeName];
  return a;
}

- (NSString *) _convertedString
{
  NSMutableString *s = [NSMutableString string];
  for (NBSegment *seg in _segments)
    [s appendString: [seg text]];
  return s;
}

- (NSUInteger) _offsetOfSegment: (NSInteger)i
{
  NSUInteger o = 0;
  for (NSInteger k = 0; k < i && k < (NSInteger)[_segments count]; k++)
    o += [[[_segments objectAtIndex: k] text] length];
  return o;
}

- (void) _refresh
{
  NBCandidatePanel *panel = [NBCandidatePanel sharedPanel];
  if (_state == NBIdle || _target == nil)
    {
      [panel hidePanel];
      return;
    }

  NSMutableAttributedString *as = [NSMutableAttributedString new];
  NSUInteger caret, listAt;
  if (_state == NBComposing)
    {
      [as appendAttributedString: [[NSAttributedString alloc]
				    initWithString: [self _composingString]
					attributes: [self _attrs: NO segment: -1]]];
      caret = [as length];
      listAt = 0;
    }
  else
    {
      for (NSInteger i = 0; i < (NSInteger)[_segments count]; i++)
	[as appendAttributedString: [[NSAttributedString alloc]
				      initWithString: [[_segments objectAtIndex: i] text]
					  attributes: [self _attrs: i == _focus segment: i]]];
      listAt = [self _offsetOfSegment: _focus];
      caret = listAt + [[[_segments objectAtIndex: _focus] text] length];
    }

  NSArray *list = nil;
  NSInteger sel = 0;
  if (_state == NBConverting && _showList)
    {
      NBSegment *seg = [_segments objectAtIndex: _focus];
      list = [seg candidates];
      sel = [seg index];
    }

  if (_inline)
    {
      [self _setInline: as caret: caret];
      if (list != nil)
	[panel showPreedit: nil candidates: list selected: sel
		   atCaret: [self _screenRectForIndex: _markedRange.location + listAt]];
      else
	[panel hidePanel];
    }
  else if (_marked)
    {
      [_target setMarkedText: as selectedRange: NSMakeRange(caret, 0)];
      if (list != nil)
	[panel showPreedit: nil candidates: list selected: sel
		   atCaret: [self _screenRectForIndex: NSNotFound]];
      else
	[panel hidePanel];
    }
  else
    {
      /* No inline preedit: everything in the panel. */
      [panel showPreedit: [as string] candidates: list selected: sel
		 atCaret: [self _screenRectForIndex: NSNotFound]];
    }
}

/* ------------------------------------------------------------------ */
/* Commit and cancel                                                   */

- (void) _reset
{
  [_romaji reset];
  _segments = nil;
  _focus = 0;
  _showList = NO;
  _lastForm = NBFormNone;
  _state = NBIdle;
  _target = nil;
  _context = nil;
  _inline = NO;
  _marked = NO;
  _alphaRun = NO;
  _liveOff = NO;
  _liveSegments = nil;
  _composition++;
  _markedRange = NSMakeRange(NSNotFound, 0);
  _typingAttributes = nil;
  [[NBCandidatePanel sharedPanel] hidePanel];
}

- (void) _commitString: (NSString *)s
{
  id target = _target;
  BOOL marked = _marked;
  /* A marked text client replaces its marked text with what is inserted. */
  if (!marked || [s length] == 0)
    [self _clearInline];
  [self _reset];
  if ([s length] > 0 && target != nil)
    {
      nblog(@"commit \"%@\"", s);
      [target insertText: s];
    }
}

/* The client ended the composition itself (a click, the focus moved):
   start afresh, without touching it. */
- (void) markedTextAbandoned: (id)client
{
  if (client != _target || _state == NBIdle)
    return;
  nblog(@"composition abandoned by the client");
  [self _reset];
}

/* Commits the conversion, learning the candidates the user picked (not
   the first one offered) for their readings. */
- (void) _commitConversion
{
  for (NBSegment *seg in _segments)
    if ([seg index] != 0 && [seg index] != [seg formIndex]
	&& ![[seg text] isEqual: [seg reading]])
      [[NBLearning sharedLearning] learnWord: [seg text] forReading: [seg reading]];
  [self _commitString: [self _convertedString]];
}

/* Commits whatever is being composed or converted. */
- (void) _commitAll
{
  if (_state == NBConverting)
    [self _commitConversion];
  else if (_state == NBComposing)
    {
      [self _finishReading];
      [self _commitString: [self _composingString]];
    }
}

- (void) _cancel
{
  [self _clearInline];
  [self _reset];
}

/* Back from converting to the reading. */
- (void) _backToReading
{
  _segments = nil;
  _showList = NO;
  _lastForm = NBFormNone;
  _state = NBComposing;
  [self _refresh];
}

/* ------------------------------------------------------------------ */
/* Live conversion                                                     */

static NSUInteger
reading_length(NSArray *segs)
{
  NSUInteger n = 0;
  for (NBSegment *s in segs)
    n += [[s reading] length];
  return n;
}

/* What shows while composing: the part converted so far, then the rest
   of the reading. */
- (NSString *) _composingString
{
  NSString *all = [_romaji displayString];
  if ([_liveSegments count] == 0 || _liveOff)
    return all;
  NSUInteger covered = reading_length(_liveSegments);
  NSMutableString *s = [NSMutableString string];
  for (NBSegment *seg in _liveSegments)
    /* One kana at the end is most often the start of a word. */
    [s appendString: (seg == [_liveSegments lastObject] && [[seg reading] length] == 1
		      && covered == [[_romaji kana] length]) ? [seg reading] : [seg text]];
  [s appendString: [all substringFromIndex: covered]];
  return s;
}

/* Not for text typed as it is (a word begun with a capital letter): what
   was converted before it stays. */
- (BOOL) _liveNow
{
  return _live && !_liveOff && !_alphaRun && _state == NBComposing;
}

/* Drops the segments the reading no longer begins with. */
- (void) _trimLive
{
  NSString *kana = [_romaji kana];
  NSUInteger at = 0, n = 0;
  for (NBSegment *s in _liveSegments)
    {
      NSUInteger len = [[s reading] length];
      if (at + len > [kana length]
	  || ![[kana substringWithRange: NSMakeRange(at, len)] isEqualToString: [s reading]])
	break;
      at += len;
      n++;
    }
  if (n < [_liveSegments count])
    [_liveSegments removeObjectsInRange: NSMakeRange(n, [_liveSegments count] - n)];
}

/* What to convert now, or nil when the reading is converted already. */
- (NSDictionary *) _liveRequest
{
  [self _trimLive];
  NSString *kana = [_romaji kana];
  if ([kana length] < 2)
    {
      _liveSegments = nil;
      return nil;
    }
  if (reading_length(_liveSegments) == [kana length])
    return nil;
  NSUInteger at = 0;
  NSMutableString *before = [NSMutableString stringWithString: _context ? _context : @""];
  for (NBSegment *s in _liveSegments)
    {
      NSUInteger end = at + [[s reading] length];
      if (end + LIVE_WINDOW > [kana length])
	break;
      at = end;
      [before appendString: [s text]];
    }
  NSString *ctx = [before length] > LEFT_CONTEXT_LENGTH
    ? [before substringFromIndex: [before length] - LEFT_CONTEXT_LENGTH] : before;
  return [NSDictionary dictionaryWithObjectsAndKeys:
    [kana substringFromIndex: at], @"Kana", [kana substringToIndex: at], @"Prefix",
    ctx, @"Context", [NSNumber numberWithUnsignedInteger: _composition], @"Composition", nil];
}

/* The reading changed. */
- (void) _updateLive
{
  if (![self _liveNow])
    {
      [self _trimLive];
      return;
    }
  NSDictionary *request = [self _liveRequest];
  if (request == nil)
    return;
  if (_liveConverter == nil)
    _liveConverter = [[NBLiveConverter alloc] initWithEngine: _engineName target: self
						      action: @selector(_liveResult:)];
  [_liveConverter convert: request];
}

/* Puts a result in place; NO when it doesn't fit what is there now. */
- (BOOL) _takeLive: (NSArray *)segs after: (NSString *)prefix kana: (NSString *)kana
{
  if (![[_romaji kana] hasPrefix: [prefix stringByAppendingString: kana]])
    return NO;
  NSUInteger at = 0, n = 0;
  for (NBSegment *s in _liveSegments)
    {
      if (at >= [prefix length])
	break;
      at += [[s reading] length];
      n++;
    }
  if (at != [prefix length] || reading_length(segs) != [kana length])
    return NO;
  [self _applyLearned: segs];
  NSMutableArray *all = [NSMutableArray arrayWithArray:
    n > 0 ? [_liveSegments subarrayWithRange: NSMakeRange(0, n)] : [NSArray array]];
  [all addObjectsFromArray: segs];
  _liveSegments = all;
  return YES;
}

- (void) _liveResult: (NSDictionary *)r
{
  NSArray *segs = [r objectForKey: @"Segments"];
  if ([segs count] == 0 || ![self _liveNow]
      || [[r objectForKey: @"Composition"] unsignedIntegerValue] != _composition)
    return;
  /* An older one than what is shown (converted at once meanwhile). */
  NSString *kana = [r objectForKey: @"Kana"], *prefix = [r objectForKey: @"Prefix"];
  if ([prefix length] + [kana length] <= reading_length(_liveSegments))
    return;
  if ([self _takeLive: segs after: prefix kana: kana])
    {
      nblog(@"live \"%@\"", [self _composingString]);
      [self _refresh];
    }
  else
    [self _updateLive];
}

/* Before the reading is committed or converted: the last romaji, and the
   conversion of what was typed since the last result. */
- (void) _finishReading
{
  [_romaji flush];
  if (![self _liveNow])
    {
      [self _trimLive];
      return;
    }
  NSDictionary *request = [self _liveRequest];
  if (request == nil)
    return;
  NSArray *segs = [_client segmentsForKana: [request objectForKey: @"Kana"]
			       leftContext: [request objectForKey: @"Context"]
			      fixedLengths: [NSArray array]];
  if ([segs count] > 0)
    [self _takeLive: segs after: [request objectForKey: @"Prefix"]
	       kana: [request objectForKey: @"Kana"]];
}

/* ------------------------------------------------------------------ */
/* Conversion                                                          */

- (NSString *) _contextBeforeSegment: (NSInteger)i
{
  NSString *c = [(_context ? _context : @"") stringByAppendingString:
		    [[self _convertedString] substringToIndex: [self _offsetOfSegment: i]]];
  return [c length] > LEFT_CONTEXT_LENGTH
    ? [c substringFromIndex: [c length] - LEFT_CONTEXT_LENGTH] : c;
}

static NBSegment *
fallback_segment(NSString *reading)
{
  NBSegment *s = [NBSegment new];
  [s setReading: reading];
  [s setCandidates: [NSMutableArray arrayWithObjects: reading,
				    [NBRomaji katakanaFromHiragana: reading], nil]];
  [s setComplete: YES];
  return s;
}

/* Segments for `kana` starting at segment `from` (the ones before stay),
   with the first new one `firstLength` characters long (0: the engine
   decides). */
- (void) _segmentFrom: (NSInteger)from kana: (NSString *)kana firstLength: (NSUInteger)firstLength
{
  NSString *ctx = [self _contextBeforeSegment: from];
  NSArray *fixed = firstLength ? [NSArray arrayWithObject: [NSNumber numberWithUnsignedInteger: firstLength]]
			       : [NSArray array];
  NSDate *t0 = [NSDate date];
  NSArray *segs = [_client segmentsForKana: kana leftContext: ctx fixedLengths: fixed];
  nblog(@"segment \"%@\" (context \"%@\", fixed %@) via %@: %@ in %.0f ms",
	kana, ctx, [fixed componentsJoinedByString: @","], _engineName,
	[[segs valueForKey: @"text"] componentsJoinedByString: @"|"],
	-[t0 timeIntervalSinceNow] * 1000);
  if ([segs count] == 0)
    segs = [NSArray arrayWithObject: fallback_segment(kana)];
  [self _applyLearned: segs];
  NSMutableArray *all = [NSMutableArray arrayWithArray:
				  [_segments subarrayWithRange: NSMakeRange(0, from)]];
  [all addObjectsFromArray: segs];
  _segments = all;
}

/* What the user chose for a reading before comes first. */
- (void) _applyLearned: (NSArray *)segs
{
  for (NBSegment *seg in segs)
    {
      NSString *learned = [[NBLearning sharedLearning] wordForReading: [seg reading]];
      NSMutableArray *c = [seg candidates];
      if (learned == nil || ([c count] > 0 && [[c objectAtIndex: 0] isEqual: learned]))
	continue;
      [c removeObject: learned];
      [c insertObject: learned atIndex: 0];
      [seg setIndex: 0];
      nblog(@"learned: %@ -> %@", [seg reading], learned);
    }
}

- (void) _convert
{
  [self _finishReading];
  NSString *kana = [_romaji kana];
  if ([kana length] == 0)
    {
      [self _cancel];
      return;
    }
  /* Live conversion's, as they are on screen, when they are for all of
     it. */
  if ([self _liveNow] && [_liveSegments count] > 0
      && reading_length(_liveSegments) == [kana length])
    _segments = [_liveSegments mutableCopy];
  else
    {
      _segments = [NSMutableArray array];
      [self _segmentFrom: 0 kana: kana firstLength: 0];
    }
  _focus = 0;
  _showList = NO;
  _lastForm = NBFormNone;
  _state = NBConverting;
}

/* Fetches the full candidate list of the focused segment once. */
- (void) _completeFocused
{
  NBSegment *seg = [_segments objectAtIndex: _focus];
  if ([seg complete])
    return;
  NSArray *more = [_client candidatesForReading: [seg reading]
				     leftContext: [self _contextBeforeSegment: _focus]];
  NSMutableArray *c = [seg candidates];
  for (NSString *s in more)
    if (![c containsObject: s])
      [c addObject: s];
  NSString *hira = [seg reading];
  NSString *kata = [NBRomaji katakanaFromHiragana: hira];
  if (![c containsObject: hira])
    [c addObject: hira];
  if (![c containsObject: kata])
    [c addObject: kata];
  [seg setComplete: YES];
}

- (void) _resizeFocusedBy: (NSInteger)delta
{
  NSUInteger start = 0;
  for (NSInteger i = 0; i < _focus; i++)
    start += [[[_segments objectAtIndex: i] reading] length];
  NSString *kana = [[_romaji kana] substringFromIndex: start];
  NSInteger len = (NSInteger)[[[_segments objectAtIndex: _focus] reading] length] + delta;
  if (len < 1 || len > (NSInteger)[kana length])
    return;
  [self _segmentFrom: _focus kana: kana firstLength: (NSUInteger)len];
  _showList = NO;
}

static NSString *
cycle_case(NSString *s, NSInteger step)
{
  switch (step % 3)
    {
    case 1: return [s uppercaseString];
    case 2: return [s capitalizedString];
    default: return [s lowercaseString];
    }
}

/* The reading in `form`; raw is the romaji as typed (for F9/F10). */
- (NSString *) _form: (NBForm)form reading: (NSString *)reading raw: (NSString *)raw
{
  switch (form)
    {
    case NBFormHiragana: return reading;
    case NBFormKatakana: return [NBRomaji katakanaFromHiragana: reading];
    case NBFormHalfKatakana: return [NBRomaji halfwidthKatakanaFromHiragana: reading];
    case NBFormFullAlnum: return [NBRomaji fullwidthFromASCII: cycle_case(raw, _formStep)];
    case NBFormHalfAlnum: return cycle_case(raw, _formStep);
    default: return reading;
    }
}

/* F6..F10: shows the whole reading (composing) or the focused segment
   (converting) in another form, without committing. */
- (void) _applyForm: (NBForm)form
{
  if (form == _lastForm && (form == NBFormFullAlnum || form == NBFormHalfAlnum))
    _formStep++;
  else
    _formStep = 0;
  _lastForm = form;

  if (_state == NBComposing)
    {
      [_romaji flush];
      NBSegment *s = [NBSegment new];
      [s setReading: [_romaji kana]];
      [s setCandidates: [NSMutableArray array]];
      [s setComplete: YES];
      _segments = [NSMutableArray arrayWithObject: s];
      _focus = 0;
      _showList = NO;
      _state = NBConverting;
    }
  NBSegment *seg = [_segments objectAtIndex: _focus];
  NSString *raw = ([_segments count] == 1) ? [_romaji raw]
					    : [NBRomaji romajiFromHiragana: [seg reading]];
  NSString *text = [self _form: form reading: [seg reading] raw: raw];
  NSMutableArray *c = [seg candidates];
  NSUInteger i = [c indexOfObject: text];
  if (i == NSNotFound)
    {
      [c addObject: text];
      i = [c count] - 1;
    }
  [seg setIndex: (NSInteger)i];
  [seg setFormIndex: (NSInteger)i];
}

/* ------------------------------------------------------------------ */
/* Keys                                                                */

static BOOL
is_typing_char(unichar c)
{
  return c >= 0x21 && c <= 0x7e;
}

/* F6..F10, and Control-U, I, O, P, T as on Windows. */
static NBForm
form_for_key(unichar c, BOOL ctrl)
{
  if (!ctrl)
    switch (c)
      {
      case NSF6FunctionKey: return NBFormHiragana;
      case NSF7FunctionKey: return NBFormKatakana;
      case NSF8FunctionKey: return NBFormHalfKatakana;
      case NSF9FunctionKey: return NBFormFullAlnum;
      case NSF10FunctionKey: return NBFormHalfAlnum;
      default: return NBFormNone;
      }
  switch (c)
    {
    case 'u': return NBFormHiragana;
    case 'i': return NBFormKatakana;
    case 'o': return NBFormHalfKatakana;
    case 'p': return NBFormFullAlnum;
    case 't': return NBFormHalfAlnum;
    default: return NBFormNone;
    }
}

/* A typed character into the reading: romaji, or, from a capital letter
   on, the characters themselves. */
- (void) _type: (unichar)t
{
  if (t >= 'A' && t <= 'Z' && !_alphaRun)
    {
      if (![_romaji isEmpty])
	[self _finishReading];	/* it won't be converted after this */
      _alphaRun = YES;
    }
  if (_alphaRun)
    [_romaji appendLiteral: t];
  else
    [_romaji appendCharacter: t];
}

static BOOL
is_toggle_key(NSString *key, unichar c, BOOL ctrl, BOOL shift, BOOL alt, BOOL cmd)
{
  if (cmd)
    return NO;
  if ([key isEqual: @"ctrl-shift-space"])
    return ctrl && shift && !alt && c == ' ';
  if ([key isEqual: @"alt-grave"])
    return alt && !ctrl && (c == '`' || c == '~');
  if ([key isEqual: @"none"])
    return NO;
  return ctrl && !shift && !alt && c == ' ';
}

/* A password field's editor (libs-gui, NSSecureTextField.m). Nothing typed
   there may be shown, sent to an engine or learned. */
static BOOL
is_password_client(id client)
{
  Class secure = NSClassFromString(@"NSSecureTextView");
  return secure != Nil && [client isKindOfClass: secure];
}

/* YES when the key was used. */
- (BOOL) _handleKey: (NSEvent *)e client: (id)client
{
  if (_turnedOff)
    return NO;
  NSUInteger mods = [e modifierFlags];
  NSString *plain = [e charactersIgnoringModifiers];

  /* A key that types nothing: one of the Japanese keys, or not ours. */
  if ([[e characters] length] == 0
      && !(mods & (NSControlKeyMask | NSAlternateKeyMask | NSCommandKeyMask)))
    {
      unsigned sym = NBKeysymForKeyCode([e keyCode]);
      if (sym < 0xff21 || sym > 0xff34)
	return NO;
      if (![e isARepeat])
	[self handleModeKeysym: sym];
      return YES;
    }
  unichar c = [plain length] > 0 ? [plain characterAtIndex: 0] : 0;
  BOOL ctrl = (mods & NSControlKeyMask) != 0;
  BOOL cmd = (mods & NSCommandKeyMask) != 0;
  BOOL alt = (mods & NSAlternateKeyMask) != 0;
  BOOL shift = (mods & NSShiftKeyMask) != 0;
  if (ctrl && c >= 'A' && c <= 'Z')
    c = c - 'A' + 'a';
  /* What the key types, with Shift: charactersIgnoringModifiers has the
     key without it (Shift-1 is "1" there, "!" here). */
  unichar t = c;
  if (!ctrl && !cmd && !alt && [[e characters] length] == 1)
    {
      unichar ch = [[e characters] characterAtIndex: 0];
      if (is_typing_char(ch))
	t = ch;
    }

  /* The toggle key (ToggleKey; Control-Space unless set) switches
     Japanese input on and off. */
  if (is_toggle_key(_toggleKey, c, ctrl, shift, alt, cmd))
    {
      [self setEnabled: !_enabled];
      return YES;
    }

  /* The client changed under us (another field, another window). */
  if (_state != NBIdle && client != _target)
    [self _commitAll];

  if (!_enabled || is_password_client(client))
    return NO;

  if (_state != NBIdle && !cmd && !alt)
    {
      NBForm form = form_for_key(c, ctrl);
      if (form != NBFormNone)
	{
	  [self _applyForm: form];
	  [self _refresh];
	  return YES;
	}
    }
  if (form_for_key(c, NO) == NBFormNone)
    _lastForm = NBFormNone;

  /* Shortcuts and menu keys go through; finish the composition first. */
  if (ctrl || cmd || alt)
    {
      if (_state != NBIdle)
	[self _commitAll];
      return NO;
    }

  switch (_state)
    {
    case NBConverting:
      {
	NBSegment *seg = [_segments objectAtIndex: _focus];
	NSInteger n = (NSInteger)[[seg candidates] count];
	if (c == ' ' || c == NSDownArrowFunctionKey || c == NSUpArrowFunctionKey
	    || c == NSTabCharacter)
	  {
	    /* The first press opens the list; every press moves in it. */
	    [self _completeFocused];
	    n = (NSInteger)[[seg candidates] count];
	    _showList = YES;
	    NSInteger step = (c == NSUpArrowFunctionKey || (c == ' ' && shift)) ? -1 : 1;
	    if (n > 0)
	      [seg setIndex: ([seg index] + step + n) % n];
	    [self _refresh];
	    return YES;
	  }
	if (c == NSRightArrowFunctionKey || c == NSLeftArrowFunctionKey)
	  {
	    if (shift)
	      [self _resizeFocusedBy: (c == NSRightArrowFunctionKey) ? 1 : -1];
	    else
	      {
		NSInteger f = _focus + ((c == NSRightArrowFunctionKey) ? 1 : -1);
		if (f >= 0 && f < (NSInteger)[_segments count])
		  _focus = f;
		_showList = NO;
	      }
	    [self _refresh];
	    return YES;
	  }
	if (c == NSCarriageReturnCharacter || c == NSEnterCharacter)
	  {
	    [self _commitConversion];
	    return YES;
	  }
	if (c == 0x1b)
	  {
	    if (_showList)
	      {
		_showList = NO;
		[self _refresh];
	      }
	    else
	      {
		_liveOff = YES;		/* the reading, in kana */
		[self _backToReading];
	      }
	    return YES;
	  }
	if (c == NSDeleteCharacter || c == NSBackspaceCharacter)
	  {
	    [self _backToReading];
	    return YES;
	  }
	if (_showList && c >= '1' && c <= '9')
	  {
	    NSInteger i = ([seg index] / 9) * 9 + (c - '1');
	    if (i < n)
	      {
		[seg setIndex: i];
		_showList = NO;
		if (_focus + 1 < (NSInteger)[_segments count])
		  _focus++;
		[self _refresh];
	      }
	    return YES;
	  }
	if (is_typing_char(t))
	  {
	    /* Typing on commits the conversion and starts the next reading. */
	    [self _commitConversion];
	    [self _beginWithClient: client];
	    [self _type: t];
	    [self _updateLive];
	    [self _refresh];
	    return YES;
	  }
	[self _commitAll];
	return NO;
      }

    case NBComposing:
      if (is_typing_char(t))
	{
	  [self _type: t];
	  [self _updateLive];
	  [self _refresh];
	  return YES;
	}
      if (c == ' ')
	{
	  [self _convert];
	  [self _refresh];
	  return YES;
	}
      if (c == NSCarriageReturnCharacter || c == NSEnterCharacter)
	{
	  [self _finishReading];
	  [self _commitString: [self _composingString]];
	  return YES;
	}
      if (c == NSDeleteCharacter || c == NSBackspaceCharacter)
	{
	  [_romaji deleteBackward];
	  if ([_romaji isEmpty])
	    [self _cancel];
	  else
	    {
	      [self _updateLive];
	      [self _refresh];
	    }
	  return YES;
	}
      if (c == 0x1b)
	{
	  /* Converted while typing: the kana first. */
	  if (![[self _composingString] isEqualToString: [_romaji displayString]])
	    {
	      _liveOff = YES;
	      [self _refresh];
	      return YES;
	    }
	  [self _cancel];
	  return YES;
	}
      /* Arrows, Tab...: commit, then let the key act. */
      [self _commitAll];
      return NO;

    case NBIdle:
      /* Space in Japanese mode: full width as set (Shift gives the
	 other). */
      if (c == ' ' && [client respondsToSelector: @selector(insertText:)])
	{
	  [client insertText: (_fullWidthSpace != shift) ? @"\u3000" : @" "];
	  return YES;
	}
      if (is_typing_char(t) && [client respondsToSelector: @selector(insertText:)])
	{
	  [self _beginWithClient: client];
	  [self _type: t];
	  [self _refresh];
	  return YES;
	}
      return NO;
    }
  return NO;
}

- (void) handleKeyboardEvents: (NSArray *)eventArray client: (id)client
{
  for (NSEvent *e in eventArray)
    {
      if ([e type] == NSKeyDown && [self _handleKey: e client: client])
	continue;
      [super handleKeyboardEvents: [NSArray arrayWithObject: e] client: client];
    }
}

@end
