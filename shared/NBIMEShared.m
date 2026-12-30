#import "NBIMEShared.h"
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
    [NSNumber numberWithBool: YES], @"Zenzai",
    @"small", @"ZenzaiModel",
    [NSNumber numberWithInteger: NBIMEPunctuationJapanese], @"Punctuation",
    [NSNumber numberWithBool: YES], @"FullWidthSpace",
    [NSNumber numberWithBool: NO], @"StartInJapanese",
    [NSNumber numberWithBool: NO], @"LiveConversion",
    [NSNumber numberWithBool: YES], @"CommandTap",
    [NSNumber numberWithBool: YES], @"Learning",
    @"ctrl-space", @"ToggleKey",
    NBIMEDefaultExcludedApps(), @"ExcludedApps", nil];
  [s addEntriesFromDictionary: saved_settings()];
  /* What there is of the engine chosen: Mozc took anthy's place, and one
     that isn't installed gives way to one that is. */
  NSString *engine = [s objectForKey: @"Engine"];
  if (![NBIMEEngines() containsObject: engine])
    engine = @"mozc";
  if (!NBIMEEngineInstalled(engine))
    for (NSString *other in NBIMEEngines())
      if (NBIMEEngineInstalled(other))
	{
	  engine = other;
	  break;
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

NSString *
NBIMEZenzaiState(void)
{
  NSString *r = NBIMEEngineRequest(@"azookey", @"STATUS");
  NSRange eq = [r rangeOfString: @"zenzai="];
  return eq.location == NSNotFound ? nil : [r substringFromIndex: NSMaxRange(eq)];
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
  return engines_dir() != nil;
}

NSArray *
NBIMEEngines(void)
{
  return [NSArray arrayWithObjects: @"mozc", @"azookey", @"shunti", nil];
}

BOOL
NBIMEEngineInstalled(NSString *engine)
{
  return [[NSFileManager defaultManager] isExecutableFileAtPath:
    [NBIMEProgramDir() stringByAppendingPathComponent:
      [@"bin/nbime-" stringByAppendingString: engine]]];
}

BOOL
NBIMERunStartScript(NSString *arg)
{
  NSString *script = [NBIMEProgramDir() stringByAppendingPathComponent:
					  @"bin/nbime-start.sh"];
  if (![[NSFileManager defaultManager] isExecutableFileAtPath: script])
    return NO;
  [NSTask launchedTaskWithLaunchPath: @"/bin/sh"
			   arguments: [NSArray arrayWithObjects: script, arg, nil]];
  return YES;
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
