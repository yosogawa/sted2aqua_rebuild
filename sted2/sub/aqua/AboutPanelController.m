/* About panel. License text comes from the localized about.license string
   (GPL 2 and the font license). */
/* Copyright 2026 Yoshinori Ogawa */

#import "AboutPanelController.h"
#import "UpdateChecker.h"

@interface AboutPanelController ()
/* Incremented when the body text changes; a late update result is dropped
   if another page was shown in the meantime. */
@property (nonatomic) NSInteger pageGeneration;
@end

static NSAttributedString *PlainText(NSString *text)
{
	return [[[NSAttributedString alloc] initWithString:(text != nil ? text : @"")] autorelease];
}

/* Body and chrome come from Localizable.strings (en / ja).
   The xib holds the layout only. */

@implementation AboutPanelController

+ (void)showPanel
{
	static AboutPanelController *panel = nil;

	if (panel == nil)
		panel = [[AboutPanelController alloc] initWithWindowNibName:@"AboutPanel"];
	[panel showWindow:nil];
}

- (void)windowDidLoad
{
	NSBundle *bundle;
	NSString *shortVersion;
	NSString *build;
	NSImage *icon;

	[super windowDidLoad];
	[[self window] setReleasedWhenClosed:NO];
	[[self window] setContentMinSize:NSMakeSize(480, 300)];
	[[self window] setTitle:NSLocalizedString(@"About STed2", @"About window title")];
	[self.authorsButton setTitle:NSLocalizedString(@"Authors", @"About page button")];
	[self.licenseButton setTitle:NSLocalizedString(@"License", @"About page button")];
	[self.memorialButton setTitle:NSLocalizedString(@"RIP", @"Memorial notice button")];
	[self.updateButton setTitle:NSLocalizedString(@"Check for Updates", @"Update check button")];
	[[self window] center];

	icon = [NSApp applicationIconImage];
	if (icon != nil)
		[self.iconView setImage:icon];

	bundle = [NSBundle mainBundle];
	shortVersion = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
	build = [bundle objectForInfoDictionaryKey:@"CFBundleVersion"];
	if (shortVersion == nil)
		shortVersion = @"";
	if (build == nil)
		build = @"";
	[self.versionField setStringValue:[NSString stringWithFormat:@"%@ (%@)", shortVersion, build]];

	[self.authorsButton setButtonType:NSButtonTypePushOnPushOff];
	[self.licenseButton setButtonType:NSButtonTypePushOnPushOff];
	[self.memorialButton setButtonType:NSButtonTypePushOnPushOff];
	[[self.bodyText textContainer] setWidthTracksTextView:YES];
	[self.bodyText setRichText:YES];	/* update results contain links */
	[self.bodyText setEditable:NO];
	[self.bodyText setSelectable:YES];
	[self showAuthors:self.authorsButton];
}

- (NSString *)memorialString
{
	NSString *path;
	NSString *text;

	path = [[NSBundle mainBundle] pathForResource:@"tuitou" ofType:@"doc"];
	text = nil;
	if (path != nil)
		text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
	if (text == nil)
		text = @"";
	text = [text stringByReplacingOccurrencesOfString:@"\x1a" withString:@""];
	text = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
	text = [text stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
	return text;
}

- (void)showText:(NSString *)text button:(NSButton *)button
{
	[self.authorsButton setState:NSControlStateValueOff];
	[self.licenseButton setState:NSControlStateValueOff];
	[self.memorialButton setState:NSControlStateValueOff];
	[button setState:NSControlStateValueOn];

	self.pageGeneration += 1;
	[self showAttributedText:PlainText(text)];
}

- (void)showAttributedText:(NSAttributedString *)text
{
	NSFont *font;
	NSMutableAttributedString *colored;
	NSRange all;

	/* An attributed string has no text color of its own (black), which is
	   unreadable in dark appearance. Use the dynamic text color, except for links. */
	colored = [[text mutableCopy] autorelease];
	all = NSMakeRange(0, [colored length]);
	[colored addAttribute:NSForegroundColorAttributeName value:[NSColor textColor] range:all];
	[colored enumerateAttribute:NSLinkAttributeName inRange:all options:0 usingBlock:^(id value, NSRange range, BOOL *stop) {
		(void)stop;
		if (value != nil)
			[colored removeAttribute:NSForegroundColorAttributeName range:range];
	}];

	font = [self.bodyText font];
	[[self.bodyText textStorage] setAttributedString:colored];
	if (font != nil)
		[self.bodyText setFont:font];
	[self.bodyText scrollRangeToVisible:NSMakeRange(0, 0)];
}

- (IBAction)checkUpdates:(id)sender
{
	NSInteger generation;

	(void)sender;
	[self.authorsButton setState:NSControlStateValueOff];
	[self.licenseButton setState:NSControlStateValueOff];
	[self.memorialButton setState:NSControlStateValueOff];

	self.pageGeneration += 1;
	generation = self.pageGeneration;
	[self.updateButton setEnabled:NO];
	[self showAttributedText:PlainText(NSLocalizedString(@"Checking for updates...", @"Update check in progress"))];

	[UpdateChecker checkWithCompletion:^(NSAttributedString *text) {
		[self.updateButton setEnabled:YES];
		if (generation == self.pageGeneration)
			[self showAttributedText:text];
	}];
}

- (IBAction)showAuthors:(id)sender
{
	(void)sender;
	[self showText:NSLocalizedString(@"about.authors", @"About authors page") button:self.authorsButton];
}

- (IBAction)showLicense:(id)sender
{
	(void)sender;
	[self showText:NSLocalizedString(@"about.license", @"About license page") button:self.licenseButton];
}

- (IBAction)showMemorial:(id)sender
{
	(void)sender;
	[self showText:[self memorialString] button:self.memorialButton];
}

@end
