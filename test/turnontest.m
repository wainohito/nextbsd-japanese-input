/* turnontest: NBIMETurnedOn and NBIMESetTurnedOn against this user's real
   NSGlobalDomain, which is put back at the end. Starts and stops the
   user's engine servers, and tells running apps, as the switch does. */
#import "NBIMEShared.h"

static int failures;
static NSString * const Key = @"GSAppKitUserBundles";

static void
check(NSString *what, BOOL ok)
{
  if (!ok)
    failures++;
  printf("%s %s\n", ok ? "OK  " : "FAIL", [what UTF8String]);
}

static id
stored(NSString *key)
{
  NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
  [d synchronize];
  return [[d persistentDomainForName: NSGlobalDomain] objectForKey: key];
}

static void
store(id value)
{
  NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
  NSMutableDictionary *g = [NSMutableDictionary dictionaryWithDictionary:
			       [d persistentDomainForName: NSGlobalDomain]];
  if (value != nil)
    [g setObject: value forKey: Key];
  else
    [g removeObjectForKey: Key];
  [d setPersistentDomain: g forName: NSGlobalDomain];
  [d synchronize];
}

int
main(void)
{
  @autoreleasepool
    {
      setvbuf(stdout, NULL, _IOLBF, 0);
      NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
      id saved = [stored(Key) copy];
      NSMutableDictionary *others = [NSMutableDictionary dictionaryWithDictionary:
					[d persistentDomainForName: NSGlobalDomain]];
      [others removeObjectForKey: Key];
      BOOL system = [[[d volatileDomainForName: @"GSConfigDomain"]
		       objectForKey: Key] count] > 0;
      NSString *other = @"/System/Library/Bundles/Other.bundle";
      @try
	{
	  if (!system)
	    {
	      store(nil);
	      check(@"a user who chose nothing: off", !NBIMETurnedOn());
	      check(@"turning it off again writes nothing",
		    NBIMESetTurnedOn(NO) && stored(Key) == nil);
	    }
	  store([NSArray array]);
	  check(@"an empty list: off", !NBIMETurnedOn());
	  check(@"turn on", NBIMESetTurnedOn(YES) && NBIMETurnedOn());
	  NSArray *list = stored(Key);
	  check(@"one path, NBInputMethod.bundle", [list count] == 1
		&& [[[list lastObject] lastPathComponent] isEqual: @"NBInputMethod.bundle"]);
	  check(@"on twice: listed once", NBIMESetTurnedOn(YES) && [stored(Key) isEqual: list]);
	  check(@"turn off", NBIMESetTurnedOn(NO) && !NBIMETurnedOn());
	  check(@"off: the key is gone", system || stored(Key) == nil);

	  store([NSArray arrayWithObject: other]);
	  check(@"another bundle listed: off", !NBIMETurnedOn());
	  NBIMESetTurnedOn(YES);
	  list = stored(Key);
	  check(@"on: the other one stays, first", [list count] == 2
		&& [[list objectAtIndex: 0] isEqual: other] && NBIMETurnedOn());
	  NBIMESetTurnedOn(NO);
	  check(@"off: the other one stays",
		[stored(Key) isEqual: [NSArray arrayWithObject: other]]);

	  NSMutableDictionary *now = [NSMutableDictionary dictionaryWithDictionary:
					[d persistentDomainForName: NSGlobalDomain]];
	  [now removeObjectForKey: Key];
	  check(@"the user's other settings are untouched", [now isEqual: others]);
	}
      @finally
	{
	  store(saved);
	  NBIMERunStartScript(NBIMETurnedOn() ? nil : @"stop");
	}
      check(@"put back", saved == nil ? stored(Key) == nil : [stored(Key) isEqual: saved]);
      printf("%s (%d failures)\n", failures ? "FAILED" : "PASSED", failures);
      return failures ? 1 : 0;
    }
}
