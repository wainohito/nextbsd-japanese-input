/* JapaneseInput.app: NBInputMethod's settings. */
#import <AppKit/AppKit.h>
#import "JIController.h"

int
main(int argc, const char **argv)
{
  @autoreleasepool
    {
      [NSApplication sharedApplication];
      JIController *controller = [JIController new];
      [NSApp setDelegate: (id)controller];
      [NSApp run];
    }
  return 0;
}
