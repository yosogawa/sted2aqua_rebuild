/* X68kView.m */
/* An X680x0 emulating window for sted2_aqua. */
/* Jun.01.2003 Toshi Nagata */
/* Copyright 2003 Toshi Nagata. All rights reserved. */

#import "X68kView.h"
#import "KeyboardViewer.h"
#import "CoreMIDIRCPPlayer.h"
#import "InternalSynth.h"
#import "MIDISettingsController.h"
#import <CoreText/CoreText.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include "sted.h"
#include "rcp_transport.h"

#include <stdio.h>

NSString *STed2ScreenRedrawNotification = @"STed2 screen redraw";

//
//  Basic design of X68kView
//
//    The X680x0 program runs in a single thread, and the user interface
//  (keyboard/mouse input and screen output) are accessed upon request
//  from the thread. This is in contrast with the event-driven model
//  in most modern GUI operating systems.
//    One simple implementation is to run the X680x0 program in a
//  background thread, and the user interface is handled in the main
//  thread. The main thread and the background thread communicate
//  each other via a shared memory mechanism.
//    Another complication with the X680x0 architecture is the use of
//  two separate graphic screens, namely 'text' and 'graphic'. If the
//  above execution model is used, the contents of these graphic screens
//  can be retained as offscreen memory buffers, and the real window is
//  updated in the main thread as requested from the background thread.

static NSLock *sLock;     //  The lock to access shared memory

//  Offscreen buffers
static uint8_t *sTextVram;         //  The 'text' VRAM data as in X680x0 screen (bit 0-3 = plane 0-3)
static uint8_t *sGraphVram;     //  The 'graphic' screen buffer (4-bit color)
static uint32_t *sCompositeBitmap; //  The composite screen buffer 
static NSRect sTextInvalRect;      //  The rectangle to be redrawn in the main thread
static NSRect sGraphInvalRect;     //  ibid

//  Key inputs
#define kKeyBufferMax 128
/* Low 16 bits: X68k key. Bits 17-18: Ctrl/Opt consumed by that binding. */
static uint32_t sKeyBuffer[kKeyBufferMax];
static int sKeyBufferBase, sKeyBufferCount;

int sTextWidth = 768;   /* session-fixed; do not change after VRAM alloc */
int sTextHeight = 512;  /* session-fixed; do not change after VRAM alloc */

//  The screen coordinate of the upper-left point of the real graphic screen.
static NSPoint sGraphOrigin;

static int sCursorX, sCursorY;
static BOOL sCursorOn;
static int sTextColor = 3;
static int sGraphColor = 15;

static unsigned int sModifierFlags;
/* Ctrl (2) / Opt.1 (4) used to select the binding of the key just taken.
   The next B_SFTSNS hides those bits once, then clears this. */
static unsigned int sKeySenseSuppress;
/* Shift for a menu-posted key. Armed when that key is taken, reported by the
   next B_SFTSNS, then cleared. Polls before the take do not see it. */
static int sSynthShiftOnce;
static uint16_t sLastKeyDown;  //  The last getKeyWithOptions: return value
/* Group 7 bits that follow keyUp: ROLL DOWN, ROLL UP, UNDO, UP, DOWN.
   Other scans stay on sLastKeyDown. */
static unsigned int sHeldGroup7;

/* Soft keyboard emulator (m_keyb): physical hold for BITSNS groups 0..6. */
static volatile int sMkeybActive;
static volatile int sMkeybFocusLost;
static uint8_t sMkeybHeld[7];
static id sMkeybResignActiveObs;
static id sMkeybResignKeyObs;

/* Mouse snapshot for the X68k thread (same contract as xwin_mouse.c). */
static int sMsX, sMsY, sMsButtons;
static int sMsMinX, sMsMinY, sMsMaxX, sMsMaxY;

static int sRequestAppKitCall;

int
MacNative_appkit_request_busy(void)
{
	return sRequestAppKitCall != 0;
}
static void **sRequestAppKitArgs;

//  End of shared memory variables

static X68kView *sMainView;
static NSTimer *sTimer;
/* 100 / 150 / 200, or 0 = Max Height (fit visible frame). */
static int sDisplayScalePercent = 200;
static CGInterpolationQuality sDisplayInterpolation = kCGInterpolationNone;

//  The palette values are to be stored in big-endian format
static char sPaletteEndianIsFixed = 0;  //  Endian conversion should be done only once
static uint32_t sTextPalette[4] = {
	0, 0xffff00ff, 0x00ffffff, 0xffffffff
};
static uint32_t sGraphPalette[16] = {
	0, 0x0000ffff, 0xff0000ff, 0xff00ffff, 0x00ff00ff, 0x00ffffff, 0xffff00ff, 0xffffffff,
	0, 0x0000ffff, 0xff0000ff, 0xff00ffff, 0x00ff00ff, 0x00ffffff, 0xffff00ff, 0xffffffff
};

//  8x16 bitmap font data for characters 0x20-0x7f (alpha-numeric)
//  and 0xa0-0xdf (hankaku kana).
//  One character is represented by 16-byte bitmap.

static uint8_t *sFontData;  /* 16*160 */
static uint8_t *sKanjiData; /* 32*47*188 */
static uint8_t *sFontDataBase;
static uint8_t *sKanjiDataBase;
static char sAppliedMacFont[256];
static char sCnfMacFontName[256]; /* last loaded/saved #mac_font= (may differ until restart) */
static int sAppliedCellHeight;

/* stringWithFormat: "%s" drops the bytes. Read them by length instead. */
static NSString *
UTF8CString(const char *s)
{
	size_t n;
	NSString *out;

	if (s == NULL || s[0] == 0)
		return @"";
	n = strlen(s);
	out = [[NSString alloc] initWithBytes:s length:n encoding:NSUTF8StringEncoding];
	if (out == NULL)
		return @"";
	return [out autorelease];
}

#if 1
#define _NSLog NSLog
#else
inline void  _NSLog() {}
#endif

static uint8_t sKeyTable[128] = {
	/*08    19    2a    3b    4c    5d    6e    7f  */
	0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x0f, 0x10, 0x00, 0x00, 0x00, 0x1d, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00,
	0x35, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, /*  !"@#$%' */
	0x09, 0x0a, 0x28, 0x27, 0x31, 0x0c, 0x32, 0x33, /* ()*+,-./ */
	0x0b, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, /* 01234567 */
	0x09, 0x0a, 0x28, 0x27, 0x31, 0x0c, 0x32, 0x33, /* 89:;<=>? */
	0x1b, 0x1e, 0x2e, 0x2c, 0x20, 0x13, 0x21, 0x22, /* @ABCDEFG */
	0x23, 0x18, 0x24, 0x25, 0x26, 0x30, 0x2f, 0x19, /* HIJKLMNO */
	0x1a, 0x11, 0x14, 0x1f, 0x15, 0x17, 0x2d, 0x12, /* PQRSTUVW */
	0x2b, 0x16, 0x2a, 0x1c, 0x0e, 0x29, 0x0d, 0x34, /* XYZ[\]^_ */
	0x1b, 0x1e, 0x2e, 0x2c, 0x20, 0x13, 0x21, 0x22, /* `abcdefg */
	0x23, 0x18, 0x24, 0x25, 0x26, 0x30, 0x2f, 0x19, /* hijklmno */
	0x1a, 0x11, 0x14, 0x1f, 0x15, 0x17, 0x2d, 0x12, /* pqrstuvw */
	0x2b, 0x16, 0x2a, 0x1c, 0x0e, 0x29, 0x0d, 0x00  /* xyz{|}~  */
};

static uint8_t sPadKeyTable[64] = {
	0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x0f, 0x10, 0x00, 0x00, 0x00, 0x4e, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x41, 0x46, 0x00, 0x42, 0x51, 0x40,
	0x4f, 0x4b, 0x4c, 0x4d, 0x47, 0x48, 0x49, 0x43,
	0x44, 0x45, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00
};


enum {
	x68k_up = 0x3c,
	x68k_down = 0x3e,
	x68k_left = 0x3b,
	x68k_right = 0x3d,
	x68k_f1 = 0x63,
	x68k_f2 = 0x64,
	x68k_f3 = 0x65,
	x68k_f4 = 0x66,
	x68k_f5 = 0x67,
	x68k_f6 = 0x68,
	x68k_f7 = 0x69,
	x68k_f8 = 0x6a,
	x68k_f9 = 0x6b,
	x68k_f10 = 0x6c,
	x68k_xf1 = 0x55,
	x68k_xf2 = 0x56,
	x68k_xf3 = 0x57,
	x68k_xf4 = 0x58,
	x68k_xf5 = 0x59,
	x68k_touroku = 0x53,
	x68k_help = 0x54,
	x68k_kigou = 0x52,
	x68k_kana = 0x5a,
	x68k_del = 0x37,
	x68k_home = 0x36,
	x68k_rollup = 0x39,
	x68k_rolldown = 0x38,
	x68k_clr = 0x35,
	x68k_ins = 0x5e,
	x68k_undo = 0x3a,
	x68k_opt1 = 0x72,
	x68k_opt2 = 0x73
};

/*  Key combination -> X68k special key conversion table  */
/*  bit 0-15 = Mac key code (unicode)  */
/*  bit 16 = unused, bit 17 = control mask, bit 18 = option mask  */
/*  bit 24-31 = X68k key code  */
static uint32_t s_x68k_special_key[128] = {
	(x68k_up << 24) + NSUpArrowFunctionKey,
	(x68k_down << 24) + NSDownArrowFunctionKey,
	(x68k_left << 24) + NSLeftArrowFunctionKey,
	(x68k_right << 24) + NSRightArrowFunctionKey,
	(x68k_f1 << 24) + NSF1FunctionKey,
	(x68k_f2 << 24) + NSF2FunctionKey,
	(x68k_f3 << 24) + NSF3FunctionKey,
	(x68k_f4 << 24) + NSF4FunctionKey,
	(x68k_f5 << 24) + NSF5FunctionKey,
	(x68k_f6 << 24) + NSF6FunctionKey,
	(x68k_f7 << 24) + NSF7FunctionKey,
	(x68k_f8 << 24) + NSF8FunctionKey,
	(x68k_f9 << 24) + NSF9FunctionKey,
	(x68k_f10 << 24) + NSF10FunctionKey,
	/* ctrl-1..5, option-1..0, end, control-\ come from sted2.cnf.
	   Shift glyphs and Ctrl+Option+1..5 are not bindings. */
	(x68k_kigou << 24) + NSF11FunctionKey,   /* X11 / curses: F11 = 記号 */
	(x68k_touroku << 24) + NSF12FunctionKey, /* X11 / curses: F12 = 登録 */
	(x68k_del << 24) + NSDeleteFunctionKey,
	(x68k_home << 24) + NSHomeFunctionKey,
	(x68k_rollup << 24) + NSPageUpFunctionKey,
	(x68k_rolldown << 24) + NSPageDownFunctionKey,
	(x68k_clr << 24) + NSClearLineFunctionKey
};

static void
x68k_key_name(int code, char *buf, size_t n)
{
	const char *s = NULL;

	if (buf == NULL || n == 0)
		return;
	buf[0] = 0;
	if (code >= x68k_f1 && code <= x68k_f10) {
		snprintf(buf, n, "F%d", code - x68k_f1 + 1);
		return;
	}
	if (code >= x68k_xf1 && code <= x68k_xf5) {
		snprintf(buf, n, "XF%d", code - x68k_xf1 + 1);
		return;
	}
	switch (code) {
	case x68k_kigou: s = [NSLocalizedString(@"KIGOU", @"X68000 key") UTF8String]; break;
	case x68k_touroku: s = [NSLocalizedString(@"TOUROKU", @"X68000 key") UTF8String]; break;
	case x68k_help: s = "HELP"; break;
	case x68k_kana: s = [NSLocalizedString(@"KANA", @"X68000 key") UTF8String]; break;
	case x68k_del: s = "DEL"; break;
	case x68k_home: s = "HOME"; break;
	case x68k_rollup: s = "RUP"; break;
	case x68k_rolldown: s = "RDOWN"; break;
	case x68k_clr: s = "CLR"; break;
	case x68k_ins: s = "INS"; break;
	case x68k_undo: s = "UNDO"; break;
	case x68k_opt1: s = "OPT1"; break;
	case x68k_opt2: s = "OPT2"; break;
	case x68k_up: s = "UP"; break;
	case x68k_down: s = "DOWN"; break;
	case x68k_left: s = "LEFT"; break;
	case x68k_right: s = "RIGHT"; break;
	default: break;
	}
	if (s != NULL)
		snprintf(buf, n, "%s", s);
}

int
MacNative_binding_at(int index, unsigned *macChar, unsigned *needMask,
		 char *name, size_t nameLen)
{
	uint32_t e;

	if (index < 0 || index >= 127)
		return 0;
	e = s_x68k_special_key[index];
	if (e == 0)
		return 0;
	if (macChar != NULL)
		*macChar = e & 0xffff;
	if (needMask != NULL)
		*needMask = (e >> 16) & 6;
	if (name != NULL && nameLen > 0)
		x68k_key_name((int)(e >> 24), name, nameLen);
	return 1;
}

int
MacNative_viewer_label(unsigned vk, unsigned macChar, int modMask, int commandDown,
		   char *name, size_t nameLen)
{
	int i, bestRank = -1, tie = 0;
	uint32_t bestCode = 0;
	int keyMask = modMask & 6;

	if (name == NULL || nameLen == 0)
		return 0;
	name[0] = 0;
	(void)vk;
	(void)commandDown;
	/* F11/F12 resolve through the binding table like every other key. */
	if (macChar == 0)
		return 0;
	for (i = 0; i < 127; i++) {
		uint32_t e = s_x68k_special_key[i];
		uint32_t need;
		int rank;
		if (e == 0)
			break;
		need = (e >> 16) & 6;
		if ((e & 0xffff) != (macChar & 0xffff))
			continue;
		if ((keyMask & (int)need) != (int)need)
			continue;
		rank = (need == 6) ? 2 : (need != 0);
		if (rank > bestRank) {
			bestRank = rank;
			bestCode = e;
			tie = 0;
		} else if (rank == bestRank) {
			tie = 1;
		}
	}
	if (bestRank < 0 || tie)
		return 0;
	x68k_key_name((int)(bestCode >> 24), name, nameLen);
	return name[0] != 0;
}

/* Map NSView coords (origin bottom-left) to X68k screen (origin top-left). */
static void
s_MacNative_ms_store_view_point(NSPoint p, NSUInteger buttons)
{
	NSRect b;
	int x, y;

	if (sMainView != nil)
		b = [sMainView bounds];
	else
		b = NSMakeRect(0, 0, sTextWidth, sTextHeight);
	if (b.size.width < 1.0)
		b.size.width = sTextWidth;
	if (b.size.height < 1.0)
		b.size.height = sTextHeight;
	x = (int)(p.x * (CGFloat)sTextWidth / b.size.width);
	y = (int)((b.size.height - p.y) * (CGFloat)sTextHeight / b.size.height);
	if (x < sMsMinX)
		x = sMsMinX;
	else if (x > sMsMaxX)
		x = sMsMaxX;
	if (y < sMsMinY)
		y = sMsMinY;
	else if (y > sMsMaxY)
		y = sMsMaxY;
	sMsX = x;
	sMsY = y;
	sMsButtons = 0;
	if (buttons & (1UL << 0))
		sMsButtons |= 0xff00; /* left, same as X11 Button1Mask */
	if (buttons & (1UL << 1))
		sMsButtons |= 0x00ff; /* right, same as X11 Button3Mask */
}

/* Menu labels for the save panel's format popup. The strings live in
 * Info.plist under STedSaveFormatNames, keyed by UTType identifier.
 * panel:displayNameForType: is available on macOS 15 and later.
 *
 * Launch Services stores UTI identifiers in lowercase. The plist keys
 * are com.github.STed2.rcp and com.github.STed2.r36, but the panel
 * passes com.github.sted2.rcp and com.github.sted2.r36. A case-sensitive
 * lookup misses those two and the panel falls back to UTTypeDescription
 * ("RCP", "R36"). public.midi-audio is already lowercase, so it matched.
 */
@interface STedSaveFormatDelegate : NSObject <NSOpenSavePanelDelegate>
@end

@implementation STedSaveFormatDelegate
- (NSString *)panel:(id)sender displayNameForType:(UTType *)type API_AVAILABLE(macos(15.0))
{
	NSDictionary *names;
	id key;
	id caption;

	(void)sender;
	if (type.identifier == nil)
		return nil;
	names = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"STedSaveFormatNames"];
	if (![names isKindOfClass:[NSDictionary class]])
		return nil;
	caption = nil;
	for (key in names) {
		if (![key isKindOfClass:[NSString class]])
			continue;
		if ([(NSString *)key caseInsensitiveCompare:type.identifier] != NSOrderedSame)
			continue;
		caption = [names objectForKey:key];
		break;
	}
	if ([caption isKindOfClass:[NSString class]] && [(NSString *)caption length] > 0)
		return caption;
	return nil;
}
@end

@implementation X68kView

+ (int)displayScalePercent
{
	return sDisplayScalePercent;
}

static void
SetDisplayInterpolationForScaleFactor(CGFloat s)
{
	/* 100% / 200%: None (nearest). Other <200%: Medium. >200%: Low. */
	if (s <= 1.0 + 1e-4 || (s >= 2.0 - 1e-4 && s <= 2.0 + 1e-4))
		sDisplayInterpolation = kCGInterpolationNone;
	else if (s < 2.0 - 1e-4)
		sDisplayInterpolation = kCGInterpolationMedium;
	else
		sDisplayInterpolation = kCGInterpolationLow;
}

/* Largest uniform scale that fits the screen's visible content area.
   Height is the primary limit; width is also clamped so the window fits. */
static CGFloat
MaxHeightScaleFactorForWindow(NSWindow *w)
{
	NSRect vis, contentVis;
	CGFloat sH, sW;

	if (w == nil)
		return 2.0;
	vis = [[w screen] visibleFrame];
	if (NSIsEmptyRect(vis))
		return 2.0;
	contentVis = [w contentRectForFrameRect:vis];
	if (contentVis.size.height < 1.0 || contentVis.size.width < 1.0)
		return 2.0;
	sH = contentVis.size.height / (CGFloat)sTextHeight;
	sW = contentVis.size.width / (CGFloat)sTextWidth;
	if (sH < sW)
		return sH;
	return sW;
}

+ (void)applyDisplayScalePercent:(int)percent toView:(NSView *)view
{
	NSWindow *w;
	NSRect oldFrame, newFrame, vis, content;
	CGFloat s;

	/* 100 / 150 / 200 / 0(Max Height). Migrate unknown legacy values to 200%. */
	if (percent != 100 && percent != 150 && percent != 200 && percent != 0)
		percent = 200;
	sDisplayScalePercent = percent;
	[[NSUserDefaults standardUserDefaults] setInteger:percent forKey:@"DisplayScalePercent"];
	if (view == nil)
		return;
	w = [view window];
	if (w == nil)
		return;
	if (percent == 0)
		s = MaxHeightScaleFactorForWindow(w);
	else
		s = (CGFloat)percent / 100.0;
	SetDisplayInterpolationForScaleFactor(s);
	content.origin = NSZeroPoint;
	content.size.width = floor((CGFloat)sTextWidth * s + 0.5);
	content.size.height = floor((CGFloat)sTextHeight * s + 0.5);
	oldFrame = [w frame];
	newFrame = [w frameRectForContentRect:content];
	newFrame.origin.x = oldFrame.origin.x;
	newFrame.origin.y = oldFrame.origin.y + oldFrame.size.height - newFrame.size.height;
	vis = [[w screen] visibleFrame];
	if (NSIsEmptyRect(vis) == NO) {
		if (newFrame.size.width > vis.size.width)
			newFrame.size.width = vis.size.width;
		if (newFrame.size.height > vis.size.height)
			newFrame.size.height = vis.size.height;
		if (newFrame.origin.x < vis.origin.x)
			newFrame.origin.x = vis.origin.x;
		if (newFrame.origin.y < vis.origin.y)
			newFrame.origin.y = vis.origin.y;
		if (newFrame.origin.x + newFrame.size.width > vis.origin.x + vis.size.width)
			newFrame.origin.x = vis.origin.x + vis.size.width - newFrame.size.width;
		if (newFrame.origin.y + newFrame.size.height > vis.origin.y + vis.size.height)
			newFrame.origin.y = vis.origin.y + vis.size.height - newFrame.size.height;
	}
	[w setFrame:newFrame display:YES];
	[view setNeedsDisplay:YES];
}

- (void)setFrameSize:(NSSize)newSize
{
	[super setFrameSize:newSize];
	[self setBounds:NSMakeRect(0, 0, sTextWidth, sTextHeight)];
}

- (void)awakeFromNib
{
	int i;
	FILE *fp;

	sLock = [[NSLock alloc] init];
	
	sCompositeBitmap = (uint32_t *)calloc(sizeof(uint32_t), sTextWidth * sTextHeight);
	sGraphVram = (uint8_t *)calloc(sizeof(uint8_t), sGraphWidth * sGraphHeight);
	sTextVram = (uint8_t *)calloc(sizeof(uint8_t), sTextWidth * sTextHeight);
	
	if (sPaletteEndianIsFixed == 0) {
		sPaletteEndianIsFixed = 1;
		for (i = 0; i < 4; i++)
			sTextPalette[i] = NSSwapHostIntToBig(sTextPalette[i]);
		for (i = 0; i < 16; i++)
			sGraphPalette[i] = NSSwapHostIntToBig(sGraphPalette[i]);
	}

	/* Visible-at-launch would show the copyright line on an empty window.
	   Stay hidden until MacNative_present_main_window(). The timer must run
	   anyway: file dialogs wait on it. */
	sMainView = self;
	[self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
	[[self window] setAlphaValue:0];
	[[self window] orderOut:nil];
	if (sTimer == nil) {
		sTimer = [NSTimer scheduledTimerWithTimeInterval:0.05
						  target:self
						selector:@selector(timerHandler:)
						userInfo:nil
						 repeats:YES];
	}
}

+ (void)initializeX68k
{
	sTextInvalRect = NSZeroRect;
	sGraphInvalRect = NSZeroRect;

	sKeyBufferBase = 0;
	sKeyBufferCount = 0;
	sMsX = 0;
	sMsY = 0;
	sMsButtons = 0;
	sMsMinX = 0;
	sMsMinY = 0;
	sMsMaxX = sTextWidth - 1;
	sMsMaxY = sTextHeight - 1;
}

- (void)timerHandler:(NSTimer *)aTimer
{
	int x1, y1, x2, y2, x, y, xx, yy;
	NSRect rect;

	if (sMainView != nil && [sMainView window] != nil) {
		NSPoint p = [sMainView convertPoint:[[sMainView window] mouseLocationOutsideOfEventStream]
					  fromView:nil];
		[sLock lock];
		s_MacNative_ms_store_view_point(p, [NSEvent pressedMouseButtons]);
		[sLock unlock];
	}

	//  Handle AppKit request
	if (sRequestAppKitCall != 0) {
		void (*func_handler)(void **) = (void (*)(void **))sRequestAppKitArgs[0];
		(*func_handler)(sRequestAppKitArgs + 1);
	}
	
	rect = NSUnionRect(sTextInvalRect, sGraphInvalRect);

	if (rect.size.width != 0.0 && rect.size.height != 0.0) {
		//  Composite the text screen and the graph screen
		uint8_t *tp, *gp;
		uint32_t c;
		
		[sLock lock];
		
		x1 = rect.origin.x;
		y1 = rect.origin.y;
		x2 = rect.origin.x + rect.size.width;
		y2 = rect.origin.y + rect.size.height;
		if (x1 < 0)
			x1 = 0;
		if (x2 > sTextWidth)
			x2 = sTextWidth;
		if (y1 < 0)
			y1 = 0;
		if (y2 > sTextHeight)
			y2 = sTextHeight;
		rect.origin.x = x1;
		rect.origin.y = y1;
		rect.size.width = x2 - x1;
		rect.size.height = y2 - y1;
		for (y = y1; y < y2; y++) {
			if (y >= 0 && y < sTextHeight)
				tp = &sTextVram[y * sTextWidth];
			else tp = NULL;
			yy = y + sGraphOrigin.y;
			if (yy >= 0 && yy < sGraphHeight)
				gp = &sGraphVram[yy * sGraphWidth];
			else gp = NULL;
			for (x = x1; x < x2; x++) {
				xx = x + sGraphOrigin.x;
				if (gp != NULL && xx >= 0 && xx < sGraphWidth)
					c = sGraphPalette[gp[xx] % 16];
				else c = 0;
				if (tp != NULL && x >= 0 && x < sTextWidth)
					c |= sTextPalette[tp[x] % 4];
				sCompositeBitmap[y * sTextWidth + x] = c;
			}
		}

		sTextInvalRect = NSZeroRect;
		sGraphInvalRect = NSZeroRect;
				
		[sLock unlock];

		//  Create a new NSBitmapImageRep
		//  (It is necessary to create a new instance every time when the bitmap is
		//  externally modified.)
		if (bitmapRep != nil)
			[bitmapRep release];
		bitmapRep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:(unsigned char **)&sCompositeBitmap pixelsWide:sTextWidth pixelsHigh:sTextHeight bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:32];
		
		//  Request redraw
		rect.origin.y = sTextHeight - (rect.origin.y + rect.size.height);
		[sMainView setNeedsDisplayInRect:rect];

	//	printf("timerHandler - setNeedsDisplayInRect:(%f,%f,%f,%f)\n", rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
		
		if (0) {  /*  For debug  */
			[[bitmapRep TIFFRepresentation] writeToFile:@"/Users/toshi_n/STed_composedBitmap.tiff" atomically:YES];
			int i;
			for (i = 0; i < sTextWidth * sTextHeight; i++)
				sTextVram[i] *= 64;
			NSBitmapImageRep *textVram = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:(unsigned char **)&sTextVram pixelsWide:sTextWidth pixelsHigh:sTextHeight bitsPerSample:8 samplesPerPixel:1 hasAlpha:NO isPlanar:NO colorSpaceName:NSCalibratedWhiteColorSpace bytesPerRow:0 bitsPerPixel:8];
			[[textVram TIFFRepresentation] writeToFile:@"/Users/toshi_n/STed_textVram.tiff" atomically:YES];
			for (i = 0; i < sTextWidth * sTextHeight; i++)
				sTextVram[i] /= 64;
			for (i = 0; i < sGraphWidth * sGraphHeight; i++)
				sGraphVram[i] *= 16;
			NSBitmapImageRep *graphBitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:(unsigned char **)&sGraphVram pixelsWide:sGraphWidth pixelsHigh:sGraphHeight bitsPerSample:8 samplesPerPixel:1 hasAlpha:NO isPlanar:NO colorSpaceName:NSCalibratedWhiteColorSpace bytesPerRow:0 bitsPerPixel:8];
			[[graphBitmap TIFFRepresentation] writeToFile:@"/Users/toshi_n/STed_graphBitmap.tiff" atomically:YES];			
			for (i = 0; i < sGraphWidth * sGraphHeight; i++)
				sGraphVram[i] /= 16;
		}
		
	}
}

- (void)drawRect: (NSRect)rect
{
	if (sMainView == nil) {
		sMainView = self;
		sTimer = [NSTimer scheduledTimerWithTimeInterval:0.05 target:self selector:@selector(timerHandler:) userInfo:nil repeats:YES];
	}
	if (bitmapRep != nil) {
		NSGraphicsContext *gc = [NSGraphicsContext currentContext];
		CGContextRef ctx = [gc CGContext];
		NSImageInterpolation oldInterp = [gc imageInterpolation];

		[gc saveGraphicsState];
		if (ctx != NULL)
			CGContextSetInterpolationQuality(ctx, sDisplayInterpolation);
		if (sDisplayInterpolation == kCGInterpolationNone)
			[gc setImageInterpolation:NSImageInterpolationNone];
		else if (sDisplayInterpolation == kCGInterpolationLow)
			[gc setImageInterpolation:NSImageInterpolationLow];
		else
			[gc setImageInterpolation:NSImageInterpolationMedium];
		[bitmapRep drawInRect:[self bounds]];
		[gc setImageInterpolation:oldInterp];
		[gc restoreGraphicsState];
	}
}

- (BOOL)acceptsFirstResponder
{
	return YES;
}

/*  Bits 0-7: ASCII code
    Bits 8-15: scan code
    Bits 16-18: Ctrl/Opt consumed by the matched binding (2 and 4).
    Shift is never consumed. */
static uint32_t
eventToX68kKeyInfo(NSEvent *theEvent)
{
	unichar theChar = 0;
	unsigned int theMask;
	uint32_t keyCode = 0, keyMask = 0, consumed = 0;
	unsigned short vk;
	int i;
	NSString *chars;

	theMask = [theEvent modifierFlags];
	keyMask = 0;
	if (theMask & NSEventModifierFlagShift)
		keyMask |= 1;
	if (theMask & NSEventModifierFlagControl)
		keyMask |= 2;
	if (theMask & NSEventModifierFlagOption)
		keyMask |= 4;	/* Opt.1 */
	if (theMask & NSEventModifierFlagCapsLock)
		keyMask |= 8;   /* Opt.2 */

	/* F11/F12 resolve through the binding table like every other key.
	 * The defaults there are F11 = 記号, F12 = 登録; #key_ can reassign them. */
	vk = [theEvent keyCode];

	if (keyCode == 0) {
		/* Physical F1-F10, then main-row 1-0 as '1'-'0' (not '!'). */
		switch (vk) {
		case 0x7A: theChar = NSF1FunctionKey; break;
		case 0x78: theChar = NSF2FunctionKey; break;
		case 0x63: theChar = NSF3FunctionKey; break;
		case 0x76: theChar = NSF4FunctionKey; break;
		case 0x60: theChar = NSF5FunctionKey; break;
		case 0x61: theChar = NSF6FunctionKey; break;
		case 0x62: theChar = NSF7FunctionKey; break;
		case 0x64: theChar = NSF8FunctionKey; break;
		case 0x65: theChar = NSF9FunctionKey; break;
		case 0x6D: theChar = NSF10FunctionKey; break;
		case 0x67: theChar = NSF11FunctionKey; break;
		case 0x6F: theChar = NSF12FunctionKey; break;
		case 0x12: theChar = '1'; break;
		case 0x13: theChar = '2'; break;
		case 0x14: theChar = '3'; break;
		case 0x15: theChar = '4'; break;
		case 0x17: theChar = '5'; break;
		case 0x16: theChar = '6'; break;
		case 0x1A: theChar = '7'; break;
		case 0x1C: theChar = '8'; break;
		case 0x19: theChar = '9'; break;
		case 0x1D: theChar = '0'; break;
		case 0x66: theChar = kMacEisuToken; break; /* JIS 英数 */
		case 0x68: theChar = kMacKanaToken; break; /* JIS かな */
		default:
			theChar = 0;
			chars = [theEvent charactersIgnoringModifiers];
			if ([chars length] > 0)
				theChar = [chars characterAtIndex: 0];
			break;
		}
		if (theChar != 0) {
			int bestRank = -1;
			int tie = 0;
			uint32_t bestCode = 0, bestNeed = 0;
			for (i = 0; i < (int)(sizeof(s_x68k_special_key) / sizeof(s_x68k_special_key[0])); i++) {
				uint32_t need;
				int rank;
				if (s_x68k_special_key[i] == 0)
					break;
				need = (s_x68k_special_key[i] >> 16) & 6;
				if ((s_x68k_special_key[i] & 0xffff) != theChar)
					continue;
				if ((keyMask & need) != need)
					continue;
				rank = (need == 6) ? 2 : (need != 0);
				if (rank > bestRank) {
					bestRank = rank;
					bestCode = (s_x68k_special_key[i] >> 16) & 0xff00;
					bestNeed = need;
					tie = 0;
				} else if (rank == bestRank) {
					tie = 1;
				}
			}
			/* Equal rank means two bindings claim the chord. Leave it unmatched. */
			if (bestRank >= 0 && !tie) {
				keyCode = bestCode;
				consumed = bestNeed;
			}
		}
	}
	/* Unbound 英数/かな stay inert. A cnf binding is the only way they produce a key. */
	if (keyCode == 0 && vk != 0x66 && vk != 0x68) {
		/* Unmatched letter. Binding search already ran, so option-1 and
		   control-1 are untouched. Shift stays in theChar. */
		unichar base = theChar;
		int letter = (base >= 'A' && base <= 'Z') || (base >= 'a' && base <= 'z');
		int optLetter = letter || base == '@';

		if ((keyMask & 2) && letter) {
			/* Control+A-Z: control code, scan 0. CTRL is not consumed.
			   Scan stays 0 so Ctrl+E does not also match the E key. */
			keyCode = base & 0x1f;
		} else if ((keyMask & 4) && optLetter && base < 128) {
			/* Option+A-Z/@: uppercase letter, physical scan. OPT.1 stays.
			   The option menu accepts 'A'-'Z' only. */
			unichar ascii = base;
			if (base >= 'a' && base <= 'z')
				ascii = (unichar)(base - 'a' + 'A');
			keyCode = ((uint32_t)sKeyTable[ascii] << 8) | ascii;
		} else {
			chars = [theEvent characters];
			if ([chars length] > 0) {
				theChar = [chars characterAtIndex: 0];
				if (theChar > 0 && theChar < 128) {
					if ((theMask & NSEventModifierFlagNumericPad) && theChar < 64) {
						keyCode = sPadKeyTable[theChar];
					} else {
						keyCode = sKeyTable[theChar];
					}
					keyCode = (keyCode << 8) + theChar;
				}
			}
		}
	}
	return (consumed << 16) | keyCode;
}

/* Bit in BITSNS(7) while this scan is physically down. 0 if not one of the five. */
static unsigned int
s_group7_hold_bit(uint32_t keyInfo)
{
	switch ((keyInfo >> 8) & 0xff) {
	case x68k_rolldown: return 1;
	case x68k_rollup:   return 2;
	case x68k_undo:     return 4;
	case x68k_up:       return 16;
	case x68k_down:     return 64;
	default:            return 0;
	}
}

/* IOCS BITSNS: group = scan/8, bit = 1<<(scan%8). Groups 0..6 only. */
static void
s_mkeyb_hold_scan(unsigned int scan, int down)
{
	unsigned int g, bit;

	if (scan >= 56)
		return;
	g = scan / 8;
	bit = 1u << (scan % 8);
	if (down)
		sMkeybHeld[g] |= (uint8_t)bit;
	else
		sMkeybHeld[g] &= (uint8_t)~bit;
}

static void
s_mkeyb_clear_held(void)
{
	memset(sMkeybHeld, 0, sizeof(sMkeybHeld));
}

static void
s_mkeyb_on_resign(void)
{
	if (!sMkeybActive)
		return;
	s_mkeyb_clear_held();
	sMkeybFocusLost = 1;
}

void
MacNative_mkeyb_enter(void)
{
	s_mkeyb_clear_held();
	sMkeybFocusLost = 0;
	sMkeybActive = 1;
	if (sMkeybResignActiveObs == nil) {
		NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
		sMkeybResignActiveObs = [[nc addObserverForName:NSApplicationDidResignActiveNotification
							object:NSApp
							 queue:[NSOperationQueue mainQueue]
						   usingBlock:^(NSNotification *n) {
			(void)n;
			[sLock lock];
			s_mkeyb_on_resign();
			[sLock unlock];
		}] retain];
		sMkeybResignKeyObs = [[nc addObserverForName:NSWindowDidResignKeyNotification
						      object:nil
						       queue:[NSOperationQueue mainQueue]
						  usingBlock:^(NSNotification *n) {
			NSWindow *w = [n object];
			if (sMainView == nil || [sMainView window] != w)
				return;
			[sLock lock];
			s_mkeyb_on_resign();
			[sLock unlock];
		}] retain];
	}
}

void
MacNative_mkeyb_leave(void)
{
	[sLock lock];
	sMkeybActive = 0;
	sMkeybFocusLost = 0;
	s_mkeyb_clear_held();
	[sLock unlock];
}

int
MacNative_mkeyb_take_focus_lost(void)
{
	int lost;

	[sLock lock];
	lost = sMkeybFocusLost;
	sMkeybFocusLost = 0;
	[sLock unlock];
	return lost;
}

//  Register key down event in the ring buffer.
//  [sLock lock] should have been called.
static void
s_RegisterKeyDown(uint32_t ch)
{
	if ((ch & 0xffff) != 0) {
		if (sKeyBufferCount < kKeyBufferMax) {
			sKeyBuffer[(sKeyBufferBase + sKeyBufferCount) % kKeyBufferMax] = ch;
			sKeyBufferCount++;
		}
	}
//	printf("registerKeyDown %04x\n", ch);
}

/* Same queue as keyDown. with_shift is visible only to the B_SFTSNS that
   follows the read, which is where com_sel / edit / rhythm sample Shift. */
void
MacNative_post_command_key(unsigned int ch, int with_shift)
{
	if (sLock == nil)
		return;
	[sLock lock];
	if (with_shift)
		ch |= 0x10000u;
	s_RegisterKeyDown(ch);
	[sLock unlock];
}

- (void)keyDown: (NSEvent *)theEvent
{
	uint32_t keyInfo;
	unsigned int flags, flagsChange;
	[sLock lock];
	flags = [theEvent modifierFlags];
	flagsChange = (sModifierFlags ^ flags);
	if ([theEvent type] == NSEventTypeKeyDown) {
		unsigned int scan;
		int repeat;
		keyInfo = eventToX68kKeyInfo(theEvent);
		scan = (keyInfo >> 8) & 0xff;
		repeat = [theEvent isARepeat];
		if (sMkeybActive) {
			/* Hold matrix for BITSNS(0..6). Skip repeats. */
			if (!repeat)
				s_mkeyb_hold_scan(scan, 1);
			/* Buffer only non-repeats (Esc and rare keyed input). */
			if (!repeat)
				s_RegisterKeyDown(keyInfo);
		} else if (scan == x68k_xf3 || scan == x68k_xf4) {
			/* XF3/XF4 are RUN/STOP. The editor reads the queue later, one key
			   per redraw, so a queued STOP is applied again after RUN and the
			   player stays paused. Repeats are ignored. XF5 stays queued:
			   full stop is the editor's all_note_off. */
			if (!repeat && rcd != NULL) {
				if (scan == x68k_xf4)
					rcp_transport_stop();
				else
					rcp_transport_continue();
			}
		} else
			s_RegisterKeyDown(keyInfo);
		sHeldGroup7 |= s_group7_hold_bit(keyInfo);
	} else if ([theEvent type] == NSEventTypeKeyUp) {
		keyInfo = eventToX68kKeyInfo(theEvent);
		if (sMkeybActive)
			s_mkeyb_hold_scan((keyInfo >> 8) & 0xff, 0);
		sHeldGroup7 &= ~s_group7_hold_bit(keyInfo);
	} else {
		if (flagsChange != 0) {
			if (flagsChange & NSEventModifierFlagControl)
				s_RegisterKeyDown((0x71 + (flags & NSEventModifierFlagControl ? 0 : 0x80)) << 8);
			if (flagsChange & NSEventModifierFlagShift)
				s_RegisterKeyDown((0x70 + (flags & NSEventModifierFlagShift ? 0 : 0x80)) << 8);
			if (flagsChange & NSEventModifierFlagOption)
				s_RegisterKeyDown((0x72 + (flags & NSEventModifierFlagOption ? 0 : 0x80)) << 8);
			if (flagsChange & NSEventModifierFlagCapsLock)
				s_RegisterKeyDown((0x73 + (flags & NSEventModifierFlagCapsLock ? 0 : 0x80)) << 8);
		}
	}
	sModifierFlags = flags;
	[sLock unlock];
	KeyboardViewerNoteFlags(flags);
}

- (void)flagsChanged:(NSEvent *)theEvent
{
	[self keyDown:theEvent];
}

- (void)keyUp:(NSEvent *)theEvent
{
	[self keyDown:theEvent];
}

- (BOOL)performKeyEquivalent:(NSEvent *)theEvent
{
	unsigned short vk = [theEvent keyCode];
	NSUInteger flags = [theEvent modifierFlags];
	int take = 0;

	if (vk == 0x67 || vk == 0x6F)
		take = 1;
	if (!take)
		return [super performKeyEquivalent:theEvent];
	if ([theEvent type] == NSEventTypeKeyDown) {
		uint32_t keyInfo;
		[sLock lock];
		keyInfo = eventToX68kKeyInfo(theEvent);
		s_RegisterKeyDown(keyInfo);
		[sLock unlock];
	}
	return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)theEvent
{
	return YES;
}

- (void)updateMouseFromEvent:(NSEvent *)theEvent
{
	NSPoint p = [self convertPoint:[theEvent locationInWindow] fromView:nil];
	[sLock lock];
	s_MacNative_ms_store_view_point(p, [NSEvent pressedMouseButtons]);
	[sLock unlock];
}

- (void)mouseDown:(NSEvent *)theEvent
{
	[self updateMouseFromEvent:theEvent];
}

- (void)mouseDragged:(NSEvent *)theEvent
{
	[self updateMouseFromEvent:theEvent];
}

- (void)mouseUp:(NSEvent *)theEvent
{
	[self updateMouseFromEvent:theEvent];
}

/* Finder file drop. mouseDragged stays the X68000 mouse. */
static int
sted_drop_song_path(id<NSDraggingInfo> sender, char *dst, size_t n)
{
	NSPasteboard *pb;
	NSArray *urls;
	NSURL *u;
	const char *fs;
	size_t len;

	if (sender == nil || dst == NULL || n == 0)
		return 0;
	pb = [sender draggingPasteboard];
	urls = [pb readObjectsForClasses:@[[NSURL class]]
				 options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
	if (urls == nil || [urls count] != 1)
		return 0;
	u = [urls objectAtIndex:0];
	if (u == nil || ![u isFileURL])
		return 0;
	fs = [u fileSystemRepresentation];
	if (!sted_finder_path_ok(fs))
		return 0;
	len = strlen(fs);
	if (len >= n)
		return 0;
	memcpy(dst, fs, len + 1);
	return 1;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender
{
	char path[PATHLEN];

	if (!sted_drop_song_path(sender, path, sizeof path))
		return NSDragOperationNone;
	if (!sted_finder_can_accept())
		return NSDragOperationNone;
	return NSDragOperationCopy;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender
{
	return [self draggingEntered:sender];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender
{
	return [self draggingEntered:sender] == NSDragOperationCopy;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender
{
	char path[PATHLEN];

	if (!sted_drop_song_path(sender, path, sizeof path))
		return NO;
	return sted_finder_receive(path) ? YES : NO;
}

- (void)rightMouseDown:(NSEvent *)theEvent
{
	[self updateMouseFromEvent:theEvent];
}

- (void)rightMouseDragged:(NSEvent *)theEvent
{
	[self updateMouseFromEvent:theEvent];
}

- (void)rightMouseUp:(NSEvent *)theEvent
{
	[self updateMouseFromEvent:theEvent];
}

/* One wheel notch becomes one UP or DOWN key. The hold bit stays clear,
   so roll_up / roll_down do not keep running. */
static CGFloat sWheelAccumY;

- (void)scrollWheel:(NSEvent *)theEvent
{
	CGFloat unit;
	CGFloat dy;

	if ([theEvent momentumPhase] != NSEventPhaseNone)
		return;
	dy = [theEvent scrollingDeltaY];
	if ([theEvent hasPreciseScrollingDeltas])
		unit = 24.0;
	else
		unit = 1.0;
	sWheelAccumY += dy;
	while (sWheelAccumY >= unit || sWheelAccumY <= -unit) {
		uint32_t key;
		if (sWheelAccumY >= unit) {
			sWheelAccumY -= unit;
			key = (uint32_t)x68k_up << 8;
		} else {
			sWheelAccumY += unit;
			key = (uint32_t)x68k_down << 8;
		}
		[sLock lock];
		s_RegisterKeyDown(key);
		[sLock unlock];
	}
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command
{
	NSTextField *tf = (NSTextField *)control;
	NSString *str = [tf stringValue];
	char *buf = (char *)sRequestAppKitArgs[1];
	int len = (int)(intptr_t)sRequestAppKitArgs[2];
	/* Match sinput exit codes: Return es=0 ecode=13, Esc es=1 ecode=27,
	   Down es=0 ecode=0x18 (FIND/REPLACE history). */
	if (command == @selector(insertNewline:) || command == @selector(moveDown:)) {
		if ([str getCString:buf maxLength:len encoding:NSShiftJISStringEncoding]) {
			[tf removeFromSuperview];
			[[sMainView window] makeFirstResponder:sMainView];
			es = 0;
			ecode = (command == @selector(moveDown:)) ? 0x18 : 13;
			sRequestAppKitCall = 0;
			return YES;
		} else {
			NSString *mes;
			if ([str canBeConvertedToEncoding:NSShiftJISStringEncoding]) {
				mes = @"The string is too long.";
			} else {
				mes = @"The string includes non-Shift-JIS characters.";
			}
			NSAlert *alert = [[NSAlert alloc] init];
			[alert setInformativeText:mes];
			[alert setAlertStyle:NSAlertStyleCritical];
			[alert runModal];
			[alert release];
			return YES;
		}
	} else if (command == @selector(cancelOperation:)) {
		/* Keep buf. FIND/REPLACE treat es==1 as cancel. */
		[tf removeFromSuperview];
		[[sMainView window] makeFirstResponder:sMainView];
		es = 1;
		ecode = 27;
		sRequestAppKitCall = 0;
		return YES;
	}
	return NO;
}

#define kGetKeyNoWaitOption 1
#define kGetKeyKeepInBufferOption 2
#define kGetKeySenseModifiersOption 4

+ (uint16_t)getKeyWithOptions:(int)optionFlags
{
	uint16_t ch = 0;
	uint32_t raw;
	int pt;
	while (1) {
		[sLock lock];
		raw = 0;
		for (pt = 0; pt < sKeyBufferCount; pt++) {
			raw = sKeyBuffer[(sKeyBufferBase + pt) % kKeyBufferMax];
			ch = (uint16_t)(raw & 0xffff);
			if ((optionFlags & kGetKeySenseModifiersOption) != 0 || ch < 0x7000)
				break;
		}
		if (pt < sKeyBufferCount) {
			if ((optionFlags & kGetKeyKeepInBufferOption) == 0) {
				/* Hide the binding's Ctrl/Opt on the next B_SFTSNS.
				   Bit 16 is a one-shot Shift from the Playback menu. */
				sKeySenseSuppress = (raw >> 16) & 6;
				if ((raw & 0x10000) != 0)
					sSynthShiftOnce = 1;
				sKeyBufferCount -= pt + 1;
				sKeyBufferBase = (sKeyBufferBase + pt + 1) % kKeyBufferMax;
			}
			[sLock unlock];
			break;
		}
		[sLock unlock];
		if (optionFlags & kGetKeyNoWaitOption) {
			ch = 0;
			break;
		}
		usleep(50000);  //  Wait for the main thread to handle the key event
	}
//	if (ch != 0)
//		printf("getKeyWithOptions %04x\n", ch);
	sLastKeyDown = ch;
	return ch;
}

#pragma mark "=== System setup functions ==="
			
void
MacNative_setup_default_path(void)
{
	NSString *pathString, *rsrcPathString;
	NSFileManager *fileManager = [NSFileManager defaultManager];

	pathString = [@"~/Library/Application Support/sted" stringByExpandingTildeInPath];
	if (![fileManager fileExistsAtPath: pathString]) {
		rsrcPathString = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent: @"conf"];
		[fileManager copyItemAtPath:rsrcPathString toPath:pathString error:NULL];
	}
	if (![pathString getFileSystemRepresentation: s_sted_default_path maxLength: 1000])
		s_sted_default_path[0] = 0;
}

/* NSDocumentDirectory follows a Documents folder the user moved, including
   iCloud Drive. path_set appends a slash, so one byte stays free. */
int
sted_default_documents_path(char *buf, size_t n)
{
	NSArray *urls;
	NSURL *url;
	NSString *path;

	if (buf == NULL || n < 3)
		return -1;
	buf[0] = 0;
	urls = [[NSFileManager defaultManager]
		URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask];
	if ([urls count] == 0)
		return -1;
	url = [urls objectAtIndex:0];
	path = [url path];
	if (path == nil || [path length] == 0)
		return -1;
	if (![path getFileSystemRepresentation:buf maxLength:n - 1]) {
		buf[0] = 0;
		return -1;
	}
	return 0;
}

/* Bundled gaiji. Read-only; not the Application Support copy. 0 on success. */
int
sted_bundled_fon_path(char *buf, size_t n)
{
	NSString *path;

	if (buf == NULL || n < 2)
		return -1;
	buf[0] = 0;
	path = [[NSBundle mainBundle] pathForResource:@"sted2" ofType:@"fon"];
	if (path == nil || [path length] == 0)
		return -1;
	if (![path getFileSystemRepresentation:buf maxLength:n - 1]) {
		buf[0] = 0;
		return -1;
	}
	return 0;
}

/* Glyph tables stay 16 rows until the text buffer itself is rebuilt.
   cellHeight is accepted so a later display size can call this again. */
#define kFontCellHeight 16
#define kFontHalfBytes (kFontCellHeight * 160)
#define kFontKanjiBytes (kFontCellHeight * 2 * 47 * 188)

static void s_font_capture_base(void)
{
	if (sFontDataBase == NULL) {
		sFontDataBase = (uint8_t *)malloc(kFontHalfBytes);
		sKanjiDataBase = (uint8_t *)malloc(kFontKanjiBytes);
	}
	if (sFontDataBase == NULL || sKanjiDataBase == NULL)
		return;
	memcpy(sFontDataBase, sFontData, kFontHalfBytes);
	memcpy(sKanjiDataBase, sKanjiData, kFontKanjiBytes);
}

static void s_font_restore_base(void)
{
	if (sFontDataBase == NULL || sKanjiDataBase == NULL)
		return;
	memcpy(sFontData, sFontDataBase, kFontHalfBytes);
	memcpy(sKanjiData, sKanjiDataBase, kFontKanjiBytes);
}

static void s_cnf_take_mac_font(const char *path, char *name, size_t nlen)
{
	FILE *fp;
	char line[1024];
	char alt[PATHLEN];
	const char *base;

	fp = fopen2((char *)path, "rb");
	if (fp == NULL && s_sted_default_path[0] != 0) {
		base = strrchr(path, '/');
		snprintf(alt, sizeof alt, "%s/%s", s_sted_default_path, base ? base + 1 : path);
		fp = fopen2(alt, "rb");
	}
	if (fp == NULL)
		return;
	while (fgets(line, sizeof line, fp) != NULL) {
		char *p = line;
		size_t n;
		while (*p == ' ' || *p == '\t')
			p++;
		if (strncasecmp(p, "#mac_font=", 10) != 0)
			continue;
		p += 10;
		while (*p == ' ' || *p == '\t')
			p++;
		n = strlen(p);
		while (n > 0 && (p[n - 1] == '\n' || p[n - 1] == '\r' || p[n - 1] == ' ' || p[n - 1] == '\t'))
			p[--n] = 0;
		if (n >= nlen)
			n = nlen - 1;
		memcpy(name, p, n);
		name[n] = 0;
	}
	fclose(fp);
}

static void s_load_mac_font_setting(int argc, char **argv, char *name, size_t nlen)
{
	char path[PATHLEN];
	const char *argv0;
	const char *home;

	name[0] = 0;
	argv0 = (argc > 0 && argv != NULL && argv[0] != NULL) ? argv[0] : "sted2";
	strmfe(path, sizeof path, argv0, "cnf");
	s_cnf_take_mac_font(path, name, nlen);
	strmfe(path, sizeof path, argv0, "cf2");
	s_cnf_take_mac_font(path, name, nlen);
	home = getenv("HOME");
	if (home != NULL && home[0] != 0) {
		snprintf(path, sizeof path, "%s/.sted2rc", home);
		s_cnf_take_mac_font(path, name, nlen);
	}
}

static CTFontRef s_font_fitted(NSString *psName, CGFloat targetW, CGFloat targetH, UniChar sample)
{
	CTFontRef probe, fitted;
	CGFloat ascent, descent, body, advw, sy, sx, fit;
	CGGlyph glyph;
	CGSize adv;

	probe = CTFontCreateWithName((CFStringRef)psName, targetH, NULL);
	if (probe == NULL)
		return NULL;
	ascent = CTFontGetAscent(probe);
	descent = CTFontGetDescent(probe);
	body = ascent + descent;
	if (body < 1.0)
		body = 1.0;
	advw = targetW;
	glyph = 0;
	if (CTFontGetGlyphsForCharacters(probe, &sample, &glyph, 1) && glyph != 0) {
		CTFontGetAdvancesForGlyphs(probe, kCTFontOrientationHorizontal, &glyph, &adv, 1);
		if (adv.width > 0.5)
			advw = adv.width;
	}
	CFRelease(probe);
	sy = targetH / body;
	sx = targetW / advw;
	fit = (sy < sx) ? sy : sx;
	if (fit <= 0.0)
		fit = 1.0;
	fitted = CTFontCreateWithName((CFStringRef)psName, targetH * fit, NULL);
	return fitted;
}

static int s_draw_cell(CTFontRef font, CGGlyph glyph, int cellW, int cellH, uint8_t *dst)
{
	uint8_t *pix, tmp[16 * 2], *src;
	CGColorSpaceRef cs;
	CGContextRef ctx;
	CGPoint pos;
	int y, x, any, bytesPerRow;

	pix = (uint8_t *)calloc((size_t)cellW * (size_t)cellH, 1);
	if (pix == NULL)
		return 0;
	cs = CGColorSpaceCreateDeviceGray();
	ctx = CGBitmapContextCreate(pix, (size_t)cellW, (size_t)cellH, 8, (size_t)cellW, cs, (CGBitmapInfo)kCGImageAlphaNone);
	CGColorSpaceRelease(cs);
	if (ctx == NULL) {
		free(pix);
		return 0;
	}
	CGContextSetShouldAntialias(ctx, false);
	CGContextSetAllowsAntialiasing(ctx, false);
	CGContextSetShouldSmoothFonts(ctx, false);
	CGContextSetAllowsFontSmoothing(ctx, false);
	CGContextSetGrayFillColor(ctx, 1.0, 1.0);
	pos = CGPointMake(0, CTFontGetDescent(font));
	CTFontDrawGlyphs(font, &glyph, &pos, 1, ctx);
	CGContextRelease(ctx);

	bytesPerRow = (cellW + 7) / 8;
	memset(tmp, 0, sizeof tmp);
	any = 0;
	for (y = 0; y < cellH; y++) {
		src = pix + y * cellW;
		for (x = 0; x < cellW; x++) {
			if (src[x] >= 128) {
				tmp[y * bytesPerRow + x / 8] |= (uint8_t)(1 << (x % 8));
				any = 1;
			}
		}
	}
	free(pix);
	if (any && sLock != nil)
		[sLock lock];
	if (any)
		memcpy(dst, tmp, (size_t)bytesPerRow * (size_t)cellH);
	if (any && sLock != nil)
		[sLock unlock];
	return any;
}

static const char kBundledFontPSName[] = "KH-Dot-Kodenmachou-16";

static int s_nsfont_installed(const char *name)
{
	NSFont *font;
	if (name == NULL || name[0] == 0)
		return 0;
	font = [NSFont fontWithName:[NSString stringWithUTF8String:name] size:(CGFloat)kFontCellHeight];
	return font != nil;
}

/* Use a font already registered under this PostScript name.
   Otherwise register the copy in the application bundle. */
static int s_register_bundled_kodenmachou(void)
{
	NSString *path;
	NSURL *url;
	if (s_nsfont_installed(kBundledFontPSName))
		return 1;
	path = [[NSBundle mainBundle] pathForResource:@"KH-Dot-Kodenmachou-16" ofType:@"ttf"];
	if (path == nil)
		return 0;
	url = [NSURL fileURLWithPath:path];
	CTFontManagerRegisterFontsForURL((CFURLRef)url, kCTFontManagerScopeProcess, NULL);
	return s_nsfont_installed(kBundledFontPSName);
}

static void s_apply_mac_font_main(const char *name, int cellHeight)
{
	NSFont *nsfont;
	NSString *psName;
	CTFontRef halfFont, fullFont;
	int i, j, nHalf, nKanji;
	UniChar sample;

	if (sFontData == NULL || sKanjiData == NULL)
		return;
	if (cellHeight != kFontCellHeight)
		cellHeight = kFontCellHeight;
	if (name == NULL)
		name = "";
	if (strcmp(sAppliedMacFont, name) == 0 && sAppliedCellHeight == cellHeight)
		return;
	strncpy(sAppliedMacFont, name, sizeof sAppliedMacFont - 1);
	sAppliedMacFont[sizeof sAppliedMacFont - 1] = 0;
	if (sCnfMacFontName[0] == 0) {
		strncpy(sCnfMacFontName, name, sizeof sCnfMacFontName - 1);
		sCnfMacFontName[sizeof sCnfMacFontName - 1] = 0;
	}
	sAppliedCellHeight = cellHeight;
	s_font_restore_base();
	if (name[0] == 0)
		return;

	nsfont = [NSFont fontWithName:[NSString stringWithUTF8String:name] size:(CGFloat)cellHeight];
	if (nsfont == nil) {
		NSAlert *alert = [[NSAlert alloc] init];
		[alert setMessageText:@"フォントが見つかりません"];
		[alert setInformativeText:[NSString stringWithFormat:@"「%@」は使えません。", UTF8CString(name)]];
		[alert setAlertStyle:NSAlertStyleWarning];
		[alert runModal];
		[alert release];
		return;
	}

	psName = [nsfont fontName];
	sample = 'M';
	halfFont = s_font_fitted(psName, 8.0, (CGFloat)cellHeight, sample);
	sample = 0x4E00; /* 一 */
	fullFont = s_font_fitted(psName, 16.0, (CGFloat)cellHeight, sample);
	nHalf = 0;
	nKanji = 0;

	if (halfFont != NULL) {
		for (i = 0; i < 160; i++) {
			UniChar cp;
			CGGlyph glyph = 0;
			if (i < 95)
				cp = (UniChar)(0x20 + i);
			else if (i >= 97 && i <= 159)
				cp = (UniChar)(0xFF61 + (i - 97));
			else
				continue;
			if (!CTFontGetGlyphsForCharacters(halfFont, &cp, &glyph, 1) || glyph == 0)
				continue;
			if (s_draw_cell(halfFont, glyph, 8, cellHeight, sFontData + i * cellHeight))
				nHalf++;
		}
		CFRelease(halfFont);
	}

	if (fullFont != NULL) {
		for (i = 0; i < 47; i++) {
			for (j = 0; j < 188; j++) {
				unsigned char bytes[2];
				int c1, c2, scode;
				NSString *s;
				CGGlyph glyph = 0;
				UniChar cp;
				c1 = (i < 31) ? i + 0x81 : i + (0xe0 - 31);
				c2 = (j < 63) ? j + 0x40 : j + (0x80 - 63);
				scode = (c1 << 8) | c2;
				if ((scode >= 0xeb9f && scode <= 0xebfc) || (scode >= 0xec40 && scode <= 0xec9e))
					continue;
				bytes[0] = (unsigned char)c1;
				bytes[1] = (unsigned char)c2;
				s = [[NSString alloc] initWithBytes:bytes length:2 encoding:NSShiftJISStringEncoding];
				if (s == nil || [s length] != 1) {
					[s release];
					continue;
				}
				cp = [s characterAtIndex:0];
				[s release];
				if (cp == 0xFFFD)
					continue;
				if (!CTFontGetGlyphsForCharacters(fullFont, &cp, &glyph, 1) || glyph == 0)
					continue;
				if (s_draw_cell(fullFont, glyph, 16, cellHeight, sKanjiData + (i * 188 + j) * 32))
					nKanji++;
			}
		}
		CFRelease(fullFont);
	}
	NSLog(@"mac_font \"%@\": halfwidth %d, kanji %d", UTF8CString(name), nHalf, nKanji);
}

static char sPendingMacFont[256];

static void s_alert_font(NSString *message, NSString *info)
{
	NSAlert *alert = [[NSAlert alloc] init];
	[alert setMessageText:message];
	[alert setInformativeText:info];
	[alert setAlertStyle:NSAlertStyleWarning];
	[alert runModal];
	[alert release];
}

static void s_use_mac_font_main(const char *requested)
{
	int haveBundled;
	haveBundled = s_register_bundled_kodenmachou();
	if (requested != NULL && requested[0] != 0 && s_nsfont_installed(requested)) {
		s_apply_mac_font_main(requested, kFontCellHeight);
		return;
	}
	if (requested != NULL && requested[0] != 0 && strcmp(requested, kBundledFontPSName) != 0) {
		if (haveBundled) {
			s_alert_font(@"フォントが見つかりません",
				[NSString stringWithFormat:@"「%@」は使えません。同梱の %@ で表示します。",
					UTF8CString(requested), UTF8CString(kBundledFontPSName)]);
		} else {
			s_alert_font(@"フォントが見つかりません",
				[NSString stringWithFormat:@"「%@」は使えません。同梱の %@.ttf もありません。",
					UTF8CString(requested), UTF8CString(kBundledFontPSName)]);
		}
	} else if (!haveBundled) {
		s_alert_font(@"フォントが見つかりません",
			[NSString stringWithFormat:@"同梱の %@.ttf がありません。", UTF8CString(kBundledFontPSName)]);
	}
	if (haveBundled)
		s_apply_mac_font_main(kBundledFontPSName, kFontCellHeight);
}

static void s_use_mac_font(const char *requested)
{
	if (requested == NULL)
		requested = "";
	if ([NSThread isMainThread]) {
		s_use_mac_font_main(requested);
		return;
	}
	strncpy(sPendingMacFont, requested, sizeof sPendingMacFont - 1);
	sPendingMacFont[sizeof sPendingMacFont - 1] = 0;
	dispatch_sync(dispatch_get_main_queue(), ^{
		s_use_mac_font_main(sPendingMacFont);
	});
}

void
MacNative_start_main(int (*mainPtr)(int, char **), int argc, char **argv)
{
	NSArray *args;
	char macFont[256];

	MacNative_setup_default_path();

	/*  Glyph tables start empty. The bundled TTF, or #mac_font=, fills them.  */
	sFontData = (uint8_t *)calloc(kFontHalfBytes, 1);
	sKanjiData = (uint8_t *)calloc(kFontKanjiBytes, 1);
	s_font_capture_base();
	s_load_mac_font_setting(argc, argv, macFont, sizeof macFont);
	if (macFont[0] != 0) {
		strncpy(sCnfMacFontName, macFont, sizeof sCnfMacFontName - 1);
		sCnfMacFontName[sizeof sCnfMacFontName - 1] = 0;
	}
	s_use_mac_font(macFont);

	/*  Initialize CoreMIDI  */
	CoreMIDIInitIfNeeded();
	CoreMIDISelectDeviceForPort(0, 0);
	CoreMIDISelectDeviceForPort(1, 1);

	args = [NSArray arrayWithObjects:
			[NSValue valueWithPointer: mainPtr],
			[NSNumber numberWithInt: argc],
			[NSValue valueWithPointer: argv], nil];
	
	NSThread *thread = [[[NSThread alloc] initWithTarget:[NSApp delegate] selector:@selector(startX68kThread:) object:args] autorelease];
	[thread setStackSize:4*1024*1024];  //  4MB should be sufficient (the default 512K may be too small)
	[thread start];
}


static int sMainWindowShown;

static void
s_present_main_window_main(void)
{
	NSWindow *w;

	if (sMainWindowShown || sMainView == nil)
		return;
	w = [sMainView window];
	if (w == nil || sTextVram == nil || sGraphVram == nil || sCompositeBitmap == nil)
		return;

	sTextInvalRect = NSMakeRect(0, 0, sTextWidth, sTextHeight);
	sGraphInvalRect = sTextInvalRect;
	[sMainView timerHandler:nil];

	[w setAlphaValue:0];
	[NSApp activateIgnoringOtherApps:YES];
	[w makeKeyAndOrderFront:nil];
	[w display];
	[w setAlphaValue:1];
	sMainWindowShown = 1;
}

void
MacNative_present_main_window(void)
{
	if (sMainWindowShown || sMainView == nil)
		return;
	if ([NSThread isMainThread]) {
		s_present_main_window_main();
		return;
	}
	dispatch_sync(dispatch_get_main_queue(), ^{
		s_present_main_window_main();
	});
}

/* Present dirty VRAM immediately (used before key_wait parks on usleep). */
static void
s_display_flush_main(void)
{
	NSRect rect;

	if (sMainView == nil)
		return;
	rect = NSUnionRect(sTextInvalRect, sGraphInvalRect);
	if (rect.size.width == 0.0 || rect.size.height == 0.0)
		return;
	[sMainView timerHandler:nil];
}

void
MacNative_display_flush(void)
{
	if (sMainView == nil)
		return;
	if ([NSThread isMainThread]) {
		s_display_flush_main();
		return;
	}
	dispatch_sync(dispatch_get_main_queue(), ^{
		s_display_flush_main();
	});
}

void
MacNative_init_window(void)
{
	iswindowopened = 1;
}

void
MacNative_close_window(void)
{
}

void
MacNative_register_key(const char *str)
{
	char buf[128];
	char *p, *q, *r;
	int code, mask, n;
	uint32_t ul;
	static struct {
		const char *symbol;
		int code;
	} s_x68k_keysym_table[] = {
		{ "TOROKU", x68k_touroku },
		{ "HELP", x68k_help },
		{ "KIGOU", x68k_kigou },
		{ "KIGO", x68k_kigou },
		{ "KANA", x68k_kana },
		{ "DEL", x68k_del },
		{ "HOME", x68k_home },
		{ "RUP", x68k_rollup },
		{ "RDOWN", x68k_rolldown },
		{ "CLR", x68k_clr },
		{ "INS", x68k_ins },
		{ "UNDO", x68k_undo },
		{ "OPT1", x68k_opt1 },
		{ "OPT2", x68k_opt2 },
		{ NULL, 0 }
	};
		
	strncpy(buf, str, 127);
	buf[127] = 0;
	p = buf + 5;   /*  skip 'KEY_'  */
	code = 0;
	q = strsep(&p, "=");
	while ((r = strrchr(q, ' ')) != NULL)
		*r = 0;
	if (strncasecmp(q, "XF", 2) == 0 && (n = atoi(q + 2)) >= 1 && n <= 5) {
		code = x68k_xf1 + n - 1;
	} else if (strncasecmp(q, "F", 1) == 0 && (n = atoi(q + 1)) >= 1 && n <= 10) {
		code = x68k_f1 + n - 1;
	} else if (strcasecmp(q, "TOROKU") == 0) {
		code = x68k_touroku;
	} else if (strcasecmp(q, "HELP") == 0) {
		code = x68k_help;
	} else if (strcasecmp(q, "KIGOU") == 0 || strcasecmp(q, "KIGO") == 0) {
		code = x68k_kigou;
	} else if (strcasecmp(q, "KANA") == 0) {
		code = x68k_kana;
	} else if (strcasecmp(q, "OPT1") == 0) {
		code = x68k_opt1;
	} else if (strcasecmp(q, "OPT2") == 0) {
		code = x68k_opt2;
	} else {
		for (n = 0; s_x68k_keysym_table[n].symbol != NULL; n++) {
			if (strcasecmp(q, s_x68k_keysym_table[n].symbol) == 0) {
				code = s_x68k_keysym_table[n].code;
				break;
			}
		}
	}
	
	if (code == 0)
		return;

	while ((q = strsep(&p, " ")) != NULL) {
		if (*q == 0)
			continue;
		mask = 0;
		/* option-- means Option + '-'; only split on '-' when the
		   left token is a modifier. */
		for (;;) {
			char *dash = (q != NULL) ? strchr(q, '-') : NULL;
			if (dash == NULL || dash == q)
				break;
			*dash = 0;
			r = q;
			q = dash + 1;
			if (strcasecmp(r, "c") == 0 || strcasecmp(r, "ctrl") == 0 || strcasecmp(r, "control") == 0)
				mask |= 2;
			else if (strcasecmp(r, "o") == 0 || strcasecmp(r, "opt") == 0 || strcasecmp(r, "option") == 0)
				mask |= 4;
			else {
				*dash = '-';
				q = r;
				break;
			}
		}
		if (q == NULL)
			continue;
		if (*q == 0)
			q = "-";
		if (strcasecmp(q, "space") == 0)
			n = ' ';
		else if (strcasecmp(q, "up") == 0)
			n = NSUpArrowFunctionKey;
		else if (strcasecmp(q, "down") == 0)
			n = NSDownArrowFunctionKey;
		else if (strcasecmp(q, "left") == 0)
			n = NSLeftArrowFunctionKey;
		else if (strcasecmp(q, "right") == 0)
			n = NSRightArrowFunctionKey;
		else if (tolower(*q) == 'f' && (n = atoi(q + 1)) >= 1 && n <= 12)
			n = NSF1FunctionKey - 1 + n;
		else if (strcasecmp(q, "delete") == 0)
			n = NSDeleteFunctionKey;
		else if (strcasecmp(q, "home") == 0)
			n = NSHomeFunctionKey;
		else if (strcasecmp(q, "end") == 0)
			n = NSEndFunctionKey;
		else if (strcasecmp(q, "page_up") == 0)
			n = NSPageUpFunctionKey;
		else if (strcasecmp(q, "page_down") == 0)
			n = NSPageDownFunctionKey;
		else if (strcasecmp(q, "clear") == 0)
			n = NSClearLineFunctionKey;
		else if (strcasecmp(q, "insert") == 0)
			n = NSInsertFunctionKey;
		else if (strcasecmp(q, "eisu") == 0)
			n = kMacEisuToken;
		else if (strcasecmp(q, "kana") == 0)
			n = kMacKanaToken;
		else if (strlen(q) == 1)
			n = tolower(*q) & 127;
		else n = 0;
		/*  Look up the table, and replace the entry if present  */
		ul = n | ((uint32_t)mask << 16);
		for (n = 0; n < 127; n++) {
			if (s_x68k_special_key[n] == 0
			|| (s_x68k_special_key[n] & 0x00ffffff) == ul) {
				s_x68k_special_key[n] = (ul | ((uint32_t)code << 24));
				break;
			}
		}
	}		
}

void
MacNative_register_midi_device(const char *str)
{
	char buf[512];
	char *p, *q, *r;
	int n;
	uint8_t input_flag;

	strncpy(buf, str, sizeof buf - 1);
	buf[sizeof buf - 1] = 0;
	p = buf + 13;  /*  skip "#midi_device_"  */
	q = strsep(&p, "=");
	while ((r = strrchr(q, ' ')) != NULL)
		*r = 0;	
	if (strcasecmp(q, "output_clock") == 0) {
		int clk[2];
		int nclk = 0;
		clk[0] = clk[1] = 0;
		while ((q = strsep(&p, ",")) != NULL && nclk < 2) {
			while (*q == ' ' || *q == '\t')
				q++;
			clk[nclk++] = atoi(q) != 0;
		}
		[MIDISettingsController noteOutputClock:clk[0] port:MIDI_PORT_A];
		[MIDISettingsController noteOutputClock:clk[1] port:MIDI_PORT_B];
		return;
	}
	if (strcasecmp(q, "input") == 0) {
		input_flag = 1;
	} else if (strcasecmp(q, "output") == 0) {
		input_flag = 0;
	} else return;

	n = 0;
	while ((q = strsep(&p, ",")) != NULL) {
		while (*q == ' ' || *q == '\t')
			q++;
		if (*q == 0)
			continue;
		if (input_flag == 0)
			[MIDISettingsController noteOutputDeviceName:q port:n];
		else
			[MIDISettingsController noteInputDeviceName:q];
		n++;
	}
}

static float
parse_dot_float(const char *s)
{
	int sign = 1;
	double v = 0.0;
	double place = 0.1;

	if (s == NULL)
		return 0.0f;
	while (*s == ' ' || *s == '\t')
		s++;
	if (*s == '+')
		s++;
	else if (*s == '-') {
		sign = -1;
		s++;
	}
	while (*s >= '0' && *s <= '9') {
		v = v * 10.0 + (double)(*s - '0');
		s++;
	}
	if (*s == '.') {
		s++;
		while (*s >= '0' && *s <= '9') {
			v += (double)(*s - '0') * place;
			place *= 0.1;
			s++;
		}
	}
	return (float)(sign * v);
}

static NSString *
DotFloat(double v, int decimals)
{
	int scale = 1;
	int i, neg, whole, frac;
	double a;

	for (i = 0; i < decimals; i++)
		scale *= 10;
	neg = v < 0.0;
	a = neg ? -v : v;
	a = floor(a * (double)scale + 0.5);
	whole = (int)(a / (double)scale);
	frac = (int)a - whole * scale;
	if (decimals <= 1)
		return [NSString stringWithFormat:@"%@%d.%d", neg ? @"-" : @"", whole, frac];
	if (decimals >= 3)
		return [NSString stringWithFormat:@"%@%d.%03d", neg ? @"-" : @"", whole, frac];
	return [NSString stringWithFormat:@"%@%d.%02d", neg ? @"-" : @"", whole, frac];
}

void
MacNative_configure_mac_settings(const char *line)
{
	if (strncasecmp(line, "#KEY_", 5) == 0)
		MacNative_register_key(line);
	if (strncasecmp(line, "#MIDI_DEVICE_", 13) == 0)
		MacNative_register_midi_device(line);
	/* font2 before font: the latter is a prefix of the former. */
	if (strncasecmp(line, "#dls_synth_font2=", 17) == 0) {
		const char *p = line + 17;
		while (*p == ' ' || *p == '\t')
			p++;
		CoreMIDISetDLSSynthFontForPort(1, p);
	} else if (strncasecmp(line, "#dls_synth_font=", 16) == 0) {
		const char *p = line + 16;
		while (*p == ' ' || *p == '\t')
			p++;
		/* Legacy single key: apply to both DLS ports. */
		CoreMIDISetDLSSynthFont(p);
	}
	if (strncasecmp(line, "#dls_synth_reverbtype=", 22) == 0) {
		DLSInternalReverb bus;
		CoreMIDIGetDLSInternalReverb(&bus);
		bus.useReverb = 1;
		bus.roomType = atoi(line + 22);
		CoreMIDISetDLSInternalReverb(&bus);
	}
	if (strncasecmp(line, "#dls_output_device=", 19) == 0) {
		const char *p = line + 19;
		while (*p == ' ' || *p == '\t')
			p++;
		CoreMIDISetDLSOutputDevice(p);
	}
	if (strncasecmp(line, "#dls_total_effect=", 18) == 0
	 || strncasecmp(line, "#dls_eq_global_gain=", 20) == 0
	 || strncasecmp(line, "#dls_bass_gain=", 15) == 0
	 || strncasecmp(line, "#dls_treble_gain=", 17) == 0
	 || strncasecmp(line, "#dls_reverb_type=", 17) == 0
	 || strncasecmp(line, "#dls_reverb_mix=", 16) == 0
	 || strncasecmp(line, "#dls_limiter_boost=", 19) == 0
	 || strncasecmp(line, "#dls_mixer_dls=", 15) == 0
	 || strncasecmp(line, "#dls_mixer_dls2=", 16) == 0
	 || strncasecmp(line, "#dls_mixer_amy=", 15) == 0
	 || strncasecmp(line, "#dls_volume=", 12) == 0) {
		DLSEffectSettings fx;
		CoreMIDIGetDLSEffects(&fx);
		if (strncasecmp(line, "#dls_total_effect=", 18) == 0)
			fx.totalEffect = atoi(line + 18);
		else if (strncasecmp(line, "#dls_eq_global_gain=", 20) == 0)
			fx.globalGain = parse_dot_float(line + 20);
		else if (strncasecmp(line, "#dls_bass_gain=", 15) == 0)
			fx.bassGain = parse_dot_float(line + 15);
		else if (strncasecmp(line, "#dls_treble_gain=", 17) == 0)
			fx.trebleGain = parse_dot_float(line + 17);
		else if (strncasecmp(line, "#dls_reverb_type=", 17) == 0)
			fx.reverbPreset = atoi(line + 17);
		else if (strncasecmp(line, "#dls_reverb_mix=", 16) == 0)
			fx.reverbMix = parse_dot_float(line + 16);
		else if (strncasecmp(line, "#dls_limiter_boost=", 19) == 0)
			fx.limiterBoost = parse_dot_float(line + 19);
		else if (strncasecmp(line, "#dls_mixer_dls2=", 16) == 0)
			fx.dlsVolume2 = parse_dot_float(line + 16);
		else if (strncasecmp(line, "#dls_mixer_dls=", 15) == 0)
			fx.dlsVolume = parse_dot_float(line + 15);
		else if (strncasecmp(line, "#dls_mixer_amy=", 15) == 0)
			fx.amyVolume = parse_dot_float(line + 15);
		else
			fx.volume = parse_dot_float(line + 12);
		CoreMIDISetDLSEffects(&fx);
	}
	if (strncasecmp(line, "#mac_font=", 10) == 0) {
		const char *p = line + 10;
		char name[256];
		size_t n;
		while (*p == ' ' || *p == '\t')
			p++;
		n = strlen(p);
		while (n > 0 && (p[n - 1] == '\n' || p[n - 1] == '\r' || p[n - 1] == ' ' || p[n - 1] == '\t'))
			n--;
		if (n >= sizeof name)
			n = sizeof name - 1;
		memcpy(name, p, n);
		name[n] = 0;
		strncpy(sCnfMacFontName, name, sizeof sCnfMacFontName - 1);
		sCnfMacFontName[sizeof sCnfMacFontName - 1] = 0;
		s_use_mac_font(name);
	}
}

static int
cnf_is_file(const char *path)
{
	struct stat st;
	return path != NULL && path[0] != 0 && stat(path, &st) == 0 && S_ISREG(st.st_mode);
}

/*  Same search as defload: beside the executable, then Application Support. */
static int
resolve_sted2_cnf(char *path, size_t pathSize)
{
	char tmp[PATHLEN];
	const char *argv0;
	const char *base;

	argv0 = (sted_saved_argc > 0 && sted_saved_argv != NULL && sted_saved_argv[0] != NULL)
		? sted_saved_argv[0] : "sted2";
	strmfe(tmp, sizeof tmp, argv0, "cnf");
	if (cnf_is_file(tmp)) {
		strlcpy(path, tmp, pathSize);
		return 1;
	}
	if (s_sted_default_path[0] != 0) {
		base = strrchr(tmp, '/');
		snprintf(path, pathSize, "%s/%s", s_sted_default_path, base != NULL ? base + 1 : tmp);
		if (cnf_is_file(path))
			return 1;
	}
	path[0] = 0;
	return 0;
}

/*  Retired key. Dropped on save; the DLS reverb bus is always on. */
static int
cnf_line_is_dls_use_reverb(const char *s)
{
	if (s == NULL)
		return 0;
	while (*s == ' ' || *s == '\t')
		s++;
	if (*s == '*') {
		s++;
		while (*s == ' ' || *s == '\t')
			s++;
	}
	return strncasecmp(s, "#dls_synth_use_reverb=", 22) == 0;
}

/*  keys[0] is the sound bank. allowComment accepts a leading '*'. */
static int
cnf_line_key(const char *s, const char *const *keys, int nkeys, int allowComment)
{
	int k;

	if (s == NULL)
		return -1;
	while (*s == ' ' || *s == '\t')
		s++;
	if (*s == '*') {
		if (!allowComment)
			return -1;
		s++;
		while (*s == ' ' || *s == '\t')
			s++;
	}
	{
		int best = -1;
		size_t bestLen = 0;

		/* Longest match: "#dls_synth_font2=" must win over "#dls_synth_font=". */
		for (k = 0; k < nkeys; k++) {
			size_t len = strlen(keys[k]);
			if (len > bestLen && strncasecmp(s, keys[k], len) == 0) {
				best = k;
				bestLen = len;
			}
		}
		return best;
	}
}

/* Replace the value of an active #thrumode= line. Returns nil if this line is not one. */
static NSString *
ReplaceThruModeLine(NSString *line, int on, int *matched)
{
	NSUInteger i, n, valAt, valEnd;
	unichar c;
	NSString *key;

	*matched = 0;
	n = [line length];
	i = 0;
	while (i < n) {
		c = [line characterAtIndex:i];
		if (c != ' ' && c != '\t')
			break;
		i++;
	}
	if (i < n && [line characterAtIndex:i] == '*')
		return nil;
	if (n - i < 9)
		return nil;
	key = [line substringWithRange:NSMakeRange(i, 9)];
	if ([key caseInsensitiveCompare:@"#thrumode"] != NSOrderedSame)
		return nil;
	i += 9;
	while (i < n) {
		c = [line characterAtIndex:i];
		if (c != ' ' && c != '\t')
			break;
		i++;
	}
	if (i >= n || [line characterAtIndex:i] != '=')
		return nil;
	i++;
	while (i < n) {
		c = [line characterAtIndex:i];
		if (c != ' ' && c != '\t')
			break;
		i++;
	}
	valAt = i;
	while (i < n) {
		c = [line characterAtIndex:i];
		if (c == ' ' || c == '\t' || c == '*')
			break;
		i++;
	}
	valEnd = i;
	*matched = 1;
	return [NSString stringWithFormat:@"%@%@%@",
		[line substringToIndex:valAt],
		on ? @"on" : @"off",
		[line substringFromIndex:valEnd]];
}

const char *
MacNative_mac_font_name(void)
{
	if (sCnfMacFontName[0] != 0)
		return sCnfMacFontName;
	if (sAppliedMacFont[0] != 0)
		return sAppliedMacFont;
	return kBundledFontPSName;
}

/* Replace the value of an active #mac_font= line. Returns nil if not one. */
static NSString *
ReplaceMacFontLine(NSString *line, NSString *psName, int *matched)
{
	NSUInteger i, n, valAt;
	unichar c;
	NSString *key;

	*matched = 0;
	n = [line length];
	i = 0;
	while (i < n) {
		c = [line characterAtIndex:i];
		if (c != ' ' && c != '\t')
			break;
		i++;
	}
	if (i < n && [line characterAtIndex:i] == '*')
		return nil;
	if (n - i < 9)
		return nil;
	key = [line substringWithRange:NSMakeRange(i, 9)];
	if ([key caseInsensitiveCompare:@"#mac_font"] != NSOrderedSame)
		return nil;
	i += 9;
	while (i < n) {
		c = [line characterAtIndex:i];
		if (c != ' ' && c != '\t')
			break;
		i++;
	}
	if (i >= n || [line characterAtIndex:i] != '=')
		return nil;
	i++;
	while (i < n) {
		c = [line characterAtIndex:i];
		if (c != ' ' && c != '\t')
			break;
		i++;
	}
	valAt = i;
	*matched = 1;
	return [NSString stringWithFormat:@"%@%@",
		[line substringToIndex:valAt], psName];
}

int
MacNative_save_mac_font(const char *psName)
{
	char path[PATHLEN];
	NSString *filePath, *name, *text, *out, *nl;
	NSError *err = nil;
	NSStringEncoding enc = 0;
	NSMutableArray *lines;
	NSUInteger i, n;
	int matched = 0;
	int any = 0;

	if (psName == NULL || psName[0] == 0)
		return -1;
	name = [NSString stringWithUTF8String:psName];
	if (name == nil)
		return -1;
	if (!resolve_sted2_cnf(path, sizeof path)) {
		NSLog(@"sted2.cnf was not found; mac font was not saved");
		return -1;
	}
	filePath = [NSString stringWithUTF8String:path];
	text = [NSString stringWithContentsOfFile:filePath usedEncoding:&enc error:&err];
	if (text == nil) {
		enc = NSUTF8StringEncoding;
		err = nil;
		text = [NSString stringWithContentsOfFile:filePath encoding:NSUTF8StringEncoding error:&err];
	}
	if (text == nil) {
		NSLog(@"could not read %@: %@", filePath, err);
		return -1;
	}
	if ([text rangeOfString:@"\r\n"].location != NSNotFound)
		nl = @"\r\n";
	else if ([text rangeOfString:@"\r"].location != NSNotFound)
		nl = @"\r";
	else
		nl = @"\n";
	text = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
	text = [text stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
	lines = [NSMutableArray arrayWithArray:[text componentsSeparatedByString:@"\n"]];
	n = [lines count];
	for (i = 0; i < n; i++) {
		NSString *replaced = ReplaceMacFontLine([lines objectAtIndex:i], name, &matched);
		if (replaced == nil)
			continue;
		any = 1;
		[lines replaceObjectAtIndex:i withObject:replaced];
	}
	if (!any) {
		NSString *added = [NSString stringWithFormat:@"#mac_font=%@", name];
		if (n > 0 && [[lines lastObject] length] == 0)
			[lines insertObject:added atIndex:n - 1];
		else
			[lines addObject:added];
	}
	out = [lines componentsJoinedByString:nl];
	if (![out hasSuffix:nl])
		out = [out stringByAppendingString:nl];
	if (enc == 0)
		enc = NSUTF8StringEncoding;
	err = nil;
	if (![out writeToFile:filePath atomically:YES encoding:enc error:&err]) {
		NSLog(@"could not write %@: %@", filePath, err);
		return -1;
	}
	strncpy(sCnfMacFontName, psName, sizeof sCnfMacFontName - 1);
	sCnfMacFontName[sizeof sCnfMacFontName - 1] = 0;
	return 0;
}

int
MacNative_save_thrumode(int on)
{
	char path[PATHLEN];
	NSString *filePath;
	NSError *err = nil;
	NSStringEncoding enc = 0;
	NSString *text, *out, *nl;
	NSMutableArray *lines;
	NSUInteger i, n;
	int matched = 0;
	int any = 0;

	on = on ? 1 : 0;
	thrumode = (char)on;
	if (!resolve_sted2_cnf(path, sizeof path)) {
		NSLog(@"sted2.cnf was not found; THRU mode was not saved");
		return -1;
	}
	filePath = [NSString stringWithUTF8String:path];
	text = [NSString stringWithContentsOfFile:filePath usedEncoding:&enc error:&err];
	if (text == nil) {
		enc = NSUTF8StringEncoding;
		err = nil;
		text = [NSString stringWithContentsOfFile:filePath encoding:NSUTF8StringEncoding error:&err];
	}
	if (text == nil) {
		NSLog(@"could not read %@: %@", filePath, err);
		return -1;
	}
	if ([text rangeOfString:@"\r\n"].location != NSNotFound)
		nl = @"\r\n";
	else if ([text rangeOfString:@"\r"].location != NSNotFound)
		nl = @"\r";
	else
		nl = @"\n";
	text = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
	text = [text stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
	lines = [NSMutableArray arrayWithArray:[text componentsSeparatedByString:@"\n"]];
	n = [lines count];
	for (i = 0; i < n; i++) {
		NSString *replaced = ReplaceThruModeLine([lines objectAtIndex:i], on, &matched);
		if (replaced == nil)
			continue;
		any = 1;
		[lines replaceObjectAtIndex:i withObject:replaced];
	}
	if (!any) {
		NSString *added = [NSString stringWithFormat:@"#thrumode=%@", on ? @"on" : @"off"];
		if (n > 0 && [[lines lastObject] length] == 0)
			[lines insertObject:added atIndex:n - 1];
		else
			[lines addObject:added];
	}
	out = [lines componentsJoinedByString:nl];
	if (![out hasSuffix:nl])
		out = [out stringByAppendingString:nl];
	if (enc == 0)
		enc = NSUTF8StringEncoding;
	err = nil;
	if (![out writeToFile:filePath atomically:YES encoding:enc error:&err]) {
		NSLog(@"could not write %@: %@", filePath, err);
		return -1;
	}
	return 0;
}

static int
cnf_line_is_end(const char *s)
{
	if (s == NULL)
		return 0;
	while (*s == ' ' || *s == '\t')
		s++;
	if (*s == '*')
		return 0;
	if (strncasecmp(s, "#end", 4) != 0)
		return 0;
	s += 4;
	while (*s == ' ' || *s == '\t')
		s++;
	return *s == 0;
}

/* defload stops at #end. MIDI port lines in the user's file sit after it. */
void
MacNative_apply_midi_port_settings(void)
{
	char path[PATHLEN];
	FILE *fp;
	char line[512];

	[MIDISettingsController noteInputDeviceName:""];
	[MIDISettingsController noteOutputDeviceName:"" port:MIDI_PORT_A];
	[MIDISettingsController noteOutputDeviceName:"" port:MIDI_PORT_B];
	[MIDISettingsController noteOutputClock:0 port:MIDI_PORT_A];
	[MIDISettingsController noteOutputClock:0 port:MIDI_PORT_B];
	if (!resolve_sted2_cnf(path, sizeof path))
		return;
	fp = fopen(path, "r");
	if (fp == NULL)
		return;
	while (fgets(line, (int)sizeof line, fp) != NULL) {
		char *p = line;
		size_t n;
		while (*p == ' ' || *p == '\t')
			p++;
		if (*p == '*' || *p == 0 || *p == '\n' || *p == '\r')
			continue;
		n = strlen(p);
		while (n > 0 && (p[n - 1] == '\n' || p[n - 1] == '\r' || p[n - 1] == ' ' || p[n - 1] == '\t'))
			p[--n] = 0;
		if (strncasecmp(p, "#midi_device_", 13) == 0)
			MacNative_register_midi_device(p);
	}
	fclose(fp);
}

int
MacNative_save_midi_port_settings(const char *inName, const char *out1, const char *out2, int clock1, int clock2)
{
	char path[PATHLEN];
	NSString *filePath;
	NSError *err = nil;
	NSStringEncoding enc = 0;
	NSString *text, *out, *nl;
	NSMutableArray *lines, *kept;
	NSString *values[3];
	static const char *keys[3] = {
		"#midi_device_output_clock=",
		"#midi_device_output=",
		"#midi_device_input=",
	};
	NSInteger insertAt = -1;
	NSInteger endAt = -1;
	NSUInteger i, n;

	if (inName == NULL)
		inName = "";
	if (out1 == NULL)
		out1 = "";
	if (out2 == NULL)
		out2 = "";
	clock1 = clock1 ? 1 : 0;
	clock2 = clock2 ? 1 : 0;
	if (!resolve_sted2_cnf(path, sizeof path)) {
		NSLog(@"sted2.cnf was not found; MIDI port settings were not saved");
		return -1;
	}
	filePath = [NSString stringWithUTF8String:path];
	text = [NSString stringWithContentsOfFile:filePath usedEncoding:&enc error:&err];
	if (text == nil) {
		enc = NSUTF8StringEncoding;
		err = nil;
		text = [NSString stringWithContentsOfFile:filePath encoding:NSUTF8StringEncoding error:&err];
	}
	if (text == nil) {
		NSLog(@"could not read %@: %@", filePath, err);
		return -1;
	}
	if ([text rangeOfString:@"\r\n"].location != NSNotFound)
		nl = @"\r\n";
	else if ([text rangeOfString:@"\r"].location != NSNotFound)
		nl = @"\r";
	else
		nl = @"\n";
	values[0] = [@"#midi_device_input=" stringByAppendingString:UTF8CString(inName)];
	values[1] = [[@"#midi_device_output=" stringByAppendingString:UTF8CString(out1)]
			stringByAppendingFormat:@", %@", UTF8CString(out2)];
	values[2] = [NSString stringWithFormat:@"#midi_device_output_clock=%d,%d", clock1, clock2];
	text = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
	text = [text stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
	lines = [NSMutableArray arrayWithArray:[text componentsSeparatedByString:@"\n"]];
	kept = [NSMutableArray array];
	n = [lines count];
	for (i = 0; i < n; i++) {
		NSString *line = [lines objectAtIndex:i];
		const char *s = [line UTF8String];
		if (cnf_line_key(s, keys, 3, 0) >= 0)
			continue;
		if (cnf_line_is_end(s))
			endAt = (NSInteger)[kept count];
		[kept addObject:line];
		if (cnf_line_key(s, keys, 3, 1) >= 0)
			insertAt = (NSInteger)[kept count];
	}
	/* A comment anchor after #end would be ignored on the next launch. */
	if (endAt >= 0 && (insertAt < 0 || insertAt > endAt))
		insertAt = endAt;
	if (insertAt < 0) {
		insertAt = (NSInteger)[kept count];
		if (insertAt > 0 && [[kept lastObject] length] == 0)
			insertAt--;
	}
	[kept insertObject:values[0] atIndex:(NSUInteger)insertAt++];
	[kept insertObject:values[1] atIndex:(NSUInteger)insertAt++];
	[kept insertObject:values[2] atIndex:(NSUInteger)insertAt++];
	out = [kept componentsJoinedByString:nl];
	if (![out hasSuffix:nl])
		out = [out stringByAppendingString:nl];
	if (enc == 0)
		enc = NSUTF8StringEncoding;
	err = nil;
	if (![out writeToFile:filePath atomically:YES encoding:enc error:&err]) {
		NSLog(@"could not write %@: %@", filePath, err);
		return -1;
	}
	return 0;
}

int
MacNative_save_dls_settings(void)
{
	char path[PATHLEN];
	NSString *filePath;
	NSError *err = nil;
	NSStringEncoding enc = 0;
	NSString *text, *out;
	NSMutableArray *lines, *kept;
	DLSEffectSettings fx;
	DLSInternalReverb bus;
	const char *font;
	const char *font2;
	NSString *values[15];
	char outputUID[DLS_OUTPUT_UID_MAX];
	static const char *keys[15] = {
		"#dls_synth_font=",
		"#dls_synth_font2=",
		"#dls_synth_reverbtype=",
		"#dls_mixer_dls=",
		"#dls_mixer_dls2=",
		"#dls_mixer_amy=",
		"#dls_total_effect=",
		"#dls_eq_global_gain=",
		"#dls_bass_gain=",
		"#dls_treble_gain=",
		"#dls_reverb_type=",
		"#dls_reverb_mix=",
		"#dls_limiter_boost=",
		"#dls_volume=",
		"#dls_output_device=",
	};
	NSInteger commentAnchor = -1;
	NSInteger activeAnchor = -1;
	NSInteger anchor = -1;
	NSUInteger i, n, insertAt, anchorOut;
	int k;
	int anchorIsComment;

	if (!resolve_sted2_cnf(path, sizeof path)) {
		NSLog(@"sted2.cnf was not found; DLS settings were not saved");
		return -1;
	}
	filePath = [NSString stringWithUTF8String:path];
	text = [NSString stringWithContentsOfFile:filePath usedEncoding:&enc error:&err];
	if (text == nil) {
		enc = NSUTF8StringEncoding;
		err = nil;
		text = [NSString stringWithContentsOfFile:filePath encoding:NSUTF8StringEncoding error:&err];
	}
	if (text == nil) {
		NSLog(@"could not read %@: %@", filePath, err);
		return -1;
	}
	CoreMIDIGetDLSEffects(&fx);
	CoreMIDIGetDLSInternalReverb(&bus);
	font = CoreMIDIDLSSynthFontFilenameForPort(0);
	font2 = CoreMIDIDLSSynthFontFilenameForPort(1);
	if (font == NULL)
		font = "";
	if (font2 == NULL)
		font2 = "";
	values[0] = [@"#dls_synth_font=" stringByAppendingString:UTF8CString(font)];
	values[1] = [@"#dls_synth_font2=" stringByAppendingString:UTF8CString(font2)];
	values[2] = [NSString stringWithFormat:@"#dls_synth_reverbtype=%d", bus.roomType];
	values[3] = [NSString stringWithFormat:@"#dls_mixer_dls=%@", DotFloat(fx.dlsVolume, 3)];
	values[4] = [NSString stringWithFormat:@"#dls_mixer_dls2=%@", DotFloat(fx.dlsVolume2, 3)];
	values[5] = [NSString stringWithFormat:@"#dls_mixer_amy=%@", DotFloat(fx.amyVolume, 3)];
	values[6] = [NSString stringWithFormat:@"#dls_total_effect=%d", fx.totalEffect ? 1 : 0];
	values[7] = [NSString stringWithFormat:@"#dls_eq_global_gain=%@", DotFloat(fx.globalGain, 1)];
	values[8] = [NSString stringWithFormat:@"#dls_bass_gain=%@", DotFloat(fx.bassGain, 1)];
	values[9] = [NSString stringWithFormat:@"#dls_treble_gain=%@", DotFloat(fx.trebleGain, 1)];
	values[10] = [NSString stringWithFormat:@"#dls_reverb_type=%d", fx.reverbPreset];
	values[11] = [NSString stringWithFormat:@"#dls_reverb_mix=%@", DotFloat(fx.reverbMix, 1)];
	values[12] = [NSString stringWithFormat:@"#dls_limiter_boost=%@", DotFloat(fx.limiterBoost, 1)];
	values[13] = [NSString stringWithFormat:@"#dls_volume=%@", DotFloat(fx.volume, 3)];
	CoreMIDIGetDLSOutputDevice(outputUID, sizeof outputUID);
	if (outputUID[0] == 0)
		values[14] = @"#dls_output_device=default";
	else
		values[14] = [@"#dls_output_device=" stringByAppendingString:UTF8CString(outputUID)];
	text = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
	text = [text stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
	lines = [NSMutableArray arrayWithArray:[text componentsSeparatedByString:@"\n"]];
	n = [lines count];
	for (i = 0; i < n; i++) {
		const char *s = [[lines objectAtIndex:i] UTF8String];
		if (cnf_line_key(s, keys, 15, 1) != 0)
			continue;
		if (cnf_line_key(s, keys, 15, 0) == 0)
			activeAnchor = (NSInteger)i;
		else
			commentAnchor = (NSInteger)i;
	}
	/*  Commented examples mark the sound-bank section. An active line is the fallback. */
	anchor = commentAnchor >= 0 ? commentAnchor : activeAnchor;
	anchorIsComment = commentAnchor >= 0;
	kept = [NSMutableArray array];
	anchorOut = NSNotFound;
	for (i = 0; i < n; i++) {
		NSString *line = [lines objectAtIndex:i];
		const char *s = [line UTF8String];
		int active = cnf_line_key(s, keys, 15, 0);
		if (cnf_line_is_dls_use_reverb(s))
			continue;
		if (anchor >= 0 && i == (NSUInteger)anchor) {
			anchorOut = [kept count];
			[kept addObject:line];
			continue;
		}
		if (active >= 0)
			continue;
		if ([line isEqualToString:@"* Apple DLS Synth effect settings (DLS Synth dialog)"])
			continue;
		[kept addObject:line];
	}
	if (anchorOut == NSNotFound) {
		insertAt = [kept count];
		if (insertAt > 0 && [[kept lastObject] length] == 0)
			insertAt--;
	} else if (anchorIsComment) {
		insertAt = anchorOut + 1;
	} else {
		[kept replaceObjectAtIndex:anchorOut withObject:values[0]];
		insertAt = anchorOut + 1;
	}
	if (anchorIsComment || anchorOut == NSNotFound)
		[kept insertObject:values[0] atIndex:insertAt++];
	for (k = 1; k < 15; k++)
		[kept insertObject:values[k] atIndex:insertAt++];
	out = [kept componentsJoinedByString:@"\n"];
	if (![out hasSuffix:@"\n"])
		out = [out stringByAppendingString:@"\n"];
	if (enc == 0)
		enc = NSUTF8StringEncoding;
	err = nil;
	if (![out writeToFile:filePath atomically:YES encoding:enc error:&err]) {
		NSLog(@"could not write %@: %@", filePath, err);
		return -1;
	}
	return 0;
}

#pragma mark "=== Graphic functions ==="
			
static int
tpage(int plane)
{
	if (plane == 0)
		return 1;
	else if (plane == 1)
		return 2;
	else return 3;
}

static void
MakeRect(Rect *rect, int16_t x0, int16_t y0, int16_t x1, int16_t y1)
{
	if (x0 < x1) {
		rect->left = x0;
		rect->right = x1;
	} else {
		rect->left = x1;
		rect->right = x0;
	}
	if (y0 < y1) {
		rect->top = y0;
		rect->bottom = y1;
	} else {
		rect->top = y1;
		rect->bottom = y0;
	}
}

static void
InvalTextInRect(int16_t x0, int16_t y0, int16_t x1, int16_t y1)
{
	NSRect rect = NSMakeRect(x0, y0, x1 - x0, y1 - y0);
	if (sTextInvalRect.size.width == 0.0 || sTextInvalRect.size.height == 0.0)
		sTextInvalRect = rect;
	else {
		sTextInvalRect = NSUnionRect(sTextInvalRect, rect);
	}
}

static void
InvalGraphInRect(int16_t x0, int16_t y0, int16_t x1, int16_t y1)
{
	//  The rect must be in the screen coordinate
	NSRect rect = NSMakeRect(x0 - sGraphOrigin.x, y0 - sGraphOrigin.y, x1 - x0, y1 - y0);
	if (sGraphInvalRect.size.width == 0.0 || sGraphInvalRect.size.height == 0.0)
		sGraphInvalRect = rect;
	else {
		sGraphInvalRect = NSUnionRect(sGraphInvalRect, rect);
	}
}

void
MacNative_txxline(uint16_t p, int16_t x0, int16_t y0, int16_t x1, uint16_t ls)
{
	int16_t i, x1e;
	uint8_t col;

	/* x1 is length in pixels (IOCS TXXLINE / xwin_graph.c), not end x. */
	if (x1 <= 0 || y0 < 0 || y0 >= sTextHeight)
		return;
	x1e = x0 + x1 - 1;
	if (x0 < 0)
		x0 = 0;
	if (x1e >= sTextWidth)
		x1e = sTextWidth - 1;
	if (x0 > x1e)
		return;
	col = (ls == 0 ? 0 : tpage(p));
	[sLock lock];
	for (i = x0; i <= x1e; i++)
		sTextVram[y0 * sTextWidth + i] = col;
	InvalTextInRect(x0, y0, x1e + 1, y0 + 1);
	[sLock unlock];
}

void
MacNative_txyline(uint16_t p, int16_t x0, int16_t y0, int16_t y1, uint16_t ls)
{
	int16_t i, y1e;
	uint8_t col;

	/* y1 is length in pixels (IOCS TXYLINE / xwin_graph.c), not end y. */
	if (y1 <= 0 || x0 < 0 || x0 >= sTextWidth)
		return;
	y1e = y0 + y1 - 1;
	if (y0 < 0)
		y0 = 0;
	if (y1e >= sTextHeight)
		y1e = sTextHeight - 1;
	if (y0 > y1e)
		return;
	col = (ls == 0 ? 0 : tpage(p));
	[sLock lock];
	for (i = y0; i <= y1e; i++)
		sTextVram[i * sTextWidth + x0] = col;
	InvalTextInRect(x0, y0, x0 + 1, y1e + 1);
	[sLock unlock];
}

void
MacNative_txbox(int16_t x0, int16_t y0, int16_t x1, int16_t y1, uint16_t p)
{
	int16_t lw, lh;

	/* Corners (x0,y0)-(x1,y1), same as X11 MacNative_txbox. */
	lw = x1 - x0;
	lh = y1 - y0;
	if (lw < 0) {
		x0 = x1;
		lw = -lw;
	}
	if (lh < 0) {
		y0 = y1;
		lh = -lh;
	}
	MacNative_txxline(p, x0, y0, lw, 1);
	MacNative_txxline(p, x0, y0 + lh, lw, 1);
	MacNative_txyline(p, x0, y0, lh, 1);
	MacNative_txyline(p, x0 + lw, y0, lh, 1);
}

/* 0: a white cursor band (background 3) always draws its glyphs as palette 0.
 * 1: previous reverse (0↔3 and 1↔2). */
#define STED_TREV_LEGACY 1

#if !STED_TREV_LEGACY
/* 4 and 8 draw as palette 0. The same reverse puts the original ink back. */
static uint8_t
trev_white_band(uint8_t v)
{
	switch (v) {
	case 0: return 3;
	case 3: return 0;
	case 1: return 8;
	case 8: return 1;
	case 2: return 4;
	case 4: return 2;
	default: return v;
	}
}
#endif

void
MacNative_trev(int xch, int ych, int lch, int col)
{
	int16_t x0, x1, y0, i, j;
	uint32_t *ip;
	x0 = xch * 8;
	y0 = ych * 16;
	if (y0 < 0 || y0 >= sTextHeight)
		return;
	x1 = (xch + lch) * 8;
	if (x0 < 0)
		x0 = 0;
	if (x1 >= sTextWidth)
		x1 = sTextWidth - 1;
	[sLock lock];
	for (i = x0; i < x1; i++) {
		for (j = 0; j < 16; j++) {
			uint8_t *cell = &sTextVram[(j + y0) * sTextWidth + i];
			(void)col;
#if STED_TREV_LEGACY
			*cell ^= 3;
#else
			*cell = trev_white_band(*cell);
#endif
		}
	}
	InvalTextInRect(x0, y0, x1 + 1, y0 + 16);
	[sLock unlock];
}

/* MARK range mesh. Matches GRAPH.S _rev_area:
   XOR text plane 0 with $88888888 on every 4th scanline (4x4 dots).
   Columns 12..37 (26 chars); right pane adds +56. Two calls cancel. */
void
MacNative_rev_area(int r_ad, int r_ln, int edit_scr)
{
	int16_t x0, x1, y0, y1, x, y;

	if (r_ln <= 0)
		return;

	x0 = (edit_scr ? 68 : 12) * 8;
	x1 = x0 + 26 * 8;
	y0 = (6 + r_ad) * 16;
	y1 = y0 + r_ln * 16;
	if (y0 < 0)
		y0 = 0;
	if (x0 < 0)
		x0 = 0;
	if (x1 > sTextWidth)
		x1 = sTextWidth;
	if (y1 > sTextHeight)
		y1 = sTextHeight;
	if (x0 >= x1 || y0 >= y1)
		return;

	[sLock lock];
	/* GRAPH.S: eor #$88888888 on scanlines y0, y0+4, ... only. */
	for (y = y0; y < y1; y += 4) {
		uint8_t *row = &sTextVram[y * sTextWidth];
		for (x = x0; x < x1; x += 4)
			row[x] ^= 1;	/* plane 0 only */
	}
	InvalTextInRect(x0, y0, x1, y1);
	[sLock unlock];
}

void
MacNative_tfill(uint16_t p, int16_t x0, int16_t y0, int16_t x1, int16_t y1, uint16_t ls)
{
	uint8_t col;
	int16_t i, j, x1e, y1e;

	/* x1/y1 are width/height (IOCS TXFILL / xwin_graph.c), not end point. */
	if (x1 <= 0 || y1 <= 0)
		return;
	x1e = x0 + x1 - 1;
	y1e = y0 + y1 - 1;
	if (x0 < 0)
		x0 = 0;
	if (y0 < 0)
		y0 = 0;
	if (x1e >= sTextWidth)
		x1e = sTextWidth - 1;
	if (y1e >= sTextHeight)
		y1e = sTextHeight - 1;
	if (x0 > x1e || y0 > y1e)
		return;
	col = (ls == 0 ? 0 : tpage(p));
	[sLock lock];
	for (i = x0; i <= x1e; i++) {
		for (j = y0; j <= y1e; j++) {
			sTextVram[j * sTextWidth + i] = col;
		}
	}
	InvalTextInRect(x0, y0, x1e + 1, y1e + 1);
	[sLock unlock];
//	printf("MacNative_tfill %d %d %d %d %d %d\n", p, x0, y0, x1, y1, ls);
}

void
MacNative_trascpy(int dst, int src, int line, int mode)
{
	int i;
	line /= 4;
	if (mode >= 0x8000) {
		/*  Move downward, dst > src  */
		src = (src - 3) / 4 - line + 1;
		dst = (dst - 3) / 4 - line + 1;
		if (dst + line >= sTextHeight / 16)
			line = sTextHeight / 16 - dst;
		if (line <= 0)
			return;
		[sLock lock];
		memmove(sTextVram + dst * 16 * sTextWidth, sTextVram + src * 16 * sTextWidth, line * 16 * sTextWidth);
		/* FIX: Commented out memset to prevent erasing original line when pressing Return (line insertion). */
		/* Original code: memset(sTextVram + src * 16 * sTextWidth, 0, (dst - src) * 16 * sTextWidth); */
		// memset(sTextVram + src * 16 * sTextWidth, 0, (dst - src) * 16 * sTextWidth);
		InvalTextInRect(0, src * 16, sTextWidth, (dst + line) * 16);
		[sLock unlock];
	} else {
		/*  Move upward, dst < src  */
		src = src / 4;
		dst = dst / 4;
		if (src == 63) {
			/*  Clear  */
			if (dst + line >= sTextHeight / 16)
				line = sTextHeight / 16 - dst;
			if (line <= 0)
				return;
			[sLock lock];
			/* FIX: Enabled memset to clear VRAM when explicit clear (src == 63) is requested. */
			memset(sTextVram + dst * 16 * sTextWidth, 0, line * 16 * sTextWidth);
			InvalTextInRect(0, dst * 16, sTextWidth, (dst + line) * 16);
			[sLock unlock];
		} else {
			if (src + line >= sTextHeight / 16)
				line = sTextHeight / 16 - src;
			if (line <= 0)
				return;
			[sLock lock];
			memmove(sTextVram + dst * 16 * sTextWidth, sTextVram + src * 16 * sTextWidth, line * 16 * sTextWidth);
		//	memset(sTextVram + (dst + line) * 16 * sTextWidth, 0, (src - dst) * 16 * sTextWidth);
			InvalTextInRect(0, dst * 16, sTextWidth, (src + line) * 16);
			[sLock unlock];
		}
	}
}

void
MacNative_t_scrw(int x1, int y1, int xs, int ys, int x2, int y2)
{
	int xxs, yys, xc, xcs, y;
	x1 *= 8;
	y1 *= 8;
	x2 *= 8;
	y2 *= 8;
	if (x1 < 0) {
		xs += x1;
		x1 = 0;
	}
	if (y1 < 0) {
		ys += y1;
		y1 = 0;
	}
	if (xs <= 0 || ys <= 0)
		return;
	if (x2 + xs < sTextWidth)
		xxs = xs;
	else xxs = sTextWidth - x2;
	if (y2 + ys < sTextHeight)
		yys = ys;
	else yys = sTextHeight - y2;
	if (y1 != y2) {
		xc = x1;
		xcs = xs;
	} else {
		if (x1 < x2) {
			xc = x1;
			xcs = x2 - x1;
		} else {
			xc = x2 + xs;
			xcs = x1 - x2;
		}
	}
	[sLock lock];
	if (y1 < y2) {
		for (y = yys - 1; y >= 0; y--) {
			memmove(sTextVram + (y1 + y) * sTextWidth + x1, sTextVram + (y2 + y) * sTextWidth + x2, xxs);
			memset(sTextVram + (y1 + y) * sTextWidth + xc, 0, xcs);
		}
	} else {
		for (y = 0; y < yys; y++) {
			memmove(sTextVram + (y1 + y) * sTextWidth + x1, sTextVram + (y2 + y) * sTextWidth + x2, xxs);
			memset(sTextVram + (y1 + y) * sTextWidth + xc, 0, xcs);
		}
	}
	InvalTextInRect(x1, y1, x1 + xs, y1 + ys);
	InvalTextInRect(x2, y2, x2 + xxs, y2 + ys);
	[sLock unlock];
}

void
MacNative_gbox(int x1, int y1, int x2, int y2, unsigned int col, unsigned int ls)
{
	int x, y;
	col = col % 16;
	[sLock lock];
	if (y1 >= 0 && y1 < sGraphHeight) {
		for (x = x1; x <= x2; x++) {
			if (x >= 0 && x < sGraphWidth)
				sGraphVram[y1 * sGraphWidth + x] = col;
		}
	}
	if (y2 >= 0 && y2 < sGraphHeight) {
		for (x = x1; x <= x2; x++) {
			if (x >= 0 && x < sGraphWidth)
				sGraphVram[y2 * sGraphWidth + x] = col;
		}
	}
	if (x1 >= 0 && x1 < sGraphWidth) {
		for (y = y1; y <= y2; y++) {
			if (y >= 0 && y < sGraphHeight)
				sGraphVram[y * sGraphWidth + x1] = col;
		}
	}
	if (x2 >= 0 && x2 < sGraphWidth) {
		for (y = y1; y <= y2; y++) {
			if (y >= 0 && y < sGraphHeight)
				sGraphVram[y * sGraphWidth + x2] = col;
		}
	}
	InvalGraphInRect(x1, y1, x2 + 1, y2 + 1);
	[sLock unlock];
//	printf("MacNative_gbox %d %d %d %d %d %d\n", x1, y1, x2, y2, col, ls);
}

void
MacNative_gfill(int x1, int y1, int x2, int y2, int col)
{
	int x, y;
	col = col % 16;
	if (x1 < 0)
		x1 = 0;
	if (y1 < 0)
		y1 = 0;
	if (x2 >= sGraphWidth)
		x2 = sGraphWidth - 1;
	if (y2 >= sGraphHeight)
		y2 = sGraphHeight - 1;
	[sLock lock];
	for (y = y1; y <= y2; y++) {
		for (x = x1; x <= x2; x++) {
			sGraphVram[y * sGraphWidth + x] = col;
		}
	}
	InvalGraphInRect(x1, y1, x2 + 1, y2 + 1);
	[sLock unlock];
//	printf("MacNative_gfill %d %d %d %d %d\n", x1, y1, x2, y2, col);
}

int
MacNative_gpoint(int x, int y)
{
//	printf("MacNative_gpoint %d %d\n", x, y);
	return 0;
}

void
MacNative_gline(int x1, int y1, int x2, int y2, int col, int ls)
{
	int dx, wx, dy, wy, x, y, i;
	float fx, fy, d;
	col = col % 16;
	wx = x2 - x1;
	if (wx < 0) {
		wx = -wx;
		dx = -1;
	} else dx = 1;
	wy = y2 - y1;
	if (wy < 0) {
		wy = -wy;
		dy = -1;
	} else dy = 1;
	[sLock lock];
	if (wx == 0 && wy == 0) {
		if (x1 >= 0 && x1 < sGraphWidth && y1 >= 0 && y1 < sGraphHeight)
			sGraphVram[y1 * sGraphWidth + x1] = col;
	} else if (wx >= wy) {
		/* 45-degree lines have wx == wy and must walk the whole span. */
		//  Proceed along the x axis
		d = dy * (float)wy / wx;
		for (x = x1, fy = y1, i = 0; i <= wx; x += dx, fy += d, i++) {
			y = floor(fy + 0.5);
			if (x >= 0 && x < sGraphWidth && y >= 0 && y < sGraphHeight)
				sGraphVram[y * sGraphWidth + x] = col;
		}
	} else {
		//  Proceed along the y axis
		d = dx * (float)wx / wy;
		for (fx = x1, y = y1, i = 0; i <= wy; fx += d, y += dy, i++) {
			x = floor(fx + 0.5);
			if (x >= 0 && x < sGraphWidth && y >= 0 && y < sGraphHeight)
				sGraphVram[y * sGraphWidth + x] = col;
		}
	}
	x = (dx > 0 ? x1 : x2);
	y = (dy > 0 ? y1 : y2);
	InvalGraphInRect(x, y, x + wx + 1, y + wy + 1);
	[sLock unlock];
//	printf("MacNative_gline %d %d %d %d %d %d\n", x1, y1, x2, y2, col, ls);
}

void
MacNative_tg_copy(int edit_scr)
{
	//  Copy text screen to the 'sub' graphic screen (i.e. y >= 512)
	//  edit_scr 0: (2,4)-(19,31), 1: (58,4)-(75,31)?
	//              (2,6)-(37,29)     (58,6)-(93,29)?
	int x1, x2, y1, y2, x, y;
	if (edit_scr == 0) {
		x1 = 2;
		x2 = 37;
		y1 = 6;
		y2 = 29;
	} else {
		x1 = 58;
		x2 = 93;
		y1 = 6;
		y2 = 29;
	}
	[sLock lock];
	for (y = y1 * 16; y < (y2 + 1) * 16; y++) {
		for (x = x1 * 8; x < (x2 + 1) * 8; x++) {
			sGraphVram[(y + 512) * sGraphWidth + x] = sTextVram[y * sTextWidth + x];
		}
	}
	InvalGraphInRect(x1 * 8, y1 * 16, (x2 + 1) * 16, (y2 + 1) * 16);
	[sLock unlock];
//	printf("MacNative_tg_copy %d\n", edit_scr);
}

void
MacNative_tg_copy2(int edit_scr)
{
	/* Copy text to the sub graphic page (y >= 512). 56 columns x 24 rows,
	   same as X11: edit_scr 0 is (0,6)-(55,29), 1 is (38,6)-(93,29). */
	int x1, x2, y1, y2, x, y;
	if (edit_scr == 0) {
		x1 = 0;
		x2 = 55;
		y1 = 6;
		y2 = 29;
	} else {
		x1 = 38;
		x2 = 93;
		y1 = 6;
		y2 = 29;
	}
	[sLock lock];
	for (y = y1 * 16; y < (y2 + 1) * 16; y++) {
		for (x = x1 * 8; x < (x2 + 1) * 8; x++) {
			sGraphVram[(y + 512) * sGraphWidth + x] = sTextVram[y * sTextWidth + x];
		}
	}
	InvalGraphInRect(x1 * 8, 512 + y1 * 16, (x2 + 1) * 8, 512 + (y2 + 1) * 16);
	[sLock unlock];
//	 printf("MacNative_tg_copy2 %d\n", edit_scr);
}

void
MacNative_ghome(int home_flag)
{
	if (home_flag)
		sGraphOrigin.y = 512;
	else
		sGraphOrigin.y = 0;
	InvalGraphInRect(0, 0, sGraphWidth, sGraphHeight);
//	printf("MacNative_ghome %d\n", home_flag);
}

void
MacNative_gclr(void)
{
	[sLock lock];
	memset(sGraphVram, 0, sizeof(sGraphVram[0]) * sGraphWidth * sGraphHeight);
	InvalGraphInRect(0, 0, sGraphWidth, sGraphHeight);
	[sLock unlock];
//	printf("MacNative_gclr\n");
}

/*
void
MacNative_tclr(void)
{
	[sLock lock];
	memset(sTextVram, 0, sizeof(sTextVram[0]) * sTextWidth * sTextHeight);
	InvalTextInRect(0, 0, sTextWidth, sTextHeight);
	[sLock unlock];
	printf("MacNative_tclr\n");
}
*/

//  B_CLR_AL: clear all text screen
//  (Equivalent to IOCS call B_CLR_ST(mode) with mode = 2)
void
MacNative_cls_al(void)
{
	[sLock lock];
	memset(sTextVram, 0, sizeof(sTextVram[0]) * sTextWidth * sTextHeight);
	InvalTextInRect(0, 0, sTextWidth, sTextHeight);
	[sLock unlock];
//	printf("MacNative_cls_al\n");
}

void
MacNative_overlap(void)
{
//	printf("MacNative_overlap\n");
}

#pragma mark "=== Color/palette functions ==="

static int
s_MacNative_setpalet(uint32_t *pp, int col)
{
	uint32_t c = col, c2;
	int32_t rgb[3];
	int i;
	rgb[0] = ((c >> 6) & 0x1f);
	rgb[1] = ((c >> 11) & 0x1f);
	rgb[2] = ((c >> 1) & 0x1f);
	for (i = 0; i < 3; i++)
		rgb[i] = (rgb[i] ? (rgb[i] + 1) * 8 - 1 : 0);
	c = (rgb[0] << 24) + (rgb[1] << 16) + (rgb[2] << 8) + 0x00ff;
	c2 = *pp;
	*pp = NSSwapHostIntToBig(c);
	c2 = NSSwapBigIntToHost(c2);
	rgb[0] = ((c2 >> 24) & 0xff) >> 3;
	rgb[1] = ((c2 >> 16) & 0xff) >> 3;
	rgb[2] = ((c2 >> 8) & 0xff) >> 3;
	return (rgb[0] << 6) + (rgb[1] << 11) + (rgb[2] << 1);
}

int
MacNative_gpalet( int pal, int col )
{
	int c = s_MacNative_setpalet(&sGraphPalette[pal % 16], col);
//	printf("MacNative_gpalet %d %04x %08x\n", pal, col, sGraphPalette[pal % 16]);
	InvalGraphInRect(0, 0, sGraphWidth, sGraphHeight);
	return c;
}

int
MacNative_tpalet( int pal, int col )
{
	int c = s_MacNative_setpalet(&sTextPalette[pal % 4], col);
//	printf("MacNative_tpalet %d %04x %08x\n", pal, col, sGraphPalette[pal % 16]);
	InvalTextInRect(0, 0, sTextWidth, sTextHeight);
	return c;
}

int
MacNative_tcolor( int col )
{
	int c = sTextColor;
	sTextColor = col;
	return c;
}

int
MacNative_gcolor( int col )
{
	int c = sGraphColor;
	sGraphColor = col;
	return c;
}

int
MacNative_SetTCol( int col )
{
//	printf("MacNative_SetTCol %d\n", col);
	return 0;
}

int
MacNative_SetGCol( int col )
{
//	printf("MacNative_SetGCol %d\n", col);
	return 0;
}

#pragma mark "=== Text functions ==="

void
MacNative_curon(void)
{
//	printf("MacNative_curon\n");
}

void
MacNative_curoff(void)
{
//	printf("MacNative_curoff\n");
}

void
MacNative_tlocate(int x, int y)
{
	sCursorX = x;
	sCursorY = y;
}

static void
s_MacNative_tputs(const char *message, int *xbase, int *ybase, int col, int isText)
{
	uint8_t ch, ch2, *p, dp;
	uint8_t b, rev;
	int i, x, y, xmin, ymin, xmax, ymax, dx, em;

	/* Kanji ROM is indexed by raw X68k/SJIS bytes, including STed gaiji
	   (0xEBxx). Do not run sted_ensure_sjis here: a Unicode round-trip
	   remaps those codes to ordinary kanji.
	   0xF0 is not a kanji lead. g_print2 prefixes it to mean the X68000
	   quarter-size glyph: the next byte is a halfwidth character drawn
	   8 dots high. */

	xmin = xmax = *xbase;
	ymin = ymax = *ybase;
	[sLock lock];
	rev = 0;
	em = 0;
	if (isText) {
		if (col & 4)
			em = 1;
		if (col & 8)
			rev = 1;
		col = col % 4;
	}
	for (i = 0; (ch = message[i]) != 0; i++) {
		if (ch == 0xf0) {
			int width;

			i++;
			ch = message[i];
			if (ch == 0)
				break;
			if (ch >= 0x20 && ch < 0x7f)
				ch -= 0x20;
			else if (ch >= 0xa0 && ch <= 0xdf)
				ch -= (0xa0 - 96);
			else
				ch = 0;
			p = sFontData + ch * 16;
			width = isText ? sTextWidth : sGraphWidth;
			for (y = 0; y < 8; y++) {
				int ofs = (*ybase + y) * width + *xbase;
				b = p[y * 2] | p[y * 2 + 1];
				for (x = 0; x < 8; x++) {
					if (isText) {
						uint8_t bb = col * ((b & 1) ^ rev);
						sTextVram[ofs + x] = bb;
					} else if (b & 1) {
						sGraphVram[ofs + x] = col;
					}
					b >>= 1;
				}
			}
			*xbase += 8;
			if (*xbase > xmax)
				xmax = *xbase;
			continue;
		}
		ch2 = 0xff;
		if (ch >= 0x20 && ch < 0x7f)
			ch -= 0x20;
		else if (ch >= 0xa0 && ch <= 0xdf)
			ch -= (0xa0 - 96);
		else {
			/*  Shift jis  */
			if (ch >= 0x81 && ch <= 0x9f)
				ch -= 0x81;
			else if (ch >= 0xe0 && ch <= 0xef)
				ch -= (0xe0 - 31);
			else ch = 32;  /*  No corresponding character  */
			i++;
			ch2 = message[i];
			if (ch2 == 0) {
				ch = 0;  /*  hankaku space  */
				ch2 = 0xff;
				i--;
			} else {
				if (ch2 >= 0x40 && ch2 <= 0x7e)
					ch2 -= 0x40;
				else if (ch2 >= 0x80 && ch2 <= 0xfc)
					ch2 -= (0x80 - 63);
				else {
					ch = ch2 = 0; /*  zenkaku space  */
				}
			}
		}
		if (ch2 == 0xff) {
			p = sFontData + ch * 16;
			dp = 1;
			dx = 8;
		} else {
			p = sKanjiData + (ch * 188 + ch2) * 32;
			dp = 2;
			if ((isText ? sTextWidth : sGraphWidth) - *xbase >= 16)
				dx = 16;
			else dx = 8;
		}
		for (y = 0; y < 16; y++, p += dp) {
			int ofs = (*ybase + y) * (isText ? sTextWidth : sGraphWidth) + *xbase;
			uint8_t bb;
			b = *p;
			for (x = 0; x < 8; x++) {
				if (isText) {
					bb = col * ((b & 1) ^ rev);
					sTextVram[ofs + x] = bb;
					if (em && (dx == 16 || x < 8))
						sTextVram[ofs + x + 1] = bb;
				} else {
					if (b & 1)
						sGraphVram[ofs + x] = col;
				}
				b >>= 1;
			}
			if (dx == 16) {
				b = p[1];
				for (x = 0; x < 8; x++) {
					if (isText) {
						bb = col * ((b & 1) ^ rev);
						sTextVram[ofs + 8 + x] = bb;
						if (em && x < 8)
							sTextVram[ofs + 9 + x] = bb;
					} else {
						if (b & 1)
							sGraphVram[ofs + 8 + x] = col;
					}
					b >>= 1;
				}
			}
		}
		*xbase += dx;
		if (*xbase > xmax)
			xmax = *xbase;
		if (isText) {
			if (*xbase > sTextWidth - 8) {
				*xbase = 0;
				*ybase += 16;
				if (*ybase > sTextHeight - 16)
					*ybase -= 16;
			}
		} else {
			if (*xbase > sGraphWidth - 8) {
				*xbase = 0;
				*ybase += 16;
				if (*ybase > sGraphHeight - 16)
					*ybase -= 16;
			}
		}
		if (*xbase < xmin)
			xmin = *xbase;
		if (*ybase > ymax)
			ymax = *ybase;
	}
	if (isText)
		InvalTextInRect(xmin, ymin, xmax, ymax + 16);
	else
		InvalGraphInRect(xmin, ymin, xmax, ymax + 16);

	[sLock unlock];
}

/* Scroll one text row inside the C_WINDOW range. Lines outside it stay put. */
static void
s_scroll_text_window(int top, int bottom)
{
	int rowBytes;
	int lines;
	int last;

	last = sTextHeight / 16 - 1;
	if (top < 0)
		top = 0;
	if (bottom > last)
		bottom = last;
	if (bottom < top)
		return;
	rowBytes = 16 * sTextWidth;
	lines = bottom - top;
	[sLock lock];
	if (lines > 0) {
		memmove(sTextVram + top * rowBytes,
			sTextVram + (top + 1) * rowBytes,
			(size_t)lines * rowBytes);
	}
	memset(sTextVram + bottom * rowBytes, 0, (size_t)rowBytes);
	InvalTextInRect(0, top * 16, sTextWidth, (bottom + 1) * 16);
	[sLock unlock];
}

void
MacNative_tputs(const char *message)
{
	int x, y;

	/* A leading CR LF moves to column 0 of the next line, inside C_WINDOW.
	   At the bottom row, that range scrolls up one line and the footer stays. */
	if (message[0] == '\r') {
		extern unsigned int iocs_console_ytop, iocs_current_console_height;
		int top, bottom, last;

		if (message[1] != 0)
			message += 2;
		else
			message += 1;
		top = (int)iocs_console_ytop;
		bottom = top + (int)iocs_current_console_height - 1;
		last = sTextHeight / 16 - 1;
		if (bottom > last)
			bottom = last;
		if (bottom < 0)
			bottom = 0;
		if (top > bottom)
			top = bottom;
		sCursorX = 0;
		if (sCursorY < bottom)
			sCursorY++;
		else {
			s_scroll_text_window(top, bottom);
			sCursorY = bottom;
		}
	}
	x = sCursorX * 8;
	y = sCursorY * 16;
	s_MacNative_tputs(message, &x, &y, sTextColor, 1);
	sCursorX = x / 8;
	sCursorY = y / 16;
}

void
MacNative_gputs(int x0, int y0, const char *message)
{
	s_MacNative_tputs(message, &x0, &y0, sGraphColor % 16, 0);
//	printf("MacNative_gputs %d %d %d %s\n", x0, y0, sGraphColor % 16, message);
}

void
MacNative_cls_eol(void)
{
	int16_t x0 = sCursorX * 8;
	int16_t y0 = sCursorY * 16;

	MacNative_tfill(3, x0, y0, sTextWidth - x0, 16, 0);
}

void
MacNative_cls_ed(void)
{
	int16_t x0 = sCursorX * 8;
	int16_t y0 = sCursorY * 16;

	MacNative_tfill(3, x0, y0, sTextWidth - x0, 16, 0);
	if (y0 + 16 < sTextHeight)
		MacNative_tfill(3, 0, y0 + 16, sTextWidth, sTextHeight - (y0 + 16), 0);
}

#pragma mark "=== Keyboard functions ==="

char font_name[STED_NAMEBUF];

int
MacNative_key_init(void)
{
	return 0;
}

/*  X680x0 INPOUT(ch)  */
/*  Both 0xfe and 0xff are non-blocking (same as Human68k / X11 / curses).
    0xfe: peek (leave in buffer). 0xff: take one key, or 0 if none.
    Callers that must wait use key_wait / B_KEYINP / a 0xfe loop first.
    FIND/REPLACE and the soft keyboard poll 0xff for Esc each step.  */
/*  other ch: output one character (not used in STed2)  */
int
MacNative_keyin(int code)
{
	uint16_t ch = 0, ret;
	extern char fnc_key[12][6];
	int options;
	if (code == 0xfe)
		options = kGetKeyNoWaitOption | kGetKeyKeepInBufferOption;
	else if (code == 0xff)
		options = kGetKeyNoWaitOption;
	else return 0;
	ch = [X68kView getKeyWithOptions:options];
	if (ch == 0)
		return 0;
	/*  One of the function keys is pressed  */
	switch ((ch >> 8) & 0xff) {
		case x68k_up:       ret = fnc_key[4][0]; break;
		case x68k_left:     ret = fnc_key[5][0]; break;
		case x68k_right:    ret = fnc_key[6][0]; break;
		case x68k_down:     ret = fnc_key[7][0]; break;
		case x68k_home:     ret = fnc_key[10][0]; break;
		case x68k_undo:     ret = fnc_key[11][0]; break;
		case x68k_del:      ret = fnc_key[3][0]; break;
		case x68k_ins:      ret = fnc_key[2][0]; break;
		case x68k_rolldown: ret = fnc_key[0][0]; break;
		case x68k_rollup:   ret = fnc_key[1][0]; break;
		case x68k_f1:       ret = fnc_func[0][0]; break;
		case x68k_f2:       ret = fnc_func[1][0]; break;
		case x68k_f3:       ret = fnc_func[2][0]; break;
		case x68k_f4:       ret = fnc_func[3][0]; break;
		case x68k_f5:       ret = fnc_func[4][0]; break;
		case x68k_f6:       ret = fnc_func[5][0]; break;
		case x68k_f7:       ret = fnc_func[6][0]; break;
		case x68k_f8:       ret = fnc_func[7][0]; break;
		case x68k_f9:       ret = fnc_func[8][0]; break;
		case x68k_f10:      ret = fnc_func[9][0]; break;
		default: ret = (ch & 0xff); break;
	}
	if (ch != 0 && ret == 0) {
		/* Peeked a non-character key: drop it without waiting. */
		if (options & kGetKeyKeepInBufferOption)
			ch = [X68kView getKeyWithOptions:kGetKeyNoWaitOption];
	}
	return ret;
}

/*  X680x0 B_KEYINP()  */
/*  Wait for key input.  */
/*  Return value: high byte = scan code, low byte = ASCII code  */
/*  For SHIFT, CTRL, OPT.1 and OPT.2 keys, key-up is also detected, with the
    scan code +0x80.  */
int
MacNative_keyinp(void)
{
	uint16_t ch;
	ch = [X68kView getKeyWithOptions:kGetKeySenseModifiersOption];
	//	printf("MacNative_keyinp\n");
	return ch;
}

/*  X680x0 B_SFTSNS()  */
/*  Examine the present state of modifier keys.  */
/*  bit 0-7: shift, control, opt1, opt2, kana, romaji, code-input, caps  */
int
MacNative_sftsns(void)
{
	unsigned int modifiers, suppress;
	int synth;
	uint16_t ch;
	[sLock lock];
	modifiers = sModifierFlags;
	suppress = sKeySenseSuppress;
	sKeySenseSuppress = 0;
	synth = sSynthShiftOnce;
	sSynthShiftOnce = 0;
	[sLock unlock];
	ch = 0;
	if ((modifiers & NSEventModifierFlagShift) || synth)
		ch |= 1;
	if (modifiers & NSEventModifierFlagControl)
		ch |= 2;
	if (modifiers & NSEventModifierFlagOption)
		ch |= 4;
	if (modifiers & NSEventModifierFlagCapsLock)
		ch |= 8;
	ch &= (uint16_t)~suppress;
//	printf("MacNative_sftsns\n");
	return ch;
}

/*  X680x0 BITSNS(group)  */
/*  Examine which keys in the specified key group are pressed  */
/*  Complete implementation is very difficult, so it is partially implemented
    as follows; for shift, control, opt1 (option) and opt2 (caps lock) are
    implemented by use of the modifier flags. ROLL DOWN, ROLL UP, UNDO, UP and
    DOWN follow keyUp. Other keys are recognized as 'pressed' when the last
    return value of getKeyWithOptions matches that key.  */
int
MacNative_bitsns(int group)
{
	int ret = 0;
	unsigned int held;
	if (group == 14) {
		/*  shift, ctrl, opt1, opt2  */
		unsigned int mflags = sModifierFlags;
		if (mflags & NSEventModifierFlagShift)
			ret |= 1;
		if (mflags & NSEventModifierFlagControl)
			ret |= 2;
		if (mflags & NSEventModifierFlagOption)
			ret |= 4;
		if (mflags & NSEventModifierFlagCapsLock)
			ret |= 16;
		return ret;
	}
	[sLock lock];
	/* Soft keyboard: real hold for groups 0..6 only while m_keyb is active. */
	if (sMkeybActive && group >= 0 && group <= 6) {
		ret = sMkeybHeld[group];
		[sLock unlock];
		return ret;
	}
	held = sHeldGroup7;
	[sLock unlock];
	ret = (sLastKeyDown >> 8) & 0xff;  //  Scan code
	if (ret / 8 == group)
		ret = (1 << (ret % 8));
	else ret = 0;
	if (group == 7) {
		/* Drop the sticky copy of the five live scans, then apply keyUp state. */
		ret &= ~(1 | 2 | 4 | 16 | 64);
		ret |= held;
	}
//	printf("MacNative_bitsns %d\n", group);
	return ret;
}

/*  X680x0 B_KEYSNS  */
/*  Peek only. Must not go through MacNative_keyin(0xfe): that path drops
    scan-only keys (KIGOU/TOROKU/XF, ascii 0) as "no character".
    Include modifier make/break (0x70-0x73 / 0xf0-0xf3); B_KEYINP already
    returns them, and EDIT uses 0x70/0xf0 to switch the function-key guide.  */
int
MacNative_keysns(void)
{
	uint16_t ch = [X68kView getKeyWithOptions:kGetKeyNoWaitOption | kGetKeyKeepInBufferOption | kGetKeySenseModifiersOption];
	return ch != 0;
}

/* inkey3 keeps redrawing until 0xff can return. Modifier make/break
   (0x70-0x73 / 0xf0-0xf3) stays queued and 0xff skips it, so those
   events must not count as a waiting key. The buffer is left as it is. */
int
MacNative_key_readable(void)
{
	int i, found;

	if (sLock == nil)
		return 0;
	[sLock lock];
	found = 0;
	for (i = 0; i < sKeyBufferCount; i++) {
		uint16_t ch;

		ch = (uint16_t)(sKeyBuffer[(sKeyBufferBase + i) % kKeyBufferMax] & 0xffff);
		if (ch != 0 && ch < 0x7000) {
			found = 1;
			break;
		}
	}
	[sLock unlock];
	return found;
}

void
MacNative_key_wait(void)
{
	/* Replaces while(B_KEYSNS()==0). MacNative_keyin(0xfe) is a character
	   peek: F1-F10 expand through fnc_func, which stays empty, so the
	   peek returns 0 and then deletes the key. USER EXC and track exclusive
	   read the scan code with B_KEYINP afterwards. The chord selector waits
	   on B_KEYSNS so Shift make/break can switch its guide.
	   Modifier make/break (0x70xx / 0xf0xx) stays out of this wait. */
	/* Show pending VRAM before parking on usleep. */
	MacNative_display_flush();
	while (MacNative_key_readable() == 0) {
		sted_reset_sysex_poll();
		usleep(50000);
	}
}

void
MacNative_midi_wait(void)
{
	/* PLAY returns before the player thread marks transport active, and the
	   editor then waits here. Leave when that flag rises so the next loop
	   can follow. Already active on entry means ESC left follow while
	   playback continues, so keep waiting for a key or MIDI input. */
	int was_active;

	was_active = rcp_transport_is_active();
	while (1) {
		/* Same poll as inkey3: drain EXT FA/FB/FC off the MIDI callback. */
		locator_refresh(0);
		if (MacNative_keysns())
			return;
		sted_reset_sysex_poll();
		if (is_midi_in())
			return;
		if (!was_active && rcp_transport_is_active())
			return;
		usleep(10000);
	}
}

void
MacNative_ledmod(int code, int onoff)
{
//  Not implemented
//	printf("MacNative_ledmod %d %d\n", code, onoff);
}

#pragma mark "=== Mouse functions ==="

void
MacNative_ms_curof(void)
{
}

void
MacNative_ms_curon(void)
{
}

int
MacNative_ms_getdt(void)
{
	int buttons;

	if (sLock == nil)
		return 0;
	[sLock lock];
	buttons = sMsButtons;
	[sLock unlock];
	return buttons;
}

void
MacNative_ms_init(void)
{
	if (sLock == nil)
		return;
	[sLock lock];
	sMsButtons = 0;
	sMsMinX = 0;
	sMsMinY = 0;
	sMsMaxX = sTextWidth - 1;
	sMsMaxY = sTextHeight - 1;
	[sLock unlock];
}

int
MacNative_ms_limit( int xs, int ys, int xe, int ye )
{
	if (sLock == nil)
		return 0;
	[sLock lock];
	sMsMinX = xs;
	sMsMinY = ys;
	sMsMaxX = xe;
	sMsMaxY = ye;
	[sLock unlock];
	return 0;
}

int
MacNative_ms_pos(int *x, int *y)
{
	if (sLock == nil)
		return 0;
	[sLock lock];
	if (x != NULL)
		*x = sMsX;
	if (y != NULL)
		*y = sMsY;
	[sLock unlock];
	return 0;
}

static int
jis_to_sjis(int code)
{
	uint8_t c1, c2;
	c1 = (code >> 8) & 0xff;
	c2 = code & 0xff;
	if (c1 % 2) {
		c1 = ((c1 + 1) / 2) + 0x70;
		c2 = c2 + 0x1f;
	} else {
		c1 = (c1 / 2) + 0x70;
		c2 = c2 + 0x7d;
	}
	if (c1 >= 0xa0)
		c1 = c1 + 0x40;
	if (c2 >= 0x7f)
		c2 = c2 + 1;
	return ((int)c1 << 8) + c2;
	
}

int
MacNative_defchr(int type, int code, const void *buff)
{
	uint8_t c1, c2, n1, n2;
	int scode = code;
	if ((code >= 0x7621 && code <= 0x767e) || (code >= 0x7721 && code <= 0x777e)) {
		/*  Shift-jis 0xeb9f-0xebfc, 0xec40-0xec7e  */
		scode = jis_to_sjis(code);
	}
	c1 = (scode >> 8) & 0xff;
	c2 = scode & 0xff;
	if ((scode >= 0xeb9f && scode <= 0xebfc) || (scode >= 0xec40 && scode <= 0xec9e)) {
		/*  test  */
		int i, j, b, bb;
		uint8_t *p = (uint8_t *)buff;
		if (sKanjiData == NULL)
			return -1;
		n1 = c1 - (0xe0 - 31);
		if (c2 >= 0x40 && c2 <= 0x7e)
			n2 = c2 - 0x40;
		else n2 = c2 - (0x80 - 63);
	//	printf("defchr %04x\n", scode);
		for (i = 0; i < 32; i++) {
		//	if (i % 2 == 0)
		//		printf("%02d:", i);
			b = p[i];
			bb = 0;
			for (j = 0; j < 8; j++) {
				if (b & (0x80 >> j))
					bb |= (1 << j);
		//		printf("%c", (bb & (1 << j) ? '#' : '.'));
			}
		//	if (i % 2 == 1)
		//		printf("\n");
			sKanjiData[(n1 * 188 + n2) * 32 + i] = bb;
		}
	} else {
		printf("Non-definable character code %04X [%04X]\n", scode, code);
		return -1;
	}
	return 0;
}

/*  The following functions are called from the X68000 thread, which cannot
    access directly to the Application Kit. So it 'throws' message to the main
    thread, which is handled in -[X68kView timerHandler:].  */

/* Open/save panel title. Japanese is 名前(ext, ext)のロード / のセーブ.
 * English keeps "..." after the extension list. extHint is "trk, mid"
 * with no leading dots, the same shape as the song panel. COMPOSE and
 * DEFINE keep a fixed list because load and save do not share one. */
static NSString *
STedFilePanelTitle(int is_save, const char *mes, NSString *extHint)
{
	NSString *fmt;

	if (mes == NULL)
		return @"";
	if (strcmp(mes, "COMPOSE") == 0) {
		if (is_save)
			return NSLocalizedString(
				@"SAVE SONG FILE (rcp, r36, mid, abc)...",
				@"Song save panel");
		return NSLocalizedString(
			@"LOAD SONG FILE (rcp, r36, mid, g36, g18, abc)...",
			@"Song open panel");
	}
	if (strcmp(mes, "DEFINE") == 0 && !is_save)
		return NSLocalizedString(
			@"LOAD Module define file(def, dfb)...",
			@"UNIT SEL open panel");

	fmt = nil;
	if (strcmp(mes, "TRACK") == 0) {
		if (is_save)
			fmt = NSLocalizedString(@"SAVE TRACK FILE (%@)...",
				@"Track save panel");
		else
			fmt = NSLocalizedString(@"LOAD TRACK FILE (%@)...",
				@"Track open panel");
	} else if (strcmp(mes, "PART") == 0) {
		if (is_save)
			fmt = NSLocalizedString(@"SAVE PART FILE (%@)...",
				@"Part save panel");
		else
			fmt = NSLocalizedString(@"LOAD PART FILE (%@)...",
				@"Part open panel");
	} else if (strcmp(mes, "RHYTHM ASSIGN") == 0) {
		if (is_save)
			fmt = NSLocalizedString(@"SAVE RHYTHM ASSIGN FILE (%@)...",
				@"Rhythm assign save panel");
		else
			fmt = NSLocalizedString(@"LOAD RHYTHM ASSIGN FILE (%@)...",
				@"Rhythm assign open panel");
	} else if (strcmp(mes, "CM-CONTROL") == 0) {
		if (is_save)
			fmt = NSLocalizedString(@"SAVE CM-CONTROL FILE (%@)...",
				@"CM-64 control save panel");
		else
			fmt = NSLocalizedString(@"LOAD CM-CONTROL FILE (%@)...",
				@"CM-64 control open panel");
	} else if (strcmp(mes, "GS-CONTROL") == 0) {
		if (is_save)
			fmt = NSLocalizedString(@"SAVE GS-CONTROL FILE (%@)...",
				@"SC-55 control save panel");
		else
			fmt = NSLocalizedString(@"LOAD GS-CONTROL FILE (%@)...",
				@"SC-55 control open panel");
	} else if (strcmp(mes, "TEXT") == 0) {
		if (is_save)
			fmt = NSLocalizedString(@"SAVE TEXT FILE (%@)...",
				@"Part text save panel");
		else
			fmt = NSLocalizedString(@"LOAD TEXT FILE (%@)...",
				@"Part text open panel");
	} else if (strcmp(mes, "EXCLUSIVE(TEXT)") == 0) {
		if (is_save)
			fmt = NSLocalizedString(@"SAVE EXCLUSIVE(TEXT) FILE (%@)...",
				@"Track exclusive save panel");
		else
			fmt = NSLocalizedString(@"LOAD EXCLUSIVE(TEXT) FILE (%@)...",
				@"Track exclusive open panel");
	} else if (strcmp(mes, "User Exclusive(ALL)") == 0) {
		if (is_save)
			fmt = NSLocalizedString(@"SAVE User Exclusive(ALL) FILE (%@)...",
				@"User exclusive bulk save panel");
		else
			fmt = NSLocalizedString(@"LOAD User Exclusive(ALL) FILE (%@)...",
				@"User exclusive bulk open panel");
	} else if (strcmp(mes, "User Exclusive(ONE)") == 0) {
		if (is_save)
			fmt = NSLocalizedString(@"SAVE User Exclusive(ONE) FILE (%@)...",
				@"User exclusive single save panel");
		else
			fmt = NSLocalizedString(@"LOAD User Exclusive(ONE) FILE (%@)...",
				@"User exclusive single open panel");
	}
	if (fmt != nil && [extHint length] > 0)
		return [NSString stringWithFormat:fmt, extHint];
	if ([extHint length] > 0)
		return [NSString stringWithFormat:@"%@ %@ FILE (%@)...",
			(is_save ? @"SAVE" : @"LOAD"),
			[NSString stringWithUTF8String:mes], extHint];
	return [NSString stringWithFormat:@"%@ %@ FILE...",
		(is_save ? @"SAVE" : @"LOAD"),
		[NSString stringWithUTF8String:mes]];
}

static void
s_MacSelectFile(void **args)
{
	char *fna, *path;
	int is_save;
	const char *mes, *ext;
	int *def_scope_out;
	id panel;
	id formatNames = nil;
	NSSegmentedControl *scopeSeg = nil;
	int i;
	char *p, *pp;
	NSMutableArray *filetypes;
	NSMutableArray *contentTypes;
	NSMutableDictionary *typeByExt;
	NSString *title;
	
	fna = (char *)args[0];
	path = (char *)args[1];
	is_save = (int)(intptr_t)args[2];
	mes = (const char *)args[3];
	ext = (const char *)args[4];
	def_scope_out = (int *)args[5];
	
	if (is_save)
		panel = [NSSavePanel savePanel];
	else
		panel = [NSOpenPanel openPanel];
	if (ext != NULL && ext != nil) {
		pp = p = strdup(ext);
		filetypes = [NSMutableArray array];
		for (i = 0; p[i] != 0; i++)
			p[i] = tolower(p[i]);
		while (p != NULL && *p != 0) {
			char *tok = strsep(&p, ":");
			if (*tok != 0)
				[filetypes addObject:[NSString stringWithUTF8String:tok]];
		}
		free(pp);
	} else filetypes = nil;
	contentTypes = nil;
	typeByExt = nil;
	if (filetypes == nil) {
		[panel setAllowedContentTypes:@[]];
	} else {
		NSString *extString;
		UTType *type;
		contentTypes = [NSMutableArray arrayWithCapacity:[filetypes count]];
		typeByExt = [NSMutableDictionary dictionaryWithCapacity:[filetypes count]];
		for (extString in filetypes) {
			/* public.midi-audio lists "midi" ahead of "mid", and the save
			 * panel writes that preferred extension. On save, pass the
			 * exported type whose only extension is "mid". Opening still
			 * resolves "mid" through typeWithFilenameExtension:, which
			 * returns public.midi-audio, so .midi files stay selectable.
			 * Unknown extensions such as ras have no system type. A tag
			 * type keeps them in the filter instead of dropping them.
			 */
			if (is_save && [extString isEqualToString:@"mid"])
				type = [UTType exportedTypeWithIdentifier:@"com.github.STed2.mid"];
			else if (is_save && [extString isEqualToString:@"abc"])
				type = [UTType exportedTypeWithIdentifier:@"com.github.STed2.abc"];
			else
				type = [UTType typeWithFilenameExtension:extString];
			if (type == nil)
				type = [UTType typeWithTag:extString
						  tagClass:UTTagClassFilenameExtension
					   conformingToType:UTTypeData];
			if (type != nil) {
				[contentTypes addObject:type];
				[typeByExt setObject:type forKey:extString];
			}
		}
		[panel setAllowedContentTypes:contentTypes];
	}
	/* showsContentTypes is available on macOS 15 and later.
	 * The deployment target stays macOS 12, so the call is checked at runtime.
	 * On macOS 15+, the save panel lists allowedContentTypes in a format menu.
	 */
	if (@available(macOS 15.0, *)) {
		if (is_save) {
			[(NSSavePanel *)panel setShowsContentTypes:YES];
			formatNames = [[STedSaveFormatDelegate alloc] init];
			[(NSSavePanel *)panel setDelegate:formatNames];
		}
	}
	if (mes != NULL) {
		NSMutableString *extHint = [NSMutableString string];
		NSString *one;
		/* Title is often hidden on modern open/save panels; message shows
		 * inside the sheet. The open panel has no format menu, so the
		 * extension list is the guide (e.g. リズムアサインファイル(ras)のロード). */
		if (filetypes != nil) {
			for (one in filetypes) {
				if ([extHint length] > 0)
					[extHint appendString:@", "];
				[extHint appendString:one];
			}
		}
		title = STedFilePanelTitle(is_save, mes, extHint);
		[panel setTitle:title];
		[panel setMessage:title];
	}
	/* Classic fsel starts in the caller path (e.g. #def_path= for UNIT SEL). */
	if (path != NULL && path[0] != 0) {
		NSString *dir = [NSString stringWithUTF8String:path];
		NSURL *dirURL = (dir != nil) ? [NSURL fileURLWithPath:dir isDirectory:YES] : nil;
		if (dirURL != nil)
			[panel setDirectoryURL:dirURL];
	}
	if (is_save && fna != NULL && fna[0] != 0) {
		NSString *name = [NSString stringWithUTF8String:fna];
		NSString *nameExt;
		UTType *match;
		if (name != nil)
			[(NSSavePanel *)panel setNameFieldStringValue:name];
		/* The format menu otherwise stays on the first allowed type, so a
		 * proposed Aja.mid still shows .rcp until the user picks again.
		 * currentContentType is the menu selection, and it is macOS 15+. */
		nameExt = (name != nil) ? [[name pathExtension] lowercaseString] : nil;
		match = (nameExt != nil) ? [typeByExt objectForKey:nameExt] : nil;
		if (@available(macOS 15.0, *)) {
			if (match != nil)
				[(NSSavePanel *)panel setCurrentContentType:match];
		}
	}
	/* UNIT SEL: A / B / A&B target on the open panel accessory. */
	if (!is_save && def_scope_out != NULL) {
		NSView *acc;
		NSTextField *lab;
		NSString *scopeLabel;
		NSRect labFrame, segFrame;
		NSInteger sel;
		CGFloat accW;

		scopeLabel = NSLocalizedString(@"Apply Part To:",
			@"UNIT SEL open panel accessory");
		acc = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 36)] autorelease];
		lab = [[[NSTextField alloc] initWithFrame:NSMakeRect(8, 8, 400, 20)] autorelease];
		[lab setStringValue:scopeLabel];
		[lab setFont:[NSFont systemFontOfSize:13]];
		[lab setBezeled:NO];
		[lab setDrawsBackground:NO];
		[lab setEditable:NO];
		[lab setSelectable:NO];
		[lab sizeToFit];
		labFrame = [lab frame];
		labFrame.origin.x = 8;
		labFrame.origin.y = 18 - labFrame.size.height / 2;
		[lab setFrame:labFrame];
		[acc addSubview:lab];

		segFrame = NSMakeRect(NSMaxX(labFrame) + 8, 6, 220, 24);
		scopeSeg = [[[NSSegmentedControl alloc] initWithFrame:segFrame] autorelease];
		[scopeSeg setSegmentCount:3];
		[scopeSeg setLabel:@"A" forSegment:0];
		[scopeSeg setLabel:@"B" forSegment:1];
		[scopeSeg setLabel:@"A&B" forSegment:2];
		[scopeSeg setSelectedSegment:2]; /* default both — current behavior */
		sel = *def_scope_out;
		if (sel >= 0 && sel <= 2)
			[scopeSeg setSelectedSegment:sel];
		[acc addSubview:scopeSeg];
		accW = NSMaxX(segFrame) + 12;
		if (accW < 360)
			accW = 360;
		[acc setFrameSize:NSMakeSize(accW, 36)];
		[panel setAccessoryView:acc];
		if ([panel respondsToSelector:@selector(setAccessoryViewDisclosed:)])
			[(NSOpenPanel *)panel setAccessoryViewDisclosed:YES];
	}
	if ([panel runModal] == NSModalResponseOK) {
		NSString *pathstr = [[panel URL] path];
		NSString *lastComp = [pathstr lastPathComponent];
		NSString *dirPath = [pathstr stringByDeletingLastPathComponent];
		strncpy(fna, [lastComp fileSystemRepresentation], PATHLEN - 1);
		fna[PATHLEN - 1] = 0;
		strncpy(path, [dirPath fileSystemRepresentation], PATHLEN - 2);
		path[PATHLEN - 2] = 0;
		strcat(path, "/");
		if (def_scope_out != NULL && scopeSeg != nil)
			*def_scope_out = (int)[scopeSeg selectedSegment];
	} else {
		fna[0] = 0;
	}
	if (formatNames != nil) {
		[(NSSavePanel *)panel setDelegate:nil];
		[formatNames release];
	}
	sRequestAppKitCall = 0;
}

static void
s_MacErrorBox(void **args)
{
	const char *mes = (const char *)args[0];
	int icon = (int)(intptr_t)args[1];
	NSAlert *alert = [[NSAlert alloc] init];
	[alert setInformativeText:[NSString stringWithUTF8String:mes]];
	[alert setAlertStyle:icon]; /* 0: warning, 1: information, 2: critical */
	[alert runModal];
	[alert release];
	sRequestAppKitCall = 0;
}

/* Graphic palette chip, same expansion the screen bitmap uses. */
static NSColor *
PaletteChipColor(int index)
{
	uint32_t c = NSSwapBigIntToHost(sGraphPalette[index & 15]);
	return [NSColor colorWithCalibratedRed:((c >> 24) & 0xff) / 255.0
					  green:((c >> 16) & 0xff) / 255.0
					   blue:((c >> 8) & 0xff) / 255.0
					  alpha:1.0];
}

static void
s_line_input(void **args)
{
	char *buf = (char *)args[0];
	int len = (int)(intptr_t)args[1];
	int flag = (int)(intptr_t)args[2];  /*  1 on first call, 0 otherwise  */
	int down = (int)(intptr_t)args[3];  /*  pixels toward the bottom of the screen  */
	int x, y, width;
	NSRect frame;
	NSTextField *tf;
	NSFont *font;
	const char *psName;
	NSColor *fg, *bg;
	if (flag == 0)
		return;
	x = sCursorX * 8 - 2;
	y = sTextHeight - 18 - sCursorY * 16 - down;
	width = (len & 0xff) * 8 + 4;
	frame = NSMakeRect(x, y, width, 24);
	tf = [[NSTextField alloc] initWithFrame:frame];
	/* Trial: ink is palette 0 (back), ground is palette 3 (cursor/message). */
	fg = PaletteChipColor(0);
	bg = PaletteChipColor(3);
	[tf setTextColor:fg];
	[tf setBackgroundColor:bg];
	[tf setDrawsBackground:YES];
	[tf setDelegate:sMainView];
	/* Same face as the screen bitmap. Size 16 matches the text cell.
	   The screen still squeezes glyphs into 8x16; this field does not. */
	psName = sAppliedMacFont;
	if (psName[0] == 0)
		psName = kBundledFontPSName;
	font = [NSFont fontWithName:[NSString stringWithUTF8String:psName] size:16];
	if (font == nil)
		font = [NSFont userFixedPitchFontOfSize:16];
	[tf setFont:font];
	[tf setStringValue:[NSString stringWithCString:buf encoding:NSShiftJISStringEncoding]];
	[sMainView addSubview:tf];
	[[sMainView window] makeFirstResponder:tf];
	/* The field opens with the whole string selected. Paint that range
	   with the same pair, or the system accent covers the glyphs. */
	{
		NSText *ed = [tf currentEditor];
		if ([ed isKindOfClass:[NSTextView class]]) {
			NSTextView *tv = (NSTextView *)ed;
			NSMutableDictionary *attrs = [[tv selectedTextAttributes] mutableCopy];
			if (attrs == nil)
				attrs = [[NSMutableDictionary alloc] init];
			[attrs setObject:bg forKey:NSBackgroundColorAttributeName];
			[attrs setObject:fg forKey:NSForegroundColorAttributeName];
			[tv setSelectedTextAttributes:attrs];
			[attrs release];
			[tv setInsertionPointColor:fg];
		}
	}
	[tf selectText:nil];
	[tf unregisterDraggedTypes];
	args[2] = (void *)0;  /*  Avoid duplicate call  */
}

void
MacSelectFile(char *fna, char *path, int is_save, const char *mes, const char *ext,
	      int *def_scope_out)
{
	void *args[] = {
		(void *)s_MacSelectFile, (void *)fna, (void *)path,
		(void *)(intptr_t)is_save, (void *)mes, (void *)ext,
		(void *)def_scope_out
	};
	sRequestAppKitArgs = args;
	sRequestAppKitCall = 1;
	while (sRequestAppKitCall == 1) {
		usleep(100000);
	}
}

void
MacErrorBox(const char *mes, int icon)
{
	void *args[] = {(void *)s_MacErrorBox, (void *)mes, (void *)(intptr_t)icon};
	sRequestAppKitArgs = args;
	sRequestAppKitCall = 2;
	while (sRequestAppKitCall == 2) {
		usleep(100000);
	}
}

static void
line_input_wait(char *buf, int len, int down)
{
	STED_CMDKEY_BLOCK();
	void *args[] = {(void *)s_line_input, (void *)buf, (void *)(intptr_t)len,
		(void *)(intptr_t)1, (void *)(intptr_t)down};
	sRequestAppKitArgs = args;
	sRequestAppKitCall = 3;
	while (sRequestAppKitCall == 3) {
		usleep(100000);
	}
}

void
line_input(char *buf, int len)
{
	line_input_wait(buf, len, 0);
}

void
line_input_down(char *buf, int len, int down)
{
	line_input_wait(buf, len, down);
}

@end
