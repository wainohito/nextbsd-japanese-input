/* switchtest: changes between the engines installed (NBIMEChooseEngine):
   the new one answers, the others are stopped, and one that doesn't start
   leaves things as they were. Uses the user's own servers, and puts the
   settings back.
   usage: switchtest [BROKEN]   the name of an engine that can't start */
#import <Foundation/Foundation.h>
#import "NBIMEShared.h"

static int failures;

static void
check(NSString *what, BOOL ok)
{
  if (!ok)
    failures++;
  printf("%s %s\n", ok ? "OK  " : "FAIL", [what UTF8String]);
}

static void
wait_for(NSTimeInterval t)
{
  [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: t]];
}

static NSString *
running(void)
{
  NSMutableArray *up = [NSMutableArray array];
  for (NSString *e in NBIMEEngines())
    if (NBIMEEngineRequest(e, @"PING") != nil)
      [up addObject: e];
  return [up componentsJoinedByString: @","];
}

static int
choose(NSString *engine)
{
  __block int result = -1;
  NSDate *t0 = [NSDate date];
  NBIMEChooseEngine(engine, ^(BOOL ok) { result = ok; });
  while (result < 0 && -[t0 timeIntervalSinceNow] < 25)
    wait_for(0.05);
  printf("     %s: %.1f s\n", [engine UTF8String], -[t0 timeIntervalSinceNow]);
  return result;
}

int
main(int argc, char **argv)
{
  @autoreleasepool
    {
      setvbuf(stdout, NULL, _IOLBF, 0);
      NSString *broken = argc > 1 ? [NSString stringWithUTF8String: argv[1]] : nil;
      NSString *before = NBIMESetting(@"Engine");
      for (NSString *e in NBIMEEngines())
	{
	  printf("     %s: \"%s\", \"%s\", %ld MB, %lu options\n", [e UTF8String],
		 [NBIMEEngineName(e) UTF8String], [NBIMEEngineSummary(e) UTF8String],
		 (long)NBIMEEngineMemory(e), (unsigned long)[NBIMEEngineOptions(e) count]);
	  if ([e isEqual: broken])
	    continue;
	  check([e stringByAppendingString: @" starts"], choose(e) == 1);
	  check(@"it is the setting", [NBIMESetting(@"Engine") isEqual: e]);
	  wait_for(2.5);
	  check([NSString stringWithFormat: @"only it runs (%@)", running()], [running() isEqual: e]);
	}
      if (broken != nil)
	{
	  NSString *now = NBIMESetting(@"Engine");
	  check(@"one that can't start: told so", choose(broken) == 0);
	  check(@"the setting stays", [NBIMESetting(@"Engine") isEqual: now]);
	  check(@"the one before still runs", [running() isEqual: now]);
	}
      check(@"no such engine", choose(@"none-such") == 0);
      check(@"a path is no engine", choose(@"../engines/mozc") == 0);
      choose(before);
      wait_for(2.5);
      check(@"back", [running() isEqual: before]);
      printf("%s\n", failures ? "FAILED" : "PASSED");
      return failures != 0;
    }
}
