#import "DLSSynthPanel.h"
#import "InternalSynth.h"
#import "MIDISettingsController.h"

#include "sted.h"

#include <CoreAudio/CoreAudio.h>
#include <math.h>

enum {
	kPanelW = 468,
	kPanelH = 698,
	kMargin = 20,
	kLabelW = 112,
	kValueW = 78,
	kRowH = 26,
	kRowStep = 36,
	kSepSpace = 16,
	kPresetCount = 6,	/* [0] = FLAT, [1..5] = user memories. */
	kPresetFlat = 0
};

/* Total Effect presets. Trim is intentionally not part of a preset. */
typedef struct {
	float bassGain;
	float trebleGain;
	int reverbPreset;
	float reverbMix;
	float limiterBoost;
} EffectPreset;

/* Factory values. [0] is FLAT (unity, read-only); [4] and [5] start as a copy
   of [1] (Band) so the user can edit from a musical starting point. */
static const EffectPreset kPresetFactory[kPresetCount] = {
	{ 0.0f, 0.0f, 3, 0.0f, 0.0f },		/* FLAT */
	{ 1.5f, 1.0f, 1, 3.0f, 3.0f },		/* 1: Band */
	{ 2.5f, 2.0f, 0, 2.0f, 5.0f },		/* 2: EDM */
	{ -0.5f, 0.5f, 3, 7.0f, 1.0f },		/* 3: Concert hall */
	{ 1.5f, 1.0f, 1, 3.0f, 3.0f },		/* 4: same as 1 (Band) */
	{ 1.5f, 1.0f, 1, 3.0f, 3.0f }		/* 5: same as 1 (Band) */
};

static NSString *
PresetKey(int slot)
{
	return [NSString stringWithFormat:@"DLSEffectPreset%d", slot];
}

static NSDictionary *
PresetStored(int slot)
{
	NSDictionary *d;

	if (slot <= kPresetFlat || slot >= kPresetCount)
		return nil;
	d = [[NSUserDefaults standardUserDefaults] dictionaryForKey:PresetKey(slot)];
	if (d == nil || [d objectForKey:@"bass"] == nil || [d objectForKey:@"treble"] == nil
	 || [d objectForKey:@"reverbType"] == nil || [d objectForKey:@"reverbMix"] == nil
	 || [d objectForKey:@"limiter"] == nil)
		return nil;
	return d;
}

static EffectPreset
PresetLoad(int slot)
{
	NSDictionary *d = PresetStored(slot);
	EffectPreset p;

	if (slot < 0 || slot >= kPresetCount)
		slot = kPresetFlat;
	p = kPresetFactory[slot];
	if (d != nil) {
		p.bassGain = [[d objectForKey:@"bass"] floatValue];
		p.trebleGain = [[d objectForKey:@"treble"] floatValue];
		p.reverbPreset = [[d objectForKey:@"reverbType"] intValue];
		p.reverbMix = [[d objectForKey:@"reverbMix"] floatValue];
		p.limiterBoost = [[d objectForKey:@"limiter"] floatValue];
	}
	return p;
}

static void
PresetSave(int slot, EffectPreset p)
{
	NSDictionary *d;

	if (slot <= kPresetFlat || slot >= kPresetCount)
		return;
	d = [NSDictionary dictionaryWithObjectsAndKeys:
		[NSNumber numberWithFloat:p.bassGain], @"bass",
		[NSNumber numberWithFloat:p.trebleGain], @"treble",
		[NSNumber numberWithInt:p.reverbPreset], @"reverbType",
		[NSNumber numberWithFloat:p.reverbMix], @"reverbMix",
		[NSNumber numberWithFloat:p.limiterBoost], @"limiter",
		nil];
	[[NSUserDefaults standardUserDefaults] setObject:d forKey:PresetKey(slot)];
}

static CGFloat
CenteredLabelY(CGFloat rowY, NSFont *font)
{
	CGFloat lineH = [font ascender] - [font descender];

	return rowY - (kRowH - lineH) * 0.5;
}

static NSString *
SignedDB(double v)
{
	int neg = v < 0.0;
	double a = neg ? -v : v;
	int whole, frac;

	a = floor(a * 10.0 + 0.5);
	whole = (int)(a / 10.0);
	frac = (int)a - whole * 10;
	if (v > 0.0)
		return [NSString stringWithFormat:@"+%d.%d dB", whole, frac];
	if (neg)
		return [NSString stringWithFormat:@"-%d.%d dB", whole, frac];
	return [NSString stringWithFormat:@"%d.%d dB", whole, frac];
}

static NSString *
PlainNumber(double v, int decimals, NSString *suffix)
{
	int scale = 1;
	int i, whole, frac;
	double a = v;

	if (a < 0.0)
		a = 0.0;
	for (i = 0; i < decimals; i++)
		scale *= 10;
	a = floor(a * (double)scale + 0.5);
	whole = (int)(a / (double)scale);
	frac = (int)a - whole * scale;
	if (decimals >= 2)
		return [NSString stringWithFormat:@"%d.%02d%@", whole, frac, suffix];
	return [NSString stringWithFormat:@"%d.%d%@", whole, frac, suffix];
}

/*  15A: y = exp(a*(p-1)), a = ln(0.15)/(0.5-1). Center is 15% (−16.5 dB).
    The left stop is silence; the curve itself bottoms near −33 dB. */
static double
ACurveA(void)
{
	return log(0.15) / (0.5 - 1.0);
}

static double
ACurveGain(double p)
{
	if (p <= 0.0)
		return 0.0;
	if (p >= 1.0)
		return 1.0;
	return exp(ACurveA() * (p - 1.0));
}

static double
ACurvePosition(double linear)
{
	double floorGain = exp(-ACurveA());
	double p;

	if (linear <= floorGain)
		return 0.0;
	if (linear >= 1.0)
		return 1.0;
	p = 1.0 + log(linear) / ACurveA();
	if (p < 0.0)
		return 0.0;
	if (p > 1.0)
		return 1.0;
	return p;
}

static NSString *
VolumeDBLabel(double linear)
{
	if (linear <= 0.0)
		return @"-∞";
	return SignedDB(20.0 * log10(linear));
}

static NSString *
ReverbMixLabel(double v)
{
	int tenths = (int)floor(v * 10.0 + 0.5);

	if (tenths <= 0)
		return @"0(Dry)%";
	if (tenths >= 1000)
		return @"100(Wet)%";
	return PlainNumber(v, 1, @" %");
}

@interface ResetLabel : NSTextField
@end

@implementation ResetLabel
- (void)mouseDown:(NSEvent *)event
{
	(void)event;
	if (![self isEnabled])
		return;
	if ([self target] != nil && [self action] != NULL)
		[[self target] performSelector:[self action] withObject:self];
}
@end

@interface ResetSlider : NSSlider
@end

@implementation ResetSlider
- (void)mouseDown:(NSEvent *)event
{
	if (![self isEnabled])
		return;
	if ([event clickCount] >= 2) {
		[[self target] performSelector:@selector(resetToUnity:) withObject:self];
		return;
	}
	[super mouseDown:event];
}
@end

@interface DLSSynthPanel ()
- (void)reloadOutputDevices;
@end

static DLSSynthPanel *sPanel;

static OSStatus
DLSOutputDevicesChanged(AudioObjectID objectID, UInt32 numberAddresses,
	const AudioObjectPropertyAddress *addresses, void *clientData)
{
	(void)objectID;
	(void)numberAddresses;
	(void)addresses;
	(void)clientData;
	dispatch_async(dispatch_get_main_queue(), ^{
		if (sPanel != nil)
			[sPanel reloadOutputDevices];
	});
	return noErr;
}

@implementation DLSSynthPanel
{
	NSWindow *window;
	NSTextField *bankLabel1;
	NSTextField *bankLabel2;
	NSPopUpButton *bankPopup1;
	NSPopUpButton *bankPopup2;
	int observingPorts;
	NSPopUpButton *roomPopup;
	NSButton *totalEffectCheck;
	NSTextField *trimLabel;
	NSTextField *bassLabel;
	NSTextField *trebleLabel;
	NSTextField *reverbLabel;
	NSTextField *mixLabel;
	NSTextField *limitLabel;
	NSPopUpButton *reverbPopup;
	NSSlider *trimSlider;
	NSSlider *bassSlider;
	NSSlider *trebleSlider;
	NSSlider *mixSlider;
	NSSlider *limitSlider;
	NSSlider *dlsMixSlider;
	NSSlider *dlsMix2Slider;
	NSSlider *amyMixSlider;
	NSSlider *volumeSlider;
	NSTextField *trimValue;
	NSTextField *bassValue;
	NSTextField *trebleValue;
	NSTextField *mixValue;
	NSTextField *limitValue;
	NSTextField *dlsMixValue;
	NSTextField *dlsMix2Value;
	NSTextField *amyMixValue;
	NSTextField *volumeValue;
	NSPopUpButton *outputPopup;
	int observingOutputs;
	NSButton *presetButtons[kPresetCount];
	NSButton *presetMemoryButton;
	int selectedPreset;
}

static const char *kReverbNames[13] = {
	"Small Room",
	"Medium Room",
	"Large Room",
	"Medium Hall",
	"Large Hall",
	"Plate",
	"Medium Chamber",
	"Large Chamber",
	"Cathedral",
	"Large Room 2",
	"Medium Hall 2",
	"Medium Hall 3",
	"Large Hall 2"
};

+ (void)run
{
	if (sPanel == nil)
		sPanel = [[DLSSynthPanel alloc] init];
	[sPanel show];
}

- (void)midiPortsChanged:(NSNotification *)note
{
	(void)note;
	[self syncBankEnabled];
}

- (void)stopObservingPorts
{
	if (!observingPorts)
		return;
	observingPorts = 0;
	[[NSNotificationCenter defaultCenter] removeObserver:self
							name:MIDIPortSettingsChangedNotification
						      object:nil];
}

- (void)stopObservingOutputDevices
{
	AudioObjectPropertyAddress addr;

	if (!observingOutputs)
		return;
	observingOutputs = 0;
	addr.mSelector = kAudioHardwarePropertyDevices;
	addr.mScope = kAudioObjectPropertyScopeGlobal;
	addr.mElement = kAudioObjectPropertyElementMain;
	AudioObjectRemovePropertyListener(kAudioObjectSystemObject, &addr,
		DLSOutputDevicesChanged, NULL);
}

- (void)startObservingOutputDevices
{
	AudioObjectPropertyAddress addr;

	if (observingOutputs)
		return;
	addr.mSelector = kAudioHardwarePropertyDevices;
	addr.mScope = kAudioObjectPropertyScopeGlobal;
	addr.mElement = kAudioObjectPropertyElementMain;
	if (AudioObjectAddPropertyListener(kAudioObjectSystemObject, &addr,
			DLSOutputDevicesChanged, NULL) == noErr)
		observingOutputs = 1;
}

- (void)reloadOutputDevices
{
	DLSOutputDeviceInfo list[64];
	int n, i;
	char uid[DLS_OUTPUT_UID_MAX];
	NSString *current;
	BOOL found = NO;

	if (outputPopup == nil)
		return;
	n = CoreMIDIListOutputDevices(list, 64);
	CoreMIDIGetDLSOutputDevice(uid, sizeof uid);
	current = [NSString stringWithUTF8String:uid];
	if (current == nil)
		current = @"";
	[outputPopup removeAllItems];
	[outputPopup addItemWithTitle:@"Default Sound Output"];
	[[outputPopup lastItem] setRepresentedObject:@""];
	for (i = 0; i < n; i++) {
		NSString *name = [NSString stringWithUTF8String:list[i].name];
		NSString *devUID = [NSString stringWithUTF8String:list[i].uid];
		if (devUID == nil || [devUID length] == 0)
			continue;
		if (name == nil || [name length] == 0)
			name = devUID;
		[outputPopup addItemWithTitle:name];
		[[outputPopup lastItem] setRepresentedObject:devUID];
	}
	for (i = 0; i < (int)[outputPopup numberOfItems]; i++) {
		NSString *rep = [[outputPopup itemAtIndex:i] representedObject];
		if (rep == nil)
			rep = @"";
		if ([rep isEqualToString:current]) {
			[outputPopup selectItemAtIndex:i];
			found = YES;
			break;
		}
	}
	if (!found)
		[outputPopup selectItemAtIndex:0];
}

- (void)startObservingPorts
{
	if (observingPorts)
		return;
	[[NSNotificationCenter defaultCenter]
		addObserver:self
		   selector:@selector(midiPortsChanged:)
		       name:MIDIPortSettingsChangedNotification
		     object:nil];
	observingPorts = 1;
}

- (void)syncBankEnabled
{
	NSString *out1 = [MIDISettingsController outputNameForPort:0];
	NSString *out2 = [MIDISettingsController outputNameForPort:1];
	BOOL en1 = [out1 isEqualToString:@"Apple DLS Synth"];
	BOOL en2 = [out2 isEqualToString:@"Apple DLS Synth 2"];

	[bankLabel1 setEnabled:en1];
	[bankPopup1 setEnabled:en1];
	[bankLabel2 setEnabled:en2];
	[bankPopup2 setEnabled:en2];
}

- (void)dealloc
{
	[self stopObservingPorts];
	[self stopObservingOutputDevices];
	[window setDelegate:nil];
	[bankPopup1 release];
	[bankPopup2 release];
	[roomPopup release];
	[totalEffectCheck release];
	[reverbPopup release];
	[trimSlider release];
	[bassSlider release];
	[trebleSlider release];
	[mixSlider release];
	[limitSlider release];
	[dlsMixSlider release];
	[dlsMix2Slider release];
	[amyMixSlider release];
	[volumeSlider release];
	[outputPopup release];
	for (int i = 0; i < kPresetCount; i++)
		[presetButtons[i] release];
	[presetMemoryButton release];
	[trimValue release];
	[bassValue release];
	[trebleValue release];
	[mixValue release];
	[limitValue release];
	[dlsMixValue release];
	[dlsMix2Value release];
	[amyMixValue release];
	[volumeValue release];
	[window release];
	[super dealloc];
}

- (NSTextField *)addLabel:(NSString *)title y:(CGFloat)y
{
	NSTextField *field = [[ResetLabel alloc] initWithFrame:NSMakeRect(kMargin, y, kLabelW, kRowH)];
	[field setStringValue:title];
	[field setBezeled:NO];
	[field setBordered:NO];
	[field setDrawsBackground:NO];
	[field setEditable:NO];
	[field setSelectable:NO];
	[field setAlignment:NSTextAlignmentRight];
	[field setFrameOrigin:NSMakePoint(kMargin, CenteredLabelY(y, [field font]))];
	[[window contentView] addSubview:field];
	[field release];
	return field;
}

- (NSTextField *)addValueAtY:(CGFloat)y
{
	CGFloat x = kPanelW - kMargin - kValueW;
	NSTextField *field = [[ResetLabel alloc] initWithFrame:NSMakeRect(x, y, kValueW, kRowH)];
	[field setFrameOrigin:NSMakePoint(x, CenteredLabelY(y, [field font]))];
	[field setBezeled:NO];
	[field setBordered:NO];
	[field setDrawsBackground:NO];
	[field setEditable:NO];
	[field setSelectable:NO];
	[field setAlignment:NSTextAlignmentRight];
	[[window contentView] addSubview:field];
	return field;
}

- (NSSlider *)addSliderAtY:(CGFloat)y min:(double)min max:(double)max value:(double)value
{
	CGFloat x = kMargin + kLabelW + 8;
	CGFloat valueX = kPanelW - kMargin - kValueW;
	NSSlider *slider = [[ResetSlider alloc] initWithFrame:NSMakeRect(x, y, valueX - 8 - x, kRowH)];
	[slider setMinValue:min];
	[slider setMaxValue:max];
	[slider setDoubleValue:value];
	[slider setContinuous:YES];
	[slider setTarget:self];
	[slider setAction:@selector(sliderChanged:)];
	[[window contentView] addSubview:slider];
	return slider;
}

- (NSPopUpButton *)addPopupAtY:(CGFloat)y
{
	CGFloat x = kMargin + kLabelW + 8;
	CGFloat w = kPanelW - kMargin - x;
	NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x, y - 2, w, kRowH) pullsDown:NO];
	[[window contentView] addSubview:popup];
	return popup;
}

/*  Left edge of a right-aligned label in the Sound Bank column, in window coordinates. */
- (CGFloat)rightAlignedLabelTextLeft:(NSString *)title font:(NSFont *)font
{
	NSTextFieldCell *cell = [[NSTextFieldCell alloc] initTextCell:title];
	NSRect titleRect;
	NSDictionary *attrs;
	CGFloat textW;

	[cell setFont:font];
	[cell setAlignment:NSTextAlignmentRight];
	[cell setBordered:NO];
	[cell setBezeled:NO];
	[cell setDrawsBackground:NO];
	titleRect = [cell titleRectForBounds:NSMakeRect(0, 0, kLabelW, kRowH)];
	attrs = [NSDictionary dictionaryWithObject:font forKey:NSFontAttributeName];
	textW = [title sizeWithAttributes:attrs].width;
	[cell release];
	return kMargin + NSMaxX(titleRect) - textW;
}

- (void)addWideLabel:(NSString *)title y:(CGFloat)y
{
	NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
	NSRect titleRect;
	CGFloat glyphX, x, w;

	[field setStringValue:title];
	[field setBezeled:NO];
	[field setBordered:NO];
	[field setDrawsBackground:NO];
	[field setEditable:NO];
	[field setSelectable:NO];
	[field setAlignment:NSTextAlignmentLeft];
	glyphX = [self rightAlignedLabelTextLeft:@"Sound Bank" font:[field font]];
	titleRect = [[field cell] titleRectForBounds:NSMakeRect(0, 0, kPanelW, kRowH)];
	x = glyphX - NSMinX(titleRect);
	w = kPanelW - kMargin - x;
	[field setFrame:NSMakeRect(x, CenteredLabelY(y, [field font]), w, kRowH)];
	[[window contentView] addSubview:field];
	[field release];
}

- (NSButton *)addTotalEffectCheckboxAtY:(CGFloat)y on:(BOOL)on
{
	NSButton *box = [[NSButton alloc] initWithFrame:NSZeroRect];
	CGFloat x;

	[box setButtonType:NSButtonTypeSwitch];
	[box setTitle:@"Total Effect"];
	[box sizeToFit];
	[box setState:on ? NSControlStateValueOn : NSControlStateValueOff];
	[box setTarget:self];
	[box setAction:@selector(totalEffectChanged:)];
	x = [self rightAlignedLabelTextLeft:@"Sound Bank" font:[box font]];
	[box setFrame:NSMakeRect(x, y - 1, [box frame].size.width + 4, kRowH)];
	[[window contentView] addSubview:box];
	return box;
}

- (void)addSeparatorBeforeRowAtY:(CGFloat)rowY
{
	CGFloat gap = kRowStep + kSepSpace - kRowH;
	CGFloat h = 5;
	CGFloat center = rowY + kRowH + gap * 0.5;
	NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(kMargin, center - h * 0.5, kPanelW - kMargin * 2, h)];
	[line setBoxType:NSBoxSeparator];
	[line setTitlePosition:NSNoTitle];
	[[window contentView] addSubview:line];
	[line release];
}

- (void)fillBankPopup:(NSPopUpButton *)popup port:(int)port
{
	NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Audio/Sounds/Banks"];
	NSArray *found = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
	NSMutableArray *names = [NSMutableArray array];
	const char *cur = CoreMIDIDLSSynthFontFilenameForPort(port);
	NSString *current = [NSString stringWithUTF8String:cur != NULL ? cur : ""];
	NSUInteger i;
	BOOL selected = NO;

	[popup removeAllItems];
	[popup addItemWithTitle:@"Built-in (GM)"];
	[[popup lastItem] setRepresentedObject:@""];
	for (i = 0; i < [found count]; i++) {
		NSString *name = [found objectAtIndex:i];
		NSString *ext = [[name pathExtension] lowercaseString];
		if ([ext isEqualToString:@"sf2"] || [ext isEqualToString:@"dls"])
			[names addObject:name];
	}
	[names sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
	for (i = 0; i < [names count]; i++) {
		NSString *name = [names objectAtIndex:i];
		[popup addItemWithTitle:name];
		[[popup lastItem] setRepresentedObject:name];
	}
	if (current == nil)
		current = @"";
	for (i = 0; i < (NSUInteger)[popup numberOfItems]; i++) {
		NSMenuItem *item = [popup itemAtIndex:(NSInteger)i];
		NSString *rep = [item representedObject];
		if (rep != nil && [rep isEqualToString:current]) {
			[popup selectItemAtIndex:(NSInteger)i];
			selected = YES;
			break;
		}
	}
	if (!selected && [current length] > 0) {
		[popup addItemWithTitle:current];
		[[popup lastItem] setRepresentedObject:current];
		[popup selectItem:[popup lastItem]];
	}
}

- (void)fillReverbPopup:(int)preset
{
	int i;
	[reverbPopup removeAllItems];
	for (i = 0; i < 13; i++) {
		[reverbPopup addItemWithTitle:[NSString stringWithUTF8String:kReverbNames[i]]];
		[[reverbPopup lastItem] setTag:i];
	}
	if (preset < 0 || preset > 12)
		preset = 3;
	[reverbPopup selectItemWithTag:preset];
}

- (void)refreshValueLabels
{
	[trimValue setStringValue:SignedDB([trimSlider doubleValue])];
	[bassValue setStringValue:SignedDB([bassSlider doubleValue])];
	[trebleValue setStringValue:SignedDB([trebleSlider doubleValue])];
	[mixValue setStringValue:ReverbMixLabel([mixSlider doubleValue])];
	[limitValue setStringValue:PlainNumber([limitSlider doubleValue], 1, @" dB")];
	[dlsMixValue setStringValue:VolumeDBLabel(ACurveGain([dlsMixSlider doubleValue]))];
	[dlsMix2Value setStringValue:VolumeDBLabel(ACurveGain([dlsMix2Slider doubleValue]))];
	[amyMixValue setStringValue:VolumeDBLabel(ACurveGain([amyMixSlider doubleValue]))];
	[volumeValue setStringValue:VolumeDBLabel(ACurveGain([volumeSlider doubleValue]))];
}

- (void)saveSettings
{
	if (MacNative_save_dls_settings() == 0)
		return;
	NSAlert *alert = [[NSAlert alloc] init];
	[alert setMessageText:@"Could not save sted2.cnf"];
	[alert setInformativeText:@"The DLS settings were applied, but the configuration file could not be written."];
	[alert runModal];
	[alert release];
}

enum {
	kResetTrim = 1,
	kResetBass,
	kResetTreble,
	kResetMix,
	kResetLimit,
	kResetDlsMix,
	kResetDlsMix2,
	kResetAmyMix,
	kResetVolume
};

- (void)armReset:(NSInteger)tag label:(NSTextField *)label slider:(NSSlider *)slider value:(NSTextField *)value phrase:(NSString *)phrase
{
	NSString *clickTip = [NSString stringWithFormat:@"Click to %@", phrase];
	[label setTag:tag];
	[value setTag:tag];
	[slider setTag:tag];
	[label setToolTip:clickTip];
	[value setToolTip:clickTip];
	[slider setToolTip:[NSString stringWithFormat:@"Double-click to %@", phrase]];
	[label setTarget:self];
	[label setAction:@selector(resetToUnity:)];
	[value setTarget:self];
	[value setAction:@selector(resetToUnity:)];
}

- (void)resetToUnity:(id)sender
{
	DLSEffectSettings s;

	switch ([sender tag]) {
	case kResetTrim:
		[trimSlider setDoubleValue:0.0];
		break;
	case kResetBass:
		[bassSlider setDoubleValue:0.0];
		break;
	case kResetTreble:
		[trebleSlider setDoubleValue:0.0];
		break;
	case kResetMix:
		[mixSlider setDoubleValue:0.0];
		break;
	case kResetLimit:
		[limitSlider setDoubleValue:0.0];
		break;
	case kResetDlsMix:
		[dlsMixSlider setDoubleValue:1.0];
		break;
	case kResetDlsMix2:
		[dlsMix2Slider setDoubleValue:1.0];
		break;
	case kResetAmyMix:
		[amyMixSlider setDoubleValue:1.0];
		break;
	case kResetVolume:
		[volumeSlider setDoubleValue:1.0];
		break;
	default:
		return;
	}
	[self refreshValueLabels];
	s = [self settingsFromControls];
	CoreMIDISetDLSEffects(&s);
	[self saveSettings];
}

/* [FLAT] [1] [2] [3] [4] [5] [Memory] across the slider column. */
- (void)addPresetRowAtY:(CGFloat)y
{
	const CGFloat gap = 4;
	const CGFloat flatW = 52;
	const CGFloat slotW = 36;
	const CGFloat memW = 56;
	const CGFloat h = 24;
	CGFloat x = kMargin + kLabelW + 8;
	CGFloat right = kPanelW - kMargin;
	int i;

	selectedPreset = -1;
	for (i = 0; i < kPresetCount; i++) {
		CGFloat w = (i == kPresetFlat) ? flatW : slotW;
		NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(x, y + (kRowH - h) * 0.5, w, h)];

		[b setTag:i];
		[b setButtonType:NSButtonTypePushOnPushOff];
		[b setBezelStyle:NSBezelStyleRounded];
		[b setTarget:self];
		[b setAction:@selector(presetClicked:)];
		[[window contentView] addSubview:b];
		presetButtons[i] = b;
		x += w + gap;
	}
	presetMemoryButton = [[NSButton alloc] initWithFrame:NSMakeRect(right - memW, y + (kRowH - h) * 0.5, memW, h)];
	[presetMemoryButton setTitle:NSLocalizedString(@"Effect Preset Memory", @"effect preset memory button")];
	[presetMemoryButton setBezelStyle:NSBezelStyleRounded];
	[presetMemoryButton setTarget:self];
	[presetMemoryButton setAction:@selector(presetMemoryClicked:)];
	[[window contentView] addSubview:presetMemoryButton];
	[self refreshPresetButtons];
}

- (void)refreshPresetButtons
{
	int i;

	for (i = 0; i < kPresetCount; i++) {
		NSString *title;

		if (i == kPresetFlat)
			title = @"FLAT";
		else if (PresetStored(i) != nil)
			title = [NSString stringWithFormat:@"%d*", i];
		else
			title = [NSString stringWithFormat:@"%d", i];
		[presetButtons[i] setTitle:title];
		[presetButtons[i] setState:(i == selectedPreset ? NSControlStateValueOn : NSControlStateValueOff)];
	}
}

- (void)presetClicked:(id)sender
{
	int n = (int)[sender tag];
	EffectPreset p;
	DLSEffectSettings s;

	if (n < 0 || n >= kPresetCount) {
		[self refreshPresetButtons];
		return;
	}
	selectedPreset = n;
	p = PresetLoad(n);
	[bassSlider setDoubleValue:p.bassGain];
	[trebleSlider setDoubleValue:p.trebleGain];
	if (p.reverbPreset < 0 || p.reverbPreset > 12)
		p.reverbPreset = 3;
	[reverbPopup selectItemWithTag:p.reverbPreset];
	[mixSlider setDoubleValue:p.reverbMix];
	[limitSlider setDoubleValue:p.limiterBoost];
	[self refreshValueLabels];
	[self refreshPresetButtons];
	s = [self settingsFromControls];
	CoreMIDISetDLSEffects(&s);
	[self saveSettings];
}

- (void)presetMemoryClicked:(id)sender
{
	EffectPreset p;

	(void)sender;
	if (selectedPreset <= kPresetFlat || selectedPreset >= kPresetCount) {
		NSBeep();
		return;
	}
	p.bassGain = (float)[bassSlider doubleValue];
	p.trebleGain = (float)[trebleSlider doubleValue];
	p.reverbPreset = (int)[reverbPopup selectedTag];
	p.reverbMix = (float)[mixSlider doubleValue];
	p.limiterBoost = (float)[limitSlider doubleValue];
	PresetSave(selectedPreset, p);
	[self refreshPresetButtons];
}

- (void)fillRoomPopup:(int)preset
{
	int i;
	[roomPopup removeAllItems];
	for (i = 0; i < 13; i++) {
		[roomPopup addItemWithTitle:[NSString stringWithUTF8String:kReverbNames[i]]];
		[[roomPopup lastItem] setTag:i];
	}
	if (preset < 0 || preset > 12)
		preset = 3;
	[roomPopup selectItemWithTag:preset];
}

- (DLSInternalReverb)internalReverbFromControls
{
	DLSInternalReverb s;
	s.useReverb = 1;
	s.roomType = (int)[roomPopup selectedTag];
	return s;
}

- (void)applyInternalReverb
{
	DLSInternalReverb s = [self internalReverbFromControls];
	CoreMIDISetDLSInternalReverb(&s);
	[self saveSettings];
}

- (void)roomTypeChanged:(id)sender
{
	(void)sender;
	[self applyInternalReverb];
}

- (void)buildWindow
{
	DLSEffectSettings fx;
	DLSInternalReverb bus;
	NSPanel *panel;
	CGFloat y = kPanelH - 16 - kRowH;

	CoreMIDIGetDLSEffects(&fx);
	CoreMIDIGetDLSInternalReverb(&bus);
	panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, kPanelW, kPanelH)
					   styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskUtilityWindow)
					     backing:NSBackingStoreBuffered
					       defer:NO];
	window = panel;
	[panel setTitle:NSLocalizedString(@"SoundFont, FX, Mixer Setting",
		@"DLS synth panel title")];
	[panel setFloatingPanel:YES];
	[panel setBecomesKeyOnlyIfNeeded:YES];
	[panel setHidesOnDeactivate:NO];
	[panel setReleasedWhenClosed:NO];
	[panel setDelegate:(id)self];
	[panel center];

	bankLabel1 = [self addLabel:@"DLS 1 Bank" y:y];
	bankPopup1 = [self addPopupAtY:y];
	[bankPopup1 setTag:MIDI_PORT_A];
	[bankPopup1 setTarget:self];
	[bankPopup1 setAction:@selector(bankChanged:)];
	[self fillBankPopup:bankPopup1 port:MIDI_PORT_A];
	y -= kRowStep;

	bankLabel2 = [self addLabel:@"DLS 2 Bank" y:y];
	bankPopup2 = [self addPopupAtY:y];
	[bankPopup2 setTag:MIDI_PORT_B];
	[bankPopup2 setTarget:self];
	[bankPopup2 setAction:@selector(bankChanged:)];
	[self fillBankPopup:bankPopup2 port:MIDI_PORT_B];
	y -= kRowStep;

	[self syncBankEnabled];
	[self startObservingPorts];

	[self addLabel:@"Reverb Type" y:y];
	roomPopup = [self addPopupAtY:y];
	[roomPopup setTarget:self];
	[roomPopup setAction:@selector(roomTypeChanged:)];
	[self fillRoomPopup:bus.roomType];
	y -= kRowStep + kSepSpace;
	[self addSeparatorBeforeRowAtY:y];

	[self addWideLabel:@"Mixer" y:y];
	y -= kRowStep;
	[self armReset:kResetDlsMix
		label:[self addLabel:@"DLS Synth 1" y:y]
	       slider:(dlsMixSlider = [self addSliderAtY:y min:0.0 max:1.0 value:ACurvePosition(fx.dlsVolume)])
		value:(dlsMixValue = [self addValueAtY:y])
	       phrase:@"set 0 dB"];
	y -= kRowStep;
	[self armReset:kResetDlsMix2
		label:[self addLabel:@"DLS Synth 2" y:y]
	       slider:(dlsMix2Slider = [self addSliderAtY:y min:0.0 max:1.0 value:ACurvePosition(fx.dlsVolume2)])
		value:(dlsMix2Value = [self addValueAtY:y])
	       phrase:@"set 0 dB"];
	y -= kRowStep;
	[self armReset:kResetAmyMix
		label:[self addLabel:@"AMY" y:y]
	       slider:(amyMixSlider = [self addSliderAtY:y min:0.0 max:1.0 value:ACurvePosition(fx.amyVolume)])
		value:(amyMixValue = [self addValueAtY:y])
	       phrase:@"set 0 dB"];
	y -= kRowStep + kSepSpace;
	[self addSeparatorBeforeRowAtY:y];

	totalEffectCheck = [self addTotalEffectCheckboxAtY:y on:fx.totalEffect != 0];
	y -= kRowStep;

	trimLabel = [self addLabel:@"Trim" y:y];
	[self armReset:kResetTrim
		label:trimLabel
	       slider:(trimSlider = [self addSliderAtY:y min:-36.0 max:0.0 value:fx.globalGain])
		value:(trimValue = [self addValueAtY:y])
	       phrase:@"set 0 dB"];
	y -= kRowStep;

	[self addPresetRowAtY:y];
	y -= kRowStep;

	bassLabel = [self addLabel:@"Bass Gain" y:y];
	[self armReset:kResetBass
		label:bassLabel
	       slider:(bassSlider = [self addSliderAtY:y min:-6.0 max:12.0 value:fx.bassGain])
		value:(bassValue = [self addValueAtY:y])
	       phrase:@"set 0 dB"];
	y -= kRowStep;

	trebleLabel = [self addLabel:@"Treble Gain" y:y];
	[self armReset:kResetTreble
		label:trebleLabel
	       slider:(trebleSlider = [self addSliderAtY:y min:-6.0 max:12.0 value:fx.trebleGain])
		value:(trebleValue = [self addValueAtY:y])
	       phrase:@"set 0 dB"];
	y -= kRowStep;

	reverbLabel = [self addLabel:@"Reverb Type" y:y];
	reverbPopup = [self addPopupAtY:y];
	[reverbPopup setTarget:self];
	[reverbPopup setAction:@selector(reverbChanged:)];
	[self fillReverbPopup:fx.reverbPreset];
	y -= kRowStep;

	mixLabel = [self addLabel:@"Reverb Mix" y:y];
	[self armReset:kResetMix
		label:mixLabel
	       slider:(mixSlider = [self addSliderAtY:y min:0.0 max:100.0 value:fx.reverbMix])
		value:(mixValue = [self addValueAtY:y])
	       phrase:@"set dry"];
	y -= kRowStep;

	limitLabel = [self addLabel:@"Limiter Boost" y:y];
	[self armReset:kResetLimit
		label:limitLabel
	       slider:(limitSlider = [self addSliderAtY:y min:0.0 max:6.0 value:fx.limiterBoost])
		value:(limitValue = [self addValueAtY:y])
	       phrase:@"set 0 dB"];
	y -= kRowStep + kSepSpace;
	[self addSeparatorBeforeRowAtY:y];

	[self armReset:kResetVolume
		label:[self addLabel:@"Total Volume" y:y]
	       slider:(volumeSlider = [self addSliderAtY:y min:0.0 max:1.0 value:ACurvePosition(fx.volume)])
		value:(volumeValue = [self addValueAtY:y])
	       phrase:@"set 0 dB"];
	y -= kRowStep + kSepSpace;
	[self addSeparatorBeforeRowAtY:y];
	[self addLabel:@"Sound Output" y:y];
	outputPopup = [self addPopupAtY:y];
	[outputPopup setTarget:self];
	[outputPopup setAction:@selector(outputChanged:)];
	[self reloadOutputDevices];
	[self startObservingOutputDevices];
	[self refreshValueLabels];
	[self setEffectControlsEnabled:fx.totalEffect != 0];
}

- (void)setEffectControlsEnabled:(BOOL)on
{
	NSControl *controls[17];
	int i, n;

	for (i = 0; i < kPresetCount; i++)
		[presetButtons[i] setEnabled:on];
	[presetMemoryButton setEnabled:on];

	controls[0] = trimLabel;
	controls[1] = trimSlider;
	controls[2] = trimValue;
	controls[3] = bassLabel;
	controls[4] = bassSlider;
	controls[5] = bassValue;
	controls[6] = trebleLabel;
	controls[7] = trebleSlider;
	controls[8] = trebleValue;
	controls[9] = reverbLabel;
	controls[10] = reverbPopup;
	controls[11] = mixLabel;
	controls[12] = mixSlider;
	controls[13] = mixValue;
	controls[14] = limitLabel;
	controls[15] = limitSlider;
	controls[16] = limitValue;
	n = 17;
	for (i = 0; i < n; i++)
		[controls[i] setEnabled:on];
}

- (void)totalEffectChanged:(id)sender
{
	DLSEffectSettings s = [self settingsFromControls];
	(void)sender;
	[self setEffectControlsEnabled:s.totalEffect != 0];
	CoreMIDISetDLSEffects(&s);
	[self saveSettings];
}

- (DLSEffectSettings)settingsFromControls
{
	DLSEffectSettings s;
	s.globalGain = (float)[trimSlider doubleValue];
	s.bassGain = (float)[bassSlider doubleValue];
	s.trebleGain = (float)[trebleSlider doubleValue];
	s.reverbPreset = (int)[reverbPopup selectedTag];
	s.reverbMix = (float)[mixSlider doubleValue];
	s.limiterBoost = (float)[limitSlider doubleValue];
	s.dlsVolume = (float)ACurveGain([dlsMixSlider doubleValue]);
	s.dlsVolume2 = (float)ACurveGain([dlsMix2Slider doubleValue]);
	s.amyVolume = (float)ACurveGain([amyMixSlider doubleValue]);
	s.volume = (float)ACurveGain([volumeSlider doubleValue]);
	s.totalEffect = [totalEffectCheck state] == NSControlStateValueOn;
	return s;
}

- (void)sliderChanged:(id)sender
{
	NSEvent *event = [NSApp currentEvent];
	DLSEffectSettings s = [self settingsFromControls];
	(void)sender;
	[self refreshValueLabels];
	CoreMIDISetDLSEffects(&s);
	if (event == nil || [event type] != NSEventTypeLeftMouseDragged)
		[self saveSettings];
}

- (void)reverbChanged:(id)sender
{
	DLSEffectSettings s = [self settingsFromControls];
	(void)sender;
	CoreMIDISetDLSEffects(&s);
	[self saveSettings];
}

- (void)bankChanged:(id)sender
{
	NSPopUpButton *popup = (NSPopUpButton *)sender;
	NSString *name = [[popup selectedItem] representedObject];
	const char *utf;
	int port = (int)[popup tag];

	if (name == nil)
		name = @"";
	utf = [name UTF8String];
	CoreMIDISetDLSSynthFontForPort(port, utf != NULL ? utf : "");
	[self saveSettings];
}

- (void)outputChanged:(id)sender
{
	NSString *uid = [[outputPopup selectedItem] representedObject];
	const char *utf;

	(void)sender;
	if (uid == nil)
		uid = @"";
	utf = [uid UTF8String];
	CoreMIDISetDLSOutputDevice(utf != NULL ? utf : "");
	[self saveSettings];
}

- (void)show
{
	if (window == nil)
		[self buildWindow];
	else {
		[self syncBankEnabled];
		[self reloadOutputDevices];
	}
	[window orderFront:nil];
}

- (void)windowWillClose:(NSNotification *)notification
{
	(void)notification;
	[self stopObservingPorts];
	[self stopObservingOutputDevices];
	[self saveSettings];
	if (sPanel == self) {
		sPanel = nil;
		[self autorelease];
	}
}

@end
