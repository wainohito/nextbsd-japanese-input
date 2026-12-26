/* NBIMLoader: the bundle's principal class. GNUstep's NSApplication
   loads every bundle listed in the GSAppKitUserBundles default and
   creates an instance of its principal class; this one makes
   +[NSInputManager currentInputManager] return NBInputManager, except in
   the apps in the ExcludedApps setting (the bundle is listed in the
   global domain, so every app loads it). Without the engines installed it
   changes nothing. */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import "NBInputManager.h"
#import "NBIMEShared.h"
#include <WindowServer/WSTypes.h>

@interface NBIMLoader : NSObject
@end

static id
nb_current_input_manager(id self, SEL _cmd)
{
  return [NBInputManager sharedManager];
}

/* NextBSD's backend (libs-back, -[NextBSDServer _keyEvent:]) drops a key
   with no text, so the Japanese keys never reach an app. Take those from
   it first: they switch the IME, in whichever app has the keyboard. */
static IMP orig_key_event;
static IMP orig_pointer_event;

/* A US keyboard has none of those keys: as on a Mac with one, the left
   Command key pressed and let go alone is 英数, the right one かな
   (CommandTap). Another key or a click while it is down, or holding it,
   leaves it the Command key. */
static uint32_t tap_sym;
static NSTimeInterval tap_time;

static void
command_tap(const ws_event_t *ev)
{
  uint32_t sym = ev->u.key.keysym;
  BOOL command = sym == 0xffeb || sym == 0xffec	/* Super_L, Super_R */
    || sym == 0xffe7 || sym == 0xffe8;		/* Meta_L, Meta_R */
  NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
  if (ev->hdr.type == WS_EVENT_KEY_DOWN)
    {
      if (ev->u.key.flags & WS_KEY_REPEAT)
	return;
      if (command && tap_sym == 0)
	{
	  tap_sym = sym;
	  tap_time = now;
	}
      else
	tap_sym = 0;			/* a chord, or both Command keys */
      return;
    }
  if (command && sym == tap_sym)
    {
      tap_sym = 0;
      if (now - tap_time < 0.6 && [NBIMESetting(@"CommandTap") boolValue])
	[[NBInputManager sharedManager]
	  handleModeKeysym: (sym == 0xffeb || sym == 0xffe7) ? 0xff34 : 0xff31];
    }
}

static void
nb_pointer_event(id self, SEL _cmd, const ws_event_t *ev)
{
  tap_sym = 0;				/* Command-click */
  ((void (*)(id, SEL, const ws_event_t *))orig_pointer_event)(self, _cmd, ev);
}

static void
nb_key_event(id self, SEL _cmd, const ws_event_t *ev)
{
  if (ev != NULL
      && (ev->hdr.type == WS_EVENT_KEY_DOWN || ev->hdr.type == WS_EVENT_KEY_UP))
    command_tap(ev);
  if (ev != NULL
      && (ev->hdr.type == WS_EVENT_KEY_DOWN || ev->hdr.type == WS_EVENT_KEY_UP)
      && !(ev->u.key.modifiers & (WS_MOD_CONTROL | WS_MOD_ALT | WS_MOD_COMMAND)))
    {
      uint32_t sym = ev->u.key.keysym;
      BOOL mine = (sym >= 0xff21 && sym <= 0xff34);	/* the Japanese and
							   Korean keysyms */
      if (mine)
	{
	  if (ev->hdr.type == WS_EVENT_KEY_DOWN && !(ev->u.key.flags & WS_KEY_REPEAT))
	    [[NBInputManager sharedManager] handleModeKeysym: sym];
	  return;
	}
    }
  ((void (*)(id, SEL, const ws_event_t *))orig_key_event)(self, _cmd, ev);
}

static void
take_mode_keys(void)
{
  Class server = NSClassFromString(@"NextBSDServer");
  Method m = server ? class_getInstanceMethod(server, @selector(_keyEvent:)) : NULL;
  if (m != NULL)
    orig_key_event = method_setImplementation(m, (IMP)nb_key_event);
  m = server ? class_getInstanceMethod(server, @selector(_pointerEvent:)) : NULL;
  if (m != NULL && orig_key_event != NULL)
    orig_pointer_event = method_setImplementation(m, (IMP)nb_pointer_event);
}

@implementation NBIMLoader

- (instancetype) init
{
  if ((self = [super init]) != nil)
    {
      static BOOL done;
      if (!done && (!NBIMEEnginesInstalled() || NBIMEExcludedHere()))
	done = YES;
      if (!done)
	{
	  Method m = class_getClassMethod([NSInputManager class],
					  @selector(currentInputManager));
	  if (m != NULL)
	    method_setImplementation(m, (IMP)nb_current_input_manager);
	  take_mode_keys();
	  done = YES;
	}
    }
  return self;
}

@end
