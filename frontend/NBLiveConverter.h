/* NBLiveConverter: conversions away from the main thread, for live
   conversion. Only the newest request matters: one that hasn't started
   when the next comes is dropped. */
#import <Foundation/Foundation.h>

@interface NBLiveConverter : NSObject

/* `action` gets each result on the main thread, a dictionary: Kana,
   Prefix and Composition as given, and Segments (NBSegment), missing when
   there is no server. The target isn't kept. */
- (instancetype) initWithEngine: (NSString *)engine target: (id)target action: (SEL)action;

/* Kana is converted after Context; Prefix (the reading before it) and
   Composition only come back. */
- (void) convert: (NSDictionary *)request;

/* The thread ends; no more results. */
- (void) stop;

@end
