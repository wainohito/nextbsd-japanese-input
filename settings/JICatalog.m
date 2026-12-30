#import "JICatalog.h"
#import "NBIMEShared.h"

#if defined(__aarch64__)
#define ARCH @"arm64"
#else
#define ARCH @"amd64"
#endif

static NSString *
part_path(NSString *engine)
{
  return [NSHomeDirectory() stringByAppendingPathComponent:
	   [NSString stringWithFormat: @"Library/NBIME/engines/.%@.part", engine]];
}

@implementation JICatalog
{
  __weak id _target;
  SEL _action;
  NSURL *_base;			/* the catalog's own address */
  NSDictionary *_found;		/* name -> its entry, with its File */
  NSTask *_task;
  NSString *_what;		/* catalog, add, remove */
  NSString *_engine;
  BOOL _cancelled;
  NSTimer *_timer;
  NSString *_message;
}

static NSString *
conf_file(NSString *name)
{
  return [NBIMEProgramDir() stringByAppendingPathComponent: name];
}

static NSString *
catalog_url(void)
{
  NSString *conf = conf_file(@"catalog.conf");
  NSFileManager *fm = [NSFileManager defaultManager];
  if (![fm isReadableFileAtPath: conf]
      || ![fm isReadableFileAtPath: conf_file(@"catalog.signers")]
      || ![fm isExecutableFileAtPath: conf_file(@"bin/nbime-engine.sh")])
    return nil;
  id url = [[NSDictionary dictionaryWithContentsOfFile: conf] objectForKey: @"URL"];
  return [url isKindOfClass: [NSString class]] ? url : nil;
}

+ (BOOL) available
{
  return catalog_url() != nil;
}

- (instancetype) initWithTarget: (id)target action: (SEL)action
{
  if ((self = [super init]) != nil)
    {
      _target = target;
      _action = action;
      _found = [NSDictionary dictionary];
    }
  return self;
}

- (void) _changed
{
  id target = _target;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
  [target performSelector: _action withObject: self];
#pragma clang diagnostic pop
}

- (BOOL) isBusy { return _task != nil; }
- (NSString *) busyWith { return _engine; }
- (NSString *) message { return _message; }

/* ------------------------------------------------------------------ */
/* The task                                                            */

- (void) _run: (NSArray *)args
{
  _cancelled = NO;
  _what = [args objectAtIndex: 0];
  _task = [NSTask new];
  [_task setLaunchPath: @"/bin/sh"];
  [_task setArguments: [[NSArray arrayWithObject: conf_file(@"bin/nbime-engine.sh")]
			 arrayByAddingObjectsFromArray: args]];
  [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(_ended:)
					       name: NSTaskDidTerminateNotification
					     object: _task];
  [_task launch];
  if (_engine != nil && [_what isEqualToString: @"add"])
    _timer = [NSTimer scheduledTimerWithTimeInterval: 0.5 target: self
					    selector: @selector(_progress)
					    userInfo: nil repeats: YES];
  [self _changed];
}

- (void) _progress
{
  long long size = [self sizeOf: _engine];
  long long have = [[[NSFileManager defaultManager] fileAttributesAtPath: part_path(_engine)
							    traverseLink: NO] fileSize];
  NSString *m = have < size && size > 0
    ? [NSString stringWithFormat: NBIMEString(@"Downloading %@: %d%%"), [self _nameOf: _engine],
		(int)(have * 100 / size)]
    : [NSString stringWithFormat: NBIMEString(@"Adding %@..."), [self _nameOf: _engine]];
  if ([m isEqualToString: _message])
    return;
  _message = m;
  [self _changed];
}

- (void) _ended: (NSNotification *)n
{
  [[NSNotificationCenter defaultCenter] removeObserver: self
						  name: NSTaskDidTerminateNotification
						object: _task];
  int status = [_task terminationReason] == NSTaskTerminationReasonExit
    ? [_task terminationStatus] : 1;
  NSString *what = _what, *engine = _engine, *name = engine ? [self _nameOf: engine] : nil;
  [_timer invalidate];
  _timer = nil;
  _task = nil;
  _engine = nil;
  if (_cancelled)
    _message = nil;
  else if (status == 3)
    _message = NBIMEString(@"The file is not the one its makers signed. Nothing was changed.");
  else if (status == 5)
    _message = NBIMEString(@"The list is older than the last one. Nothing was changed.");
  else if ([what isEqualToString: @"catalog"])
    {
      if (status == 0 && [self _readCatalog])
	_message = [[self offers] count] > 0 ? nil : NBIMEString(@"There are no others.");
      else
	_message = NBIMEString(@"The list can't be fetched. Check the network connection.");
    }
  else if ([what isEqualToString: @"add"])
    {
      if (status == 0)
	{
	  _message = [NSString stringWithFormat: NBIMEString(@"%@ was added."), name];
	  if ([engine isEqualToString: NBIMESetting(@"Engine")] && NBIMETurnedOn())
	    NBIMERunStartScript(@"restart");	/* updated under the server */
	}
      else
	_message = [NSString stringWithFormat:
		      status == 4 ? NBIMEString(@"%@ can't be used here. Nothing was changed.")
				  : NBIMEString(@"%@ can't be fetched. Check the network connection."), name];
    }
  else
    _message = [NSString stringWithFormat: status == 0 ? NBIMEString(@"%@ was removed.")
						       : NBIMEString(@"%@ can't be removed."), name];
  [self _changed];
}

- (void) cancel
{
  /* Not a removal: it is over in a moment. */
  if (_task == nil || [_what isEqualToString: @"remove"])
    return;
  _cancelled = YES;
  [_task terminate];
}

/* ------------------------------------------------------------------ */
/* The list                                                            */

- (void) find
{
  NSString *url = catalog_url();
  if (_task != nil || url == nil)
    return;
  _base = [NSURL URLWithString: url];
  _message = NBIMEString(@"Looking...");
  [self _run: [NSArray arrayWithObjects: @"catalog", url, conf_file(@"catalog.signers"),
		       [self _cache], nil]];
}

- (NSString *) _cache
{
  return [NSHomeDirectory() stringByAppendingPathComponent: @"Library/Caches/NBIME"];
}

/* Its signature was right; it is still read with care. */
- (BOOL) _readCatalog
{
  NSDictionary *c = [NSDictionary dictionaryWithContentsOfFile:
    [[self _cache] stringByAppendingPathComponent: @"catalog.plist"]];
  NSMutableDictionary *found = [NSMutableDictionary dictionary];
  if (![[c objectForKey: @"Engines"] isKindOfClass: [NSArray class]])
    return NO;
  for (NSDictionary *e in [c objectForKey: @"Engines"])
    {
      NSDictionary *info = [e objectForKey: @"Info"];
      if (![[e objectForKey: @"Name"] isKindOfClass: [NSString class]]
	  || ![info isKindOfClass: [NSDictionary class]]
	  || ![[info objectForKey: @"Type"] isEqual: @"converter"])
	continue;
      for (NSDictionary *f in [e objectForKey: @"Files"])
	if ([[f objectForKey: @"Arch"] isEqual: ARCH] && [f objectForKey: @"File"] != nil
	    && [f objectForKey: @"Size"] != nil && [f objectForKey: @"SHA256"] != nil)
	  [found setObject: [NSDictionary dictionaryWithObjectsAndKeys: info, @"Info", f, @"File", nil]
		    forKey: [e objectForKey: @"Name"]];
    }
  _found = found;
  return YES;
}

- (NSDictionary *) infoFor: (NSString *)engine
{
  return [[_found objectForKey: engine] objectForKey: @"Info"];
}

- (NSString *) _nameOf: (NSString *)engine
{
  NSString *name = NBIMEEngineText([[self infoFor: engine] objectForKey: @"Name"]);
  return [name length] > 0 ? name : NBIMEEngineName(engine);
}

- (long long) sizeOf: (NSString *)engine
{
  return [[[[_found objectForKey: engine] objectForKey: @"File"] objectForKey: @"Size"] longLongValue];
}

- (NSArray *) offers
{
  NSMutableDictionary *infos = [NSMutableDictionary dictionary];
  for (NSString *e in _found)
    if (!NBIMEEngineInstalled(e))
      [infos setObject: [self infoFor: e] forKey: e];
  return NBIMESortedEngines(infos);
}

- (BOOL) hasUpdateFor: (NSString *)engine
{
  id there = [[self infoFor: engine] objectForKey: @"Version"];
  return there != nil && NBIMEEngineIsOwn(engine)
    && ![there isEqual: [NBIMEEngineInfo(engine) objectForKey: @"Version"]];
}

/* ------------------------------------------------------------------ */

- (void) add: (NSString *)engine
{
  NSDictionary *f = [[_found objectForKey: engine] objectForKey: @"File"];
  if (_task != nil || f == nil)
    return;
  /* A name beside the catalog, not a way out of there. */
  NSString *file = [[f objectForKey: @"File"] lastPathComponent];
  NSURL *url = [NSURL URLWithString: file relativeToURL: _base];
  _engine = engine;
  _message = [NSString stringWithFormat: NBIMEString(@"Adding %@..."), [self _nameOf: engine]];
  [self _run: [NSArray arrayWithObjects: @"add", engine, [url absoluteString],
		       [[f objectForKey: @"Size"] description],
		       [[f objectForKey: @"SHA256"] description], nil]];
}

- (void) remove: (NSString *)engine
{
  if (_task != nil || !NBIMEEngineIsOwn(engine)
      || [engine isEqualToString: NBIMESetting(@"Engine")])
    return;
  _engine = engine;
  _message = nil;
  [self _run: [NSArray arrayWithObjects: @"remove", engine, nil]];
}

@end
