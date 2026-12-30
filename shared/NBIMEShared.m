#import "NBIMEShared.h"
#import <AppKit/NSEvent.h>	/* the function keys' codes */
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

NSString * const NBIMEDomain = @"org.nextbsd.NBInputMethod";
NSString * const NBIMEStateNotification = @"org.nextbsd.NBInputMethod.state";
NSString * const NBIMESetEngineRequest = @"org.nextbsd.NBInputMethod.setEngine";
NSString * const NBIMESetEnabledRequest = @"org.nextbsd.NBInputMethod.setEnabled";
NSString * const NBIMEQueryRequest = @"org.nextbsd.NBInputMethod.query";
NSString * const NBIMESettingsChanged = @"org.nextbsd.NBInputMethod.settingsChanged";

NSString * const NBIMETurnedOnKey = @"TurnedOn";

NSString * const NBIMEDockExtraIdentifier = @"org.nextbsd.dockextra.nbime";
NSString * const NBIMEDockSetExtraHidden = @"org.nextbsd.Dock.SetExtraHidden";
NSString * const NBIMEDockExtrasChanged = @"org.nextbsd.Dock.ExtrasChanged";

#ifndef NBIME_BUNDLE
#define NBIME_BUNDLE [NSBundle mainBundle]
#endif

NSString *
NBIMEString(NSString *key)
{
  return [NBIME_BUNDLE localizedStringForKey: key value: @"" table: nil];
}

NSString *
NBIMEPunctuationComma(NSInteger style)
{
  return (style == NBIMEPunctuationFullWidth || style == NBIMEPunctuationMixed1)
    ? @"，" : @"、";
}

NSString *
NBIMEPunctuationPeriod(NSInteger style)
{
  return (style == NBIMEPunctuationFullWidth || style == NBIMEPunctuationMixed2)
    ? @"．" : @"。";
}

/* The settings file. Read and written here directly, not through
   NSUserDefaults: GNUstep's keeps another domain as it first read it, so
   one process wouldn't see another's change (and could write its stale
   copy back over it). */
static NSString *
settings_path(void)
{
  NSString *dir = [[NSSearchPathForDirectoriesInDomains(NSLibraryDirectory,
							 NSUserDomainMask, YES)
		     firstObject] stringByAppendingPathComponent: @"Preferences"];
  return [dir stringByAppendingPathComponent:
		[NBIMEDomain stringByAppendingPathExtension: @"plist"]];
}

static NSDictionary *
saved_settings(void)
{
  NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile: settings_path()];
  return d ? d : [NSDictionary dictionary];
}

NSDictionary *
NBIMESettings(void)
{
  NSMutableDictionary *s = [NSMutableDictionary dictionaryWithObjectsAndKeys:
    @"mozc", @"Engine",
    [NSNumber numberWithInteger: NBIMEPunctuationJapanese], @"Punctuation",
    [NSNumber numberWithBool: YES], @"FullWidthSpace",
    [NSNumber numberWithBool: NO], @"StartInJapanese",
    [NSNumber numberWithBool: NO], @"LiveConversion",
    [NSNumber numberWithBool: YES], @"CommandTap",
    [NSNumber numberWithBool: YES], @"Learning",
    @"ctrl-space", @"ToggleKey",
    @"windows", @"KeyStyle",
    NBIMEDefaultExcludedApps(), @"ExcludedApps", nil];
  [s addEntriesFromDictionary: saved_settings()];
  /* What there is of the engine chosen (nbime-start.sh does the same). */
  NSString *engine = [s objectForKey: @"Engine"];
  if (!NBIMEEngineInstalled(engine))
    engine = @"mozc";
  if (!NBIMEEngineInstalled(engine))
    {
      NSArray *names = [NBIMEEngines() sortedArrayUsingSelector: @selector(compare:)];
      if ([names count] > 0)
	engine = [names objectAtIndex: 0];
    }
  [s setObject: engine forKey: @"Engine"];
  return s;
}

NSArray *
NBIMEDefaultExcludedApps(void)
{
  return [NSArray arrayWithObjects: @"Dock", @"WorkspaceBackground", nil];
}

BOOL
NBIMEExcludedHere(void)
{
  /* Not in root's processes, the login window among them. */
  if (geteuid() == 0)
    return YES;
  id list = NBIMESetting(@"ExcludedApps");
  NSString *me = [[NSProcessInfo processInfo] processName];
  if ([list isKindOfClass: [NSArray class]] && [list containsObject: me])
    return YES;
  /* NextBSD's Terminal reads keys itself; ours (terminal/, in
     ~/Applications) takes input methods. */
  Class tv = NSClassFromString(@"TerminalView");
  return [me isEqual: @"Terminal"] && tv != Nil
    && ![tv instancesRespondToSelector: @selector(setMarkedText:selectedRange:)];
}

id
NBIMESetting(NSString *key)
{
  return [NBIMESettings() objectForKey: key];
}

void
NBIMESetSetting(NSString *key, id value)
{
  NSMutableDictionary *s = [NSMutableDictionary dictionaryWithDictionary: saved_settings()];
  [s setObject: value forKey: key];
  [[NSFileManager defaultManager]
    createDirectoryAtPath: [settings_path() stringByDeletingLastPathComponent]
    withIntermediateDirectories: YES attributes: nil error: NULL];
  if (![s writeToFile: settings_path() atomically: YES])
    NSLog(@"NBInputMethod: can't write %@", settings_path());
  [[NSDistributedNotificationCenter defaultCenter]
    postNotificationName: NBIMESettingsChanged object: nil
		userInfo: [NSDictionary dictionaryWithObject: key forKey: @"Key"]
      deliverImmediately: YES];
}

/* ------------------------------------------------------------------ */
/* On or off for this user                                             */

static NSString * const BundlesKey = @"GSAppKitUserBundles";
static NSString * const IMEBundle = @"NBInputMethod.bundle";

static NSArray *
bundle_list(id value)
{
  return [value isKindOfClass: [NSArray class]] ? value : nil;
}

static BOOL
has_ime(NSArray *list)
{
  for (id path in list)
    if ([path isKindOfClass: [NSString class]]
	&& [[path lastPathComponent] isEqual: IMEBundle])
      return YES;
  return NO;
}

/* The user's own list, and the system's (GlobalDefaults), which counts
   only when the user has none. Not -objectForKey:, which would also see
   this app's own domain and its arguments. */
static NSArray *
user_bundles(void)
{
  NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
  [d synchronize];
  return bundle_list([[d persistentDomainForName: NSGlobalDomain]
		       objectForKey: BundlesKey]);
}

static NSArray *
system_bundles(void)
{
  return bundle_list([[[NSUserDefaults standardUserDefaults]
			volatileDomainForName: @"GSConfigDomain"]
		       objectForKey: BundlesKey]);
}

BOOL
NBIMETurnedOn(void)
{
  NSArray *user = user_bundles();
  return has_ime(user != nil ? user : system_bundles());
}

/* The IME's bundle: the user's, then /Local's, then the system's. */
static NSString *
ime_bundle_path(void)
{
  for (NSString *dir in NSSearchPathForDirectoriesInDomains(NSLibraryDirectory,
							     NSAllDomainsMask, YES))
    {
      NSString *path = [[dir stringByAppendingPathComponent: @"Bundles"]
			 stringByAppendingPathComponent: IMEBundle];
      if ([[NSFileManager defaultManager] fileExistsAtPath: path])
	return path;
    }
  return nil;
}

BOOL
NBIMESetTurnedOn(BOOL on)
{
  NSString *path = ime_bundle_path();
  if (on && path == nil)
    return NO;
  NSArray *user = user_bundles(), *system = system_bundles();
  if (on != has_ime(user != nil ? user : system))
    {
      NSMutableArray *list = [NSMutableArray array];
      for (id p in (user != nil ? user : system))
	if (!has_ime([NSArray arrayWithObject: p]))
	  [list addObject: p];
      if (on)
	[list addObject: path];
      NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
      NSMutableDictionary *global = [NSMutableDictionary dictionaryWithDictionary:
				       [d persistentDomainForName: NSGlobalDomain]];
      /* An empty list only where it has to hide the system's. */
      if ([list count] == 0 && [system count] == 0)
	[global removeObjectForKey: BundlesKey];
      else
	[global setObject: list forKey: BundlesKey];
      [d setPersistentDomain: global forName: NSGlobalDomain];
      if (![d synchronize])
	return NO;
    }
  NBIMERunStartScript(on ? nil : @"stop");
  [[NSDistributedNotificationCenter defaultCenter]
    postNotificationName: NBIMESettingsChanged object: nil
		userInfo: [NSDictionary dictionaryWithObjectsAndKeys:
					  NBIMETurnedOnKey, @"Key",
					[NSNumber numberWithBool: on], @"Value", nil]
      deliverImmediately: YES];
  return YES;
}

NSString *
NBIMEEngineRequest(NSString *engine, NSString *line)
{
  struct sockaddr_un sa;
  memset(&sa, 0, sizeof sa);
  sa.sun_family = AF_UNIX;
  snprintf(sa.sun_path, sizeof sa.sun_path, "/tmp/nbime-%u/%s.sock",
	   (unsigned)getuid(), [engine UTF8String]);
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0)
    return nil;
  struct timeval tv = { 1, 0 };
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
  int one = 1;
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
  if (connect(fd, (struct sockaddr *)&sa, sizeof sa) != 0)
    {
      close(fd);
      return nil;
    }
  NSData *req = [[line stringByAppendingString: @"\n"] dataUsingEncoding: NSUTF8StringEncoding];
  if (write(fd, [req bytes], [req length]) != (ssize_t)[req length])
    {
      close(fd);
      return nil;
    }
  char buf[256];
  size_t n = 0;
  while (n < sizeof buf - 1)
    {
      ssize_t r = read(fd, buf + n, 1);
      if (r <= 0 || buf[n] == '\n')
	break;
      n++;
    }
  close(fd);
  buf[n] = '\0';
  return n > 0 ? [NSString stringWithUTF8String: buf] : nil;
}

/* The first folder with the engines in it, or nil. */
static NSString *
engines_dir(void)
{
  NSArray *dirs = [NSArray arrayWithObjects:
    [NSHomeDirectory() stringByAppendingPathComponent: @"Library/NBIME"],
    @"/Local/Library/NBIME", @"/usr/local/lib/nbime", nil];
  for (NSString *dir in dirs)
    if ([[NSFileManager defaultManager] isExecutableFileAtPath:
	   [dir stringByAppendingPathComponent: @"bin/nbime-start.sh"]])
      return dir;
  return nil;
}

NSString *
NBIMEProgramDir(void)
{
  NSString *dir = engines_dir();
  return dir != nil ? dir : @"/usr/local/lib/nbime";
}

BOOL
NBIMEEnginesInstalled(void)
{
  return engines_dir() != nil && [NBIMEEngines() count] > 0;
}

/* The folders of engines: the user's own first. */
static NSArray *
engine_folders(void)
{
  NSString *own = [NSHomeDirectory() stringByAppendingPathComponent: @"Library/NBIME/engines"];
  NSString *all = [NBIMEProgramDir() stringByAppendingPathComponent: @"engines"];
  return [own isEqualToString: all] ? [NSArray arrayWithObject: own]
				    : [NSArray arrayWithObjects: own, all, nil];
}

/* The engine's folder, or nil. */
static NSString *
engine_folder(NSString *engine)
{
  if (![engine isKindOfClass: [NSString class]] || [engine length] == 0)
    return nil;
  /* A name, not a path. */
  for (NSUInteger i = 0; i < [engine length]; i++)
    {
      unichar c = [engine characterAtIndex: i];
      if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-'))
	return nil;
    }
  NSFileManager *fm = [NSFileManager defaultManager];
  for (NSString *dir in engine_folders())
    {
      NSString *path = [dir stringByAppendingPathComponent: engine];
      if ([fm isExecutableFileAtPath: [path stringByAppendingPathComponent: @"start"]]
	  && [fm isReadableFileAtPath: [path stringByAppendingPathComponent: @"engine.plist"]])
	return path;
    }
  return nil;
}

static NSString *
engine_file(NSString *engine, NSString *file)
{
  return [engine_folder(engine) stringByAppendingPathComponent: file];
}

BOOL
NBIMEEngineInstalled(NSString *engine)
{
  return engine_folder(engine) != nil;
}

BOOL
NBIMEEngineIsOwn(NSString *engine)
{
  return [engine_folder(engine) hasPrefix: [NSHomeDirectory() stringByAppendingString: @"/"]];
}

NSDictionary *
NBIMEEngineInfo(NSString *engine)
{
  NSString *file = engine_file(engine, @"engine.plist");
  NSDictionary *d = file ? [NSDictionary dictionaryWithContentsOfFile: file] : nil;
  return d ? d : [NSDictionary dictionary];
}

static NSInteger
by_order(id a, id b, void *infos)
{
  NSDictionary *d = (__bridge NSDictionary *)infos;
  NSInteger x = [[[d objectForKey: a] objectForKey: @"Order"] integerValue];
  NSInteger y = [[[d objectForKey: b] objectForKey: @"Order"] integerValue];
  return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : [a compare: b];
}

NSArray *
NBIMESortedEngines(NSDictionary *infos)
{
  return [[infos allKeys] sortedArrayUsingFunction: by_order context: (__bridge void *)infos];
}

NSArray *
NBIMEEngines(void)
{
  NSMutableSet *names = [NSMutableSet set];
  for (NSString *dir in engine_folders())
    [names addObjectsFromArray: [[NSFileManager defaultManager] contentsOfDirectoryAtPath: dir
										   error: NULL]];
  NSMutableDictionary *infos = [NSMutableDictionary dictionary];
  for (NSString *name in names)
    {
      if (!NBIMEEngineInstalled(name))
	continue;
      NSDictionary *info = NBIMEEngineInfo(name);
      /* Another Type is for a newer version than this. */
      if ([[info objectForKey: @"Type"] isEqual: @"converter"])
	[infos setObject: info forKey: name];
    }
  return NBIMESortedEngines(infos);
}

NSString *
NBIMEEngineText(id text)
{
  if ([text isKindOfClass: [NSDictionary class]])
    {
      /* The language of this bundle's own texts. */
      id t = [text objectForKey: NBIMEString(@"en")];
      text = t ? t : [text objectForKey: @"en"];
    }
  return [text isKindOfClass: [NSString class]] ? text : @"";
}

NSString *
NBIMEEngineName(NSString *engine)
{
  NSString *name = NBIMEEngineText([NBIMEEngineInfo(engine) objectForKey: @"Name"]);
  return [name length] > 0 ? name : engine;
}

NSString *
NBIMEEngineSummary(NSString *engine)
{
  return NBIMEEngineText([NBIMEEngineInfo(engine) objectForKey: @"Summary"]);
}

NSInteger
NBIMEEngineMemory(NSString *engine)
{
  id m = [NBIMEEngineInfo(engine) objectForKey: @"Memory"];
  return [m respondsToSelector: @selector(integerValue)] ? [m integerValue] : 0;
}

/* The settings everyone shares: not an engine's to change. */
static BOOL
shared_key(NSString *key)
{
  return [[NSArray arrayWithObjects: @"Engine", @"Punctuation", @"FullWidthSpace",
		   @"StartInJapanese", @"LiveConversion", @"CommandTap", @"Learning",
		   @"ToggleKey", @"KeyStyle", @"ExcludedApps", nil] containsObject: key];
}

NSArray *
NBIMEEngineOptions(NSString *engine)
{
  NSMutableArray *out = [NSMutableArray array];
  id options = [NBIMEEngineInfo(engine) objectForKey: @"Options"];
  if (![options isKindOfClass: [NSArray class]])
    return out;
  for (NSDictionary *o in options)
    {
      if (![o isKindOfClass: [NSDictionary class]])
	continue;
      NSString *key = [o objectForKey: @"Key"], *type = [o objectForKey: @"Type"];
      if (![key isKindOfClass: [NSString class]] || shared_key(key))
	continue;
      if ([type isEqual: @"switch"])
	[out addObject: o];
      else if ([type isEqual: @"choice"]
	       && [[o objectForKey: @"Choices"] isKindOfClass: [NSArray class]])
	{
	  NSMutableArray *there = [NSMutableArray array];
	  for (NSDictionary *c in [o objectForKey: @"Choices"])
	    {
	      if (![c isKindOfClass: [NSDictionary class]]
		  || ![[c objectForKey: @"Value"] isKindOfClass: [NSString class]])
		continue;
	      NSString *file = [c objectForKey: @"File"];
	      if (file == nil || [[NSFileManager defaultManager]
				   fileExistsAtPath: engine_file(engine, file)])
		[there addObject: c];
	    }
	  if ([there count] == 0)
	    continue;
	  NSMutableDictionary *usable = [NSMutableDictionary dictionaryWithDictionary: o];
	  [usable setObject: there forKey: @"Choices"];
	  [out addObject: usable];
	}
    }
  return out;
}

id
NBIMEEngineOptionValue(NSDictionary *option)
{
  id v = [saved_settings() objectForKey: [option objectForKey: @"Key"]];
  if (v == nil)
    v = [option objectForKey: @"Default"];
  if ([[option objectForKey: @"Type"] isEqual: @"switch"])
    return [NSNumber numberWithBool: [v boolValue]];
  NSArray *values = [[option objectForKey: @"Choices"] valueForKey: @"Value"];
  return [values containsObject: v] ? v : [values objectAtIndex: 0];
}

void
NBIMESetEngineOption(NSString *engine, NSDictionary *option, id value)
{
  NBIMESetSetting([option objectForKey: @"Key"], value);
  NSString *request = [option objectForKey: @"Request"];
  if ([request isKindOfClass: [NSString class]])
    {
      NSString *v = [value isKindOfClass: [NSString class]] ? value
	: [value boolValue] ? @"on" : @"off";
      NBIMEEngineRequest(engine, [request stringByReplacingOccurrencesOfString: @"%@"
								     withString: v]);
    }
  else if (NBIMETurnedOn())
    NBIMERunStartScript(@"restart");
}

static NSTask *
start_script_task(NSArray *args)
{
  NSString *script = [NBIMEProgramDir() stringByAppendingPathComponent:
					  @"bin/nbime-start.sh"];
  if (![[NSFileManager defaultManager] isExecutableFileAtPath: script])
    return nil;
  NSTask *task = [NSTask new];
  [task setLaunchPath: @"/bin/sh"];
  [task setArguments: [[NSArray arrayWithObject: script] arrayByAddingObjectsFromArray: args]];
  return task;
}

/* The setting and the apps move to `engine`. */
static void
move_to_engine(NSString *engine)
{
  NBIMESetSetting(@"Engine", engine);
  [[NSDistributedNotificationCenter defaultCenter]
    postNotificationName: NBIMESetEngineRequest object: nil
		userInfo: [NSDictionary dictionaryWithObject: engine forKey: @"Engine"]
      deliverImmediately: YES];
}

void
NBIMEChooseEngine(NSString *engine, void (^done)(BOOL ok))
{
  if (!NBIMEEngineInstalled(engine))
    {
      done(NO);
      return;
    }
  /* No servers for someone who doesn't use Japanese input. */
  if (!NBIMETurnedOn())
    {
      move_to_engine(engine);
      done(YES);
      return;
    }
  NSTask *task = start_script_task([NSArray arrayWithObjects: @"ready", engine, nil]);
  if (task == nil)
    {
      done(NO);
      return;
    }
  /* With a block: a class to observe with would be there twice in the Dock,
     which loads both the IME and the extra. */
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  __block id observer = nil;
  observer = [[NSNotificationCenter defaultCenter]
    addObserverForName: NSTaskDidTerminateNotification object: task
		 queue: nil		/* here: NSTask posts it on this thread */
	    usingBlock: ^(NSNotification *n) {
      [[NSNotificationCenter defaultCenter] removeObserver: observer];
      observer = nil;
      BOOL ok = [task terminationStatus] == 0;
      if (ok)
	{
	  move_to_engine(engine);
	  NBIMERunStartScript(@"only");
	}
      done(ok);
    }];
#pragma clang diagnostic pop
  [task launch];
}

BOOL
NBIMERunStartScript(NSString *arg)
{
  NSTask *task = start_script_task(arg ? [NSArray arrayWithObject: arg] : [NSArray array]);
  [task launch];
  return task != nil;
}

BOOL
NBIMEDockExtraShown(void)
{
  NSString *dock = [[settings_path() stringByDeletingLastPathComponent]
		     stringByAppendingPathComponent: @"Dock.plist"];
  NSArray *hidden = [[NSDictionary dictionaryWithContentsOfFile: dock]
		      objectForKey: @"DockExtrasHidden"];
  return ![hidden containsObject: NBIMEDockExtraIdentifier];
}

void
NBIMESetDockExtraShown(BOOL shown)
{
  /* The Dock shows or hides it at once and saves its list
     (DockExtrasSettings.h). */
  [[NSDistributedNotificationCenter defaultCenter]
    postNotificationName: NBIMEDockSetExtraHidden object: nil
		userInfo: [NSDictionary dictionaryWithObjectsAndKeys:
					  NBIMEDockExtraIdentifier, @"identifier",
					[NSNumber numberWithBool: !shown], @"hidden", nil]
      deliverImmediately: YES];
}

/* ------------------------------------------------------------------ */
/* User dictionary and learning                                        */

static NSString *
nbime_dir(void)
{
  return [NSHomeDirectory() stringByAppendingPathComponent: @"Library/NBIME"];
}

NSArray *
NBIMEUserDictKinds(void)
{
  return [NSArray arrayWithObjects: @"名詞", @"人名", @"地名", nil];
}

static NSString *
userdict_path(void)
{
  return [nbime_dir() stringByAppendingPathComponent: @"userdict.tsv"];
}

static NSString *
tsv_field(NSString *s)
{
  s = [s stringByReplacingOccurrencesOfString: @"\t" withString: @" "];
  s = [s stringByReplacingOccurrencesOfString: @"\n" withString: @" "];
  return [s stringByTrimmingCharactersInSet:
	      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

NSArray *
NBIMEUserDictEntries(void)
{
  NSString *text = [NSString stringWithContentsOfFile: userdict_path()
					     encoding: NSUTF8StringEncoding
						error: NULL];
  NSMutableArray *out = [NSMutableArray array];
  for (NSString *line in [text componentsSeparatedByString: @"\n"])
    {
      NSArray *f = [line componentsSeparatedByString: @"\t"];
      if ([f count] < 2 || [line hasPrefix: @"#"]
	  || [[f objectAtIndex: 0] length] == 0 || [[f objectAtIndex: 1] length] == 0)
	continue;
      NSString *kind = [f count] > 2 ? [f objectAtIndex: 2] : @"名詞";
      if (![NBIMEUserDictKinds() containsObject: kind])
	kind = @"名詞";
      [out addObject: [NSDictionary dictionaryWithObjectsAndKeys:
				      [f objectAtIndex: 0], @"Reading",
				    [f objectAtIndex: 1], @"Word", kind, @"Kind", nil]];
    }
  return out;
}

BOOL
NBIMESetUserDictEntries(NSArray *entries)
{
  NSMutableString *text = [NSMutableString stringWithString:
    @"# NBInputMethod user dictionary: reading<TAB>word<TAB>kind (名詞 人名 地名)\n"];
  for (NSDictionary *e in entries)
    {
      NSString *r = tsv_field([e objectForKey: @"Reading"]);
      NSString *w = tsv_field([e objectForKey: @"Word"]);
      NSString *k = [e objectForKey: @"Kind"];
      if ([r length] == 0 || [w length] == 0)
	continue;
      [text appendFormat: @"%@\t%@\t%@\n", r, w, k ? k : @"名詞"];
    }
  [[NSFileManager defaultManager] createDirectoryAtPath: nbime_dir()
			    withIntermediateDirectories: YES attributes: nil error: NULL];
  BOOL ok = [text writeToFile: userdict_path() atomically: YES
		     encoding: NSUTF8StringEncoding error: NULL];
  for (NSString *engine in NBIMEEngines())
    NBIMEEngineRequest(engine, @"USERDICT");
  return ok;
}

NSString *
NBIMELearningPath(void)
{
  return [nbime_dir() stringByAppendingPathComponent: @"learning.plist"];
}

void
NBIMEResetLearning(void)
{
  [[NSFileManager defaultManager] removeItemAtPath: NBIMELearningPath() error: NULL];
}

NSArray *
NBIMEToggleKeys(void)
{
  return [NSArray arrayWithObjects: @"ctrl-space", @"ctrl-shift-space",
		  @"alt-grave", @"none", nil];
}

NSString *
NBIMEToggleKeyName(NSString *key)
{
  if ([key isEqual: @"ctrl-shift-space"])
    return @"Ctrl+Shift+Space";
  if ([key isEqual: @"alt-grave"])
    return @"Alt+`";
  if ([key isEqual: @"none"])
    return NBIMEString(@"none");
  return @"Ctrl+Space";
}

NSString *
NBIMECurrentToggleKeyName(void)
{
  return NBIMEToggleKeyName(NBIMESetting(@"ToggleKey"));
}

/* ------------------------------------------------------------------ */
/* Key styles                                                          */

enum { Composing = 1, Converting = 2, Both = 3 };

typedef struct {
  unichar c;		/* with Control */
  int states;
  unichar key;		/* stands for */
  BOOL shift;		/* Shift with it */
  BOOL shifted;		/* only with Shift down, not to be listed */
} ControlKey;

static const ControlKey windows_keys[] = {
  { 'u', Both, NSF6FunctionKey }, { 'i', Both, NSF7FunctionKey },
  { 'o', Both, NSF8FunctionKey }, { 'p', Both, NSF9FunctionKey },
  { 't', Both, NSF10FunctionKey }, { 0 }
};

/* Apple's Japanese input, and Mozc's kotoeri table. ':' is Shift-; on a US
   keyboard, whose events have the key without Shift. */
static const ControlKey macos_keys[] = {
  { ';', Both, NSF10FunctionKey, NO, YES },
  { 'j', Both, NSF6FunctionKey }, { 'k', Both, NSF7FunctionKey },
  { ';', Both, NSF8FunctionKey }, { 'l', Both, NSF9FunctionKey },
  { ':', Both, NSF10FunctionKey }, { '\'', Both, NSF10FunctionKey },
  { 'n', Converting, NSDownArrowFunctionKey }, { 'p', Converting, NSUpArrowFunctionKey },
  { 'b', Converting, NSLeftArrowFunctionKey }, { 'f', Converting, NSRightArrowFunctionKey },
  { 'i', Converting, NSLeftArrowFunctionKey, YES },
  { 'o', Converting, NSRightArrowFunctionKey, YES },
  { 'm', Both, '\r' }, { 'h', Both, 0x7f }, { 'g', Both, 0x1b }, { 0 }
};

static const ControlKey *
control_keys(NSString *style)
{
  return [style isEqual: @"macos"] ? macos_keys : windows_keys;
}

NSArray *
NBIMEKeyStyles(void)
{
  return [NSArray arrayWithObjects: @"windows", @"macos", nil];
}

NSString *
NBIMEKeyStyleName(NSString *style)
{
  return [style isEqual: @"macos"] ? NBIMEString(@"macOS style") : NBIMEString(@"Windows style");
}

unichar
NBIMEKeyForControl(NSString *style, unichar c, BOOL *shift, BOOL converting)
{
  for (const ControlKey *k = control_keys(style); k->c != 0; k++)
    if (k->c == c && (k->states & (converting ? Converting : Composing))
	&& (!k->shifted || *shift))
      {
	*shift = k->shift;
	return k->key;
      }
  return 0;
}

NSString *
NBIMEControlKeysFor(NSString *style, unichar key, BOOL shift)
{
  NSMutableArray *names = [NSMutableArray array];
  for (const ControlKey *k = control_keys(style); k->c != 0; k++)
    if (k->key == key && k->shift == shift && !k->shifted)
      [names addObject: [NSString stringWithFormat: @"Ctrl+%C",
			  (unichar)(k->c >= 'a' && k->c <= 'z' ? k->c - 'a' + 'A' : k->c)]];
  return [names count] > 0 ? [names componentsJoinedByString: @", "] : nil;
}
