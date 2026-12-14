/* X68kWindow.h */
/* Header file for X68kWindow, an X680x0 emulating window for sted2_aqua. */
/* Jun.01.2003 Toshi Nagata */
/* Copyright 2003 Toshi Nagata. All rights reserved. */

/* C display/backend API: see MacNative.h */

#ifdef __OBJC__

#import <Cocoa/Cocoa.h>
@interface X68kWindow : NSWindow
{
}
- (void)setUpX68kScreen: (NSRect)frameRect;
- (IBAction)refreshDisplay:(id)sender;
@end

#endif /* __OBJC__ */
