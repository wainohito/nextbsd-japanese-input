#import "NBLiveConverter.h"
#import "NBEngineClient.h"
#import <AppKit/AppKit.h>

@implementation NBLiveConverter
{
  NSString *_engine;
  __weak id _target;
  SEL _action;
  NSCondition *_lock;		/* for the next three */
  NSDictionary *_next;
  BOOL _started, _stopped;
}

- (instancetype) initWithEngine: (NSString *)engine target: (id)target action: (SEL)action
{
  if ((self = [super init]) != nil)
    {
      _engine = [engine copy];
      _target = target;
      _action = action;
      _lock = [NSCondition new];
    }
  return self;
}

- (void) convert: (NSDictionary *)request
{
  [_lock lock];
  _next = request;
  if (!_started)
    {
      _started = YES;
      [NSThread detachNewThreadSelector: @selector(_run) toTarget: self withObject: nil];
    }
  [_lock signal];
  [_lock unlock];
}

- (void) stop
{
  [_lock lock];
  _stopped = YES;
  _next = nil;
  [_lock signal];
  [_lock unlock];
}

- (void) _deliver: (NSDictionary *)result
{
  [_lock lock];
  BOOL stopped = _stopped;
  [_lock unlock];
  id target = _target;
  if (stopped || target == nil)
    return;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
  [target performSelector: _action withObject: result];
#pragma clang diagnostic pop
}

- (void) _run
{
  /* A connection of its own: the main thread's is in use there. */
  NBEngineClient *client = [[NBEngineClient alloc] initWithEngine: _engine];
  NSArray *modes = [NSArray arrayWithObjects: NSDefaultRunLoopMode,
			    NSModalPanelRunLoopMode, NSEventTrackingRunLoopMode, nil];
  for (;;)
    @autoreleasepool
      {
	[_lock lock];
	while (_next == nil && !_stopped)
	  [_lock wait];
	NSDictionary *request = _next;
	_next = nil;
	BOOL stopped = _stopped;
	[_lock unlock];
	if (stopped)
	  return;
	NSArray *segs = [client segmentsForKana: [request objectForKey: @"Kana"]
				    leftContext: [request objectForKey: @"Context"]
				   fixedLengths: [NSArray array]];
	NSMutableDictionary *result = [request mutableCopy];
	if (segs != nil)
	  [result setObject: segs forKey: @"Segments"];
	[self performSelectorOnMainThread: @selector(_deliver:) withObject: result
			    waitUntilDone: NO modes: modes];
      }
}

@end
