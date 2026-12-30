/* JICatalog: the engines that can be added, from a signed list on the
   network, and adding them for this user, updating and removing them. The
   work is nbime-engine.sh's, in a task of its own; nothing needs an
   administrator. One thing at a time. */
#import <Foundation/Foundation.h>

@interface JICatalog : NSObject

/* YES when this computer has a catalog's address and key (catalog.conf and
   catalog.signers beside the programs' bin). */
+ (BOOL) available;

/* `action` is sent to `target` (not kept) whenever something here changed. */
- (instancetype) initWithTarget: (id)target action: (SEL)action;

/* Fetches the list; only when the user asks. */
- (void) find;
/* The names of the engines found that aren't installed, in order; what
   their engine.plist says; the download's size in bytes; and whether an
   engine the user added is there in another version. */
- (NSArray *) offers;
- (NSDictionary *) infoFor: (NSString *)engine;
- (long long) sizeOf: (NSString *)engine;
- (BOOL) hasUpdateFor: (NSString *)engine;

/* `add` updates one that is there, too. */
- (void) add: (NSString *)engine;
- (void) remove: (NSString *)engine;
- (void) cancel;

- (BOOL) isBusy;
/* The engine being added or removed. */
- (NSString *) busyWith;
/* What goes on, or how the last thing ended; nil when there is nothing to
   say. */
- (NSString *) message;

@end
