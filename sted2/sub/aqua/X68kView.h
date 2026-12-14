/* X68kView.h */
/* Header file for X68kView, the application controller object for sted2_aqua. */
/* Mar.19, 2015, Toshi Nagata */
/* Copyright 2015 Toshi Nagata. All rights reserved. */

#import <Cocoa/Cocoa.h>

extern int sTextWidth;   /* text visible width in pixels; session-fixed, default 768 */
extern int sTextHeight;  /* text visible height in pixels; session-fixed, default 512 */
#define sGraphWidth 1024
#define sGraphHeight 1024

@interface X68kView : NSView <NSTextFieldDelegate>
{
	//  These bitmaps must be recreated every time the bitmap content is updated
	NSBitmapImageRep *bitmapRep;
}
+ (void)initializeX68k;
+ (unsigned int)getKey: (BOOL)senseOnly;

/* Match tokens for JIS 英数 (key code 0x66) and かな (0x68).
   Not the key codes: 0x66 and 0x68 are the letters f and h. */
enum {
	kMacEisuToken = 0xE066,
	kMacKanaToken = 0xE068
};

/* MacNative_viewer_label / MacNative_binding_at: see MacNative.h */
+ (int)displayScalePercent;
+ (void)applyDisplayScalePercent:(int)percent toView:(NSView *)view;
@end
