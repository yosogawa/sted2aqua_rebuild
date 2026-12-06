/* Update check against GitHub Releases. Used by the About panel. */
/* Copyright 2026 Yoshinori Ogawa */

#import <Cocoa/Cocoa.h>

/* Called on the main thread with the text to show in the About panel.
   Links in the text are NSLinkAttributeName values (NSURL). */
typedef void (^UpdateCheckCompletion)(NSAttributedString *text);

@interface UpdateChecker : NSObject

+ (void)checkWithCompletion:(UpdateCheckCompletion)completion;

@end
