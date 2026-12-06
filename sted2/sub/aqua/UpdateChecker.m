/* Update check against GitHub Releases, started from the About panel.
   Public builds read /releases/latest without authentication.
   VERSION_CHECK_DEBUG is a local test switch: it reads /releases with a
   token from install/accs_token.txt (under SRCROOT_DIR) and uses the first
   draft release. The token is never logged or shown. */
/* Copyright 2026 Yoshinori Ogawa */

#import "UpdateChecker.h"

#define UPDATE_API_BASE @"https://api.github.com/repos/yosogawa/sted2aqua_rebuild"

#ifdef VERSION_CHECK_DEBUG
#ifndef SRCROOT_DIR
#error "VERSION_CHECK_DEBUG needs SRCROOT_DIR (Debug OTHER_CFLAGS in project.pbxproj)"
#endif
#endif

#pragma mark - Text helpers

static NSAttributedString *PlainAttributed(NSString *s)
{
	if (s == nil)
		s = @"";
	return [[[NSAttributedString alloc] initWithString:s] autorelease];
}

static NSString *TrimmedText(NSString *s)
{
	return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

/* s must not be nil. */
static NSString *ReplacePattern(NSString *s, NSString *pattern, NSString *replacement, NSRegularExpressionOptions options)
{
	NSRegularExpression *re;

	re = [NSRegularExpression regularExpressionWithPattern:pattern options:options error:NULL];
	if (re == nil)
		return s;
	return [re stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0, [s length]) withTemplate:replacement];
}

/* Converts a small HTML fragment from the release body to plain text.
   List items become "・" lines; other tags are removed. */
static NSString *PlainFromHTML(NSString *s)
{
	if (s == nil)
		return @"";
	s = ReplacePattern(s, @"<li[^>]*>", @"・", NSRegularExpressionCaseInsensitive);
	s = ReplacePattern(s, @"</li>", @"\n", NSRegularExpressionCaseInsensitive);
	s = ReplacePattern(s, @"<br[[:space:]]*/?>", @"\n", NSRegularExpressionCaseInsensitive);
	s = ReplacePattern(s, @"<[^>]+>", @"", 0);
	s = ReplacePattern(s, @"\n\\s*\n", @"\n", 0);	/* one line per item */
	s = [s stringByReplacingOccurrencesOfString:@"&nbsp;" withString:@" "];
	s = [s stringByReplacingOccurrencesOfString:@"&lt;" withString:@"<"];
	s = [s stringByReplacingOccurrencesOfString:@"&gt;" withString:@">"];
	s = [s stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
	s = [s stringByReplacingOccurrencesOfString:@"&#39;" withString:@"'"];
	s = [s stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
	return TrimmedText(s);
}

static BOOL PreferJapanese(void)
{
	NSString *lang;

	lang = [[NSLocale preferredLanguages] firstObject];
	return [lang hasPrefix:@"ja"];
}

/* The release body has a common part and two <details> blocks, one per language
   (summary contains "日本語" or "English"). Shows the blocks for the current
   language, falling back to the other one. */
static NSString *ReleaseNotesText(NSString *body)
{
	static NSString *const kDetailsPattern = @"<details[^>]*>([\\s\\S]*?)</details>";
	NSRegularExpression *detailsRe;
	NSRegularExpression *summaryRe;
	NSArray *matches;
	NSString *jaBlock;
	NSString *enBlock;
	NSString *outside;
	NSString *selected;

	jaBlock = nil;
	enBlock = nil;
	detailsRe = [NSRegularExpression regularExpressionWithPattern:kDetailsPattern options:NSRegularExpressionCaseInsensitive error:NULL];
	summaryRe = [NSRegularExpression regularExpressionWithPattern:@"<summary[^>]*>([\\s\\S]*?)</summary>" options:NSRegularExpressionCaseInsensitive error:NULL];
	matches = [detailsRe matchesInString:body options:0 range:NSMakeRange(0, [body length])];

	for (NSTextCheckingResult *m in matches) {
		NSString *inner;
		NSString *summary;
		NSString *text;
		NSTextCheckingResult *sm;

		inner = [body substringWithRange:[m rangeAtIndex:1]];
		summary = @"";
		text = inner;
		sm = [summaryRe firstMatchInString:inner options:0 range:NSMakeRange(0, [inner length])];
		if (sm != nil) {
			summary = PlainFromHTML([inner substringWithRange:[sm rangeAtIndex:1]]);
			text = [inner stringByReplacingCharactersInRange:[sm range] withString:@""];
		}
		if ([summary rangeOfString:@"日本語"].location != NSNotFound) {
			if (jaBlock == nil)
				jaBlock = PlainFromHTML(text);
		} else if ([summary rangeOfString:@"English" options:NSCaseInsensitiveSearch].location != NSNotFound) {
			if (enBlock == nil)
				enBlock = PlainFromHTML(text);
		}
	}

	/* Text outside the language blocks, with the Markdown heading marks removed. */
	outside = ReplacePattern(body, kDetailsPattern, @"", NSRegularExpressionCaseInsensitive);
	outside = PlainFromHTML(outside);
	outside = ReplacePattern(outside, @"^#{1,6}[ \\t]*", @"", NSRegularExpressionAnchorsMatchLines);
	outside = ReplacePattern(outside, @"\\*\\*", @"", 0);
	outside = TrimmedText(outside);

	if (PreferJapanese())
		selected = (jaBlock != nil) ? jaBlock : enBlock;
	else
		selected = (enBlock != nil) ? enBlock : jaBlock;

	if ([selected length] == 0)
		return outside;
	if ([outside length] == 0)
		return selected;
	return [[outside stringByAppendingString:@"\n\n"] stringByAppendingString:selected];
}

#pragma mark - Version helpers

/* The first run of "digits(.digits)*" in s, split into components.
   "plus 0.1.0" and "plus-0.1.0" both give (0, 1, 0). */
static NSArray *VersionComponents(NSString *s)
{
	NSRegularExpression *re;
	NSTextCheckingResult *m;

	if (s == nil)
		return nil;
	re = [NSRegularExpression regularExpressionWithPattern:@"[0-9]+(?:\\.[0-9]+)*" options:0 error:NULL];
	m = [re firstMatchInString:s options:0 range:NSMakeRange(0, [s length])];
	if (m == nil)
		return nil;
	return [[s substringWithRange:[m range]] componentsSeparatedByString:@"."];
}

static NSComparisonResult CompareVersionComponents(NSArray *a, NSArray *b)
{
	NSUInteger i;
	NSUInteger n;

	n = ([a count] > [b count]) ? [a count] : [b count];
	for (i = 0; i < n; i++) {
		NSInteger x = (i < [a count]) ? [[a objectAtIndex:i] integerValue] : 0;
		NSInteger y = (i < [b count]) ? [[b objectAtIndex:i] integerValue] : 0;
		if (x < y)
			return NSOrderedAscending;
		if (x > y)
			return NSOrderedDescending;
	}
	return NSOrderedSame;
}

/* Browser download URL of the .dmg asset; falls back to the first asset,
   then to the release page. */
static NSString *DownloadURLString(NSDictionary *release)
{
	NSArray *assets;
	NSString *first;

	first = nil;
	assets = [release objectForKey:@"assets"];
	if ([assets isKindOfClass:[NSArray class]]) {
		for (id asset in assets) {
			NSString *url;
			NSString *name;

			if (![asset isKindOfClass:[NSDictionary class]])
				continue;
			url = [asset objectForKey:@"browser_download_url"];
			name = [asset objectForKey:@"name"];
			if (![url isKindOfClass:[NSString class]])
				continue;
			if (first == nil)
				first = url;
			if ([[name lowercaseString] hasSuffix:@".dmg"])
				return url;
		}
	}
	if (first != nil)
		return first;
	return [release objectForKey:@"html_url"];
}

#pragma mark - Test-only token (VERSION_CHECK_DEBUG)

#ifdef VERSION_CHECK_DEBUG
static NSString *TestToken(void)
{
	NSString *text;

	text = [NSString stringWithContentsOfFile:[NSString stringWithUTF8String:SRCROOT_DIR "/install/accs_token.txt"]
									 encoding:NSUTF8StringEncoding
										error:NULL];
	text = TrimmedText(text);
	return ([text length] > 0) ? text : nil;
}
#endif

#pragma mark - Result

/* Runs on the session's background queue. Builds the text for the About panel. */
static NSAttributedString *ResultForResponse(NSData *data, NSURLResponse *response, NSError *error)
{
	NSInteger status;
	id json;
	NSDictionary *release;
	NSString *tag;
	NSString *build;
	NSArray *latest;
	NSArray *current;
	NSMutableAttributedString *out;
	NSString *notes;
	NSString *link;

	if (error != nil || data == nil || ![response isKindOfClass:[NSHTTPURLResponse class]])
		return PlainAttributed(NSLocalizedString(@"Could not connect to the update server. Check your network connection.", @"Update check: network error"));

	status = [(NSHTTPURLResponse *)response statusCode];
	if (status == 404)
		return PlainAttributed(NSLocalizedString(@"No published release is available yet.", @"Update check: no release"));
	if (status != 200)
		return PlainAttributed([NSString stringWithFormat:NSLocalizedString(@"The update server returned an error (HTTP %ld).", @"Update check: HTTP error"), (long)status]);

	json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
	release = nil;
#ifdef VERSION_CHECK_DEBUG
	/* /releases lists drafts (with a token). Take the first draft. */
	if ([json isKindOfClass:[NSArray class]]) {
		for (id r in json) {
			if ([r isKindOfClass:[NSDictionary class]] && [[r objectForKey:@"draft"] boolValue]) {
				release = r;
				break;
			}
		}
	}
#else
	if ([json isKindOfClass:[NSDictionary class]])
		release = json;
#endif
	if (release == nil)
		return PlainAttributed(NSLocalizedString(@"No published release is available yet.", @"Update check: no release"));

	tag = [release objectForKey:@"tag_name"];
	build = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"];
	latest = VersionComponents(tag);
	current = VersionComponents(build);
	if (latest == nil || current == nil)
		return PlainAttributed(NSLocalizedString(@"Could not read the update information.", @"Update check: parse error"));

	if (CompareVersionComponents(current, latest) != NSOrderedAscending)
		return PlainAttributed(NSLocalizedString(@"You are using the latest version.", @"Update check: up to date"));

	out = [[[NSMutableAttributedString alloc] init] autorelease];
	[out appendAttributedString:PlainAttributed([[NSString stringWithFormat:NSLocalizedString(@"A newer version is available: %@", @"Update check: newer version"), tag] stringByAppendingString:@"\n\n"])];

	notes = ReleaseNotesText([release objectForKey:@"body"] ?: @"");
	if ([notes length] > 0)
		[out appendAttributedString:PlainAttributed([notes stringByAppendingString:@"\n\n"])];

	[out appendAttributedString:PlainAttributed([NSLocalizedString(@"Download:", @"Update check: download label") stringByAppendingString:@"\n"])];

	link = DownloadURLString(release);
	if ([link isKindOfClass:[NSString class]] && [NSURL URLWithString:link] != nil) {
		NSDictionary *attrs;
		NSAttributedString *linkText;

		attrs = [NSDictionary dictionaryWithObject:[NSURL URLWithString:link] forKey:NSLinkAttributeName];
		linkText = [[[NSAttributedString alloc] initWithString:link attributes:attrs] autorelease];
		[out appendAttributedString:linkText];
	}
	return out;
}

#pragma mark - UpdateChecker

@implementation UpdateChecker

+ (void)checkWithCompletion:(UpdateCheckCompletion)completion
{
	NSMutableURLRequest *request;
	NSString *urlString;
	NSURLSessionDataTask *task;

#ifdef VERSION_CHECK_DEBUG
	NSString *token;

	urlString = UPDATE_API_BASE @"/releases";
	token = TestToken();
	if (token == nil) {
		completion(PlainAttributed(@"Token file not found (VERSION_CHECK_DEBUG build)."));
		return;
	}
#else
	urlString = UPDATE_API_BASE @"/releases/latest";
#endif

	request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
	[request setTimeoutInterval:15];
	[request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
	[request setValue:@"2022-11-28" forHTTPHeaderField:@"X-GitHub-Api-Version"];
#ifdef VERSION_CHECK_DEBUG
	[request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
#endif

	task = [[NSURLSession sharedSession] dataTaskWithRequest:request
										   completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		@autoreleasepool {
			NSAttributedString *result = [ResultForResponse(data, response, error) retain];

			dispatch_async(dispatch_get_main_queue(), ^{
				completion(result);
				[result release];
			});
		}
	}];
	[task resume];
}

@end
