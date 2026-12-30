/* catalogtest: adds an engine from this computer's catalog for the user,
   uses it, and removes it again (JICatalog). The engine must not be
   installed.
   usage: catalogtest ENGINE [keep]	keep: leave it there */
#import <Foundation/Foundation.h>
#import "NBIMEShared.h"
#import "JICatalog.h"

static int failures;

static void
check(NSString *what, BOOL ok)
{
  if (!ok)
    failures++;
  printf("%s %s\n", ok ? "OK  " : "FAIL", [what UTF8String]);
}

@interface Watcher : NSObject
@property int changes;
@end
@implementation Watcher
- (void) changed: (id)sender { _changes++; }
@end

static void
finish(JICatalog *c)
{
  NSDate *t0 = [NSDate date];
  while ([c isBusy] && -[t0 timeIntervalSinceNow] < 60)
    [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.05]];
  printf("     %.1f s: %s\n", -[t0 timeIntervalSinceNow], [[c message] UTF8String] ?: "-");
}

static BOOL
choose(NSString *engine)
{
  __block int result = -1;
  NSDate *t0 = [NSDate date];
  NBIMEChooseEngine(engine, ^(BOOL ok) { result = ok; });
  while (result < 0 && -[t0 timeIntervalSinceNow] < 25)
    [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.05]];
  return result == 1;
}

int
main(int argc, char **argv)
{
  @autoreleasepool
    {
      setvbuf(stdout, NULL, _IOLBF, 0);
      if (argc < 2)
	return 2;
      NSString *engine = [NSString stringWithUTF8String: argv[1]];
      NSString *before = NBIMESetting(@"Engine");
      check(@"there is a catalog", [JICatalog available]);
      check(@"the engine isn't here yet", !NBIMEEngineInstalled(engine));
      Watcher *w = [Watcher new];
      JICatalog *c = [[JICatalog alloc] initWithTarget: w action: @selector(changed:)];
      check(@"nothing offered before looking", [[c offers] count] == 0);
      [c find];
      check(@"looking", [c isBusy]);
      finish(c);
      printf("     offers: %s\n", [[[c offers] componentsJoinedByString: @", "] UTF8String]);
      check(@"offered", [[c offers] containsObject: engine]);
      check(@"with its size", [c sizeOf: engine] > 0);
      [c add: engine];
      check(@"busy with it", [[c busyWith] isEqual: engine]);
      finish(c);
      check(@"installed, the user's own", NBIMEEngineInstalled(engine) && NBIMEEngineIsOwn(engine));
      check(@"not offered now", ![[c offers] containsObject: engine]);
      check(@"no update for it", ![c hasUpdateFor: engine]);
      check(@"it can be used", choose(engine));
      check(@"and answers", NBIMEEngineRequest(engine, @"PING") != nil);
      [c remove: engine];
      check(@"the one in use can't be removed", ![c isBusy] && NBIMEEngineInstalled(engine));
      choose(before);
      if (argc < 3)
	{
	  [c remove: engine];
	  finish(c);
	  check(@"removed", !NBIMEEngineInstalled(engine));
	  check(@"its server is gone", NBIMEEngineRequest(engine, @"PING") == nil);
	  check(@"offered again", [[c offers] containsObject: engine]);
	}
      check(@"told of every step", w.changes >= 4);
      printf("%s\n", failures ? "FAILED" : "PASSED");
      return failures != 0;
    }
}
