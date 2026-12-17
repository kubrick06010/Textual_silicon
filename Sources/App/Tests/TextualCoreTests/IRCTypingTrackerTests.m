@import XCTest;

#import "IRCChannelConfig.h"
#import "IRCTypingTracker.h"

@interface IRCTypingTrackerTests : XCTestCase
@end

@implementation IRCTypingTrackerTests

- (void)testParsesStandardIRCv3TypingTagValues
{
	XCTAssertEqual([IRCTypingTracker typingStateFromTagValue:@"active"], IRCTypingStateActive);
	XCTAssertEqual([IRCTypingTracker typingStateFromTagValue:@"paused"], IRCTypingStatePaused);
	XCTAssertEqual([IRCTypingTracker typingStateFromTagValue:@"done"], IRCTypingStateDone);
	XCTAssertEqual([IRCTypingTracker typingStateFromTagValue:@"unknown"], IRCTypingStateNone);
	XCTAssertEqual([IRCTypingTracker typingStateFromTagValue:@""], IRCTypingStateNone);
	XCTAssertEqual([IRCTypingTracker typingStateFromTagValue:nil], IRCTypingStateNone);
}

- (void)testFormatsTagMessageCommandsSafely
{
	XCTAssertEqualObjects([IRCTypingTracker formattedTagMessageCommandForState:IRCTypingStateActive target:@"#textual"],
						  @"@+typing=active TAGMSG #textual");
	XCTAssertEqualObjects([IRCTypingTracker formattedTagMessageCommandForState:IRCTypingStateDone target:@"alice"],
						  @"@+typing=done TAGMSG alice");
	XCTAssertNil([IRCTypingTracker formattedTagMessageCommandForState:IRCTypingStateNone target:@"#textual"]);
	XCTAssertNil([IRCTypingTracker formattedTagMessageCommandForState:IRCTypingStateActive target:@"#bad target"]);
	XCTAssertNil([IRCTypingTracker formattedTagMessageCommandForState:IRCTypingStateActive target:@""]);
}

/* Regression: the input field hands user text to the /typing slash-command check
 as an NSAttributedString. That check runs NSString-only selectors, so an
 NSAttributedString used to raise and silently abort every send and command.
 plainInputStringForSlashCommand: must coerce any input to a real NSString. */
- (void)testPlainInputStringForSlashCommandCoercesInputSafely
{
	NSAttributedString *attributed = [[NSAttributedString alloc] initWithString:@"/typing send on"];
	NSString *fromAttributed = [IRCTypingTracker plainInputStringForSlashCommand:attributed];

	XCTAssertEqualObjects(fromAttributed, @"/typing send on");
	XCTAssertTrue([fromAttributed isKindOfClass:[NSString class]]);
	XCTAssertFalse([fromAttributed isKindOfClass:[NSAttributedString class]]);
	/* The exact selector that used to raise on an NSAttributedString. */
	XCTAssertNoThrow([fromAttributed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]);

	XCTAssertEqualObjects([IRCTypingTracker plainInputStringForSlashCommand:@"hola `foo`"], @"hola `foo`");
	XCTAssertEqualObjects([IRCTypingTracker plainInputStringForSlashCommand:nil], @"");
	XCTAssertEqualObjects([IRCTypingTracker plainInputStringForSlashCommand:(id)@42], @"");
}

- (void)testIncomingActiveAndPausedExpiryTimeouts
{
	IRCTypingTracker *tracker = [IRCTypingTracker new];

	XCTAssertTrue([tracker recordIncomingState:IRCTypingStateActive
									fromSender:@"alice"
									 forTarget:@"#textual"
								 localNickname:@"me"
							   channelDisabled:NO
										atTime:100.0]);

	XCTAssertTrue([tracker recordIncomingState:IRCTypingStatePaused
									fromSender:@"bob"
									 forTarget:@"#textual"
								 localNickname:@"me"
							   channelDisabled:NO
										atTime:100.0]);

	XCTAssertEqualObjects([tracker activeSendersForTarget:@"#textual" atTime:105.9], (@[@"alice", @"bob"]));
	XCTAssertEqualObjects([tracker activeSendersForTarget:@"#textual" atTime:106.0], (@[@"bob"]));
	XCTAssertEqualObjects([tracker activeSendersForTarget:@"#textual" atTime:129.9], (@[@"bob"]));
	XCTAssertEqualObjects([tracker activeSendersForTarget:@"#textual" atTime:130.0], (@[]));
}

- (void)testIgnoresSelfEchoAndRespectsDoneAndDisconnect
{
	IRCTypingTracker *tracker = [IRCTypingTracker new];

	XCTAssertFalse([tracker recordIncomingState:IRCTypingStateActive
									 fromSender:@"Me"
									  forTarget:@"#textual"
								  localNickname:@"me"
								channelDisabled:NO
										 atTime:10.0]);

	XCTAssertTrue([tracker recordIncomingState:IRCTypingStateActive
									fromSender:@"alice"
									 forTarget:@"#textual"
								 localNickname:@"me"
							   channelDisabled:NO
										atTime:10.0]);

	XCTAssertTrue([tracker recordIncomingState:IRCTypingStateDone
									fromSender:@"alice"
									 forTarget:@"#textual"
								 localNickname:@"me"
							   channelDisabled:NO
										atTime:11.0]);

	XCTAssertNil([tracker formattedIndicatorForTarget:@"#textual" atTime:11.0]);

	XCTAssertTrue([tracker recordIncomingState:IRCTypingStateActive
									fromSender:@"bob"
									 forTarget:@"#textual"
								 localNickname:@"me"
							   channelDisabled:NO
										atTime:12.0]);
	[tracker resetAll];
	XCTAssertNil([tracker formattedIndicatorForTarget:@"#textual" atTime:12.0]);
}

- (void)testClearsSenderOnPrivmsgPartAndQuit
{
	IRCTypingTracker *tracker = [IRCTypingTracker new];

	[tracker recordIncomingState:IRCTypingStateActive fromSender:@"alice" forTarget:@"#one" localNickname:@"me" channelDisabled:NO atTime:10.0];
	[tracker recordIncomingState:IRCTypingStateActive fromSender:@"alice" forTarget:@"#two" localNickname:@"me" channelDisabled:NO atTime:10.0];

	XCTAssertTrue([tracker clearSender:@"ALICE" forTarget:@"#ONE"]);
	XCTAssertEqualObjects([tracker activeSendersForTarget:@"#one" atTime:11.0], (@[]));
	XCTAssertEqualObjects([tracker activeSendersForTarget:@"#two" atTime:11.0], (@[@"alice"]));

	XCTAssertTrue([tracker clearSenderEverywhere:@"alice"]);
	XCTAssertEqualObjects([tracker activeSendersForTarget:@"#two" atTime:11.0], (@[]));
}

- (void)testChannelPrivacyOptOutSuppressesIncomingAndOutgoing
{
	IRCTypingTracker *tracker = [IRCTypingTracker new];

	[tracker recordIncomingState:IRCTypingStateActive fromSender:@"alice" forTarget:@"#private" localNickname:@"me" channelDisabled:NO atTime:10.0];
	XCTAssertEqualObjects([tracker activeSendersForTarget:@"#private" atTime:11.0], (@[@"alice"]));

	/* When channel privacy disables typing, incoming events clear and suppress indicator */
	XCTAssertTrue([tracker recordIncomingState:IRCTypingStateActive fromSender:@"bob" forTarget:@"#private" localNickname:@"me" channelDisabled:YES atTime:12.0]);
	XCTAssertEqualObjects([tracker activeSendersForTarget:@"#private" atTime:12.0], (@[]));

	/* Outgoing also stays suppressed on disabled channels */
	IRCTypingState outgoing = [tracker outgoingStateForInputText:@"hello"
														  target:@"#private"
												   globalConsent:YES
												 channelDisabled:YES
											  messageTagsEnabled:YES
													 isConnected:YES
														  atTime:12.0];
	XCTAssertEqual(outgoing, IRCTypingStateNone);
}

- (void)testOutgoingConsentCapabilityAndSlashCommandPrivacy
{
	IRCTypingTracker *tracker = [IRCTypingTracker new];

	/* Default consent OFF never emits */
	XCTAssertEqual([tracker outgoingStateForInputText:@"hello" target:@"#textual" globalConsent:NO channelDisabled:NO messageTagsEnabled:YES isConnected:YES atTime:1.0],
				   IRCTypingStateNone);

	/* Missing message-tags capability never emits */
	XCTAssertEqual([tracker outgoingStateForInputText:@"hello" target:@"#textual" globalConsent:YES channelDisabled:NO messageTagsEnabled:NO isConnected:YES atTime:1.0],
				   IRCTypingStateNone);

	/* Disconnected never emits */
	XCTAssertEqual([tracker outgoingStateForInputText:@"hello" target:@"#textual" globalConsent:YES channelDisabled:NO messageTagsEnabled:YES isConnected:NO atTime:1.0],
				   IRCTypingStateNone);

	/* Slash commands never leak typing state */
	XCTAssertEqual([tracker outgoingStateForInputText:@"/nickserv identify secret" target:@"#textual" globalConsent:YES channelDisabled:NO messageTagsEnabled:YES isConnected:YES atTime:1.0],
				   IRCTypingStateNone);
}

- (void)testOutgoingThrottleAndDoneLifecycle
{
	IRCTypingTracker *tracker = [IRCTypingTracker new];

	/* First eligible keystroke emits active */
	XCTAssertEqual([tracker outgoingStateForInputText:@"h" target:@"#textual" globalConsent:YES channelDisabled:NO messageTagsEnabled:YES isConnected:YES atTime:10.0],
				   IRCTypingStateActive);

	/* Within 3s throttle window, no duplicate active */
	XCTAssertEqual([tracker outgoingStateForInputText:@"he" target:@"#textual" globalConsent:YES channelDisabled:NO messageTagsEnabled:YES isConnected:YES atTime:12.5],
				   IRCTypingStateNone);

	/* After 3s, refreshes active */
	XCTAssertEqual([tracker outgoingStateForInputText:@"hel" target:@"#textual" globalConsent:YES channelDisabled:NO messageTagsEnabled:YES isConnected:YES atTime:13.0],
				   IRCTypingStateActive);

	/* Clearing input emits done once */
	XCTAssertEqual([tracker outgoingStateForInputText:@"" target:@"#textual" globalConsent:YES channelDisabled:NO messageTagsEnabled:YES isConnected:YES atTime:14.0],
				   IRCTypingStateDone);

	/* Clearing again does not emit spurious done */
	XCTAssertEqual([tracker outgoingStateOnClearOrSendForTarget:@"#textual" globalConsent:YES channelDisabled:NO messageTagsEnabled:YES isConnected:YES],
				   IRCTypingStateNone);
}

- (void)testFormatsIndicatorForZeroOneTwoAndManyUsers
{
	IRCTypingTracker *tracker = [IRCTypingTracker new];

	XCTAssertNil([tracker formattedIndicatorForTarget:@"#textual" atTime:10.0]);

	[tracker recordIncomingState:IRCTypingStateActive fromSender:@"alice" forTarget:@"#textual" localNickname:@"me" channelDisabled:NO atTime:10.0];
	XCTAssertEqualObjects([tracker formattedIndicatorForTarget:@"#textual" atTime:10.0], @"alice is typing…");

	[tracker recordIncomingState:IRCTypingStateActive fromSender:@"bob" forTarget:@"#textual" localNickname:@"me" channelDisabled:NO atTime:10.0];
	XCTAssertEqualObjects([tracker formattedIndicatorForTarget:@"#textual" atTime:10.0], @"alice and bob are typing…");

	[tracker recordIncomingState:IRCTypingStateActive fromSender:@"charlie" forTarget:@"#textual" localNickname:@"me" channelDisabled:NO atTime:10.0];
	XCTAssertEqualObjects([tracker formattedIndicatorForTarget:@"#textual" atTime:10.0], @"alice, bob, and 1 other are typing…");

	[tracker recordIncomingState:IRCTypingStateActive fromSender:@"dave" forTarget:@"#textual" localNickname:@"me" channelDisabled:NO atTime:10.0];
	XCTAssertEqualObjects([tracker formattedIndicatorForTarget:@"#textual" atTime:10.0], @"alice, bob, and 2 others are typing…");
}

#pragma mark - Per-channel settings

- (IRCChannelConfig *)channelConfigWithValues:(NSDictionary<NSString *, id> *)values
{
	NSMutableDictionary<NSString *, id> *dic = [@{@"channelName" : @"#textual", @"channelType" : @(IRCChannelTypeChannel)} mutableCopy];

	[dic addEntriesFromDictionary:values];

	return [[IRCChannelConfig alloc] initWithDictionary:dic];
}

- (void)testChannelTypingSettingsDefaultToShowingAndSending
{
	IRCChannelConfig *config = [self channelConfigWithValues:@{}];

	XCTAssertFalse(config.hideTypingIndicators);
	XCTAssertFalse(config.disableSendingTypingIndicators);
	XCTAssertFalse(config.disableTypingIndicators);
}

- (void)testLegacyChannelTypingSwitchMigratesToBothSettings
{
	IRCChannelConfig *config = [self channelConfigWithValues:@{@"disableTypingIndicators" : @(YES)}];

	XCTAssertTrue(config.hideTypingIndicators);
	XCTAssertTrue(config.disableSendingTypingIndicators);
	XCTAssertTrue(config.disableTypingIndicators);
}

- (void)testChannelTypingSettingsAreIndependentAndRoundTrip
{
	IRCChannelConfigMutable *config = [[self channelConfigWithValues:@{}] mutableCopy];

	config.hideTypingIndicators = YES;

	NSDictionary *saved = config.dictionaryValue;

	XCTAssertEqualObjects(saved[@"hideTypingIndicators"], @(YES));
	XCTAssertNil(saved[@"disableSendingTypingIndicators"]);
	XCTAssertNil(saved[@"disableTypingIndicators"]); /* An older version must not turn off sending */

	IRCChannelConfig *reloaded = [[IRCChannelConfig alloc] initWithDictionary:saved];

	XCTAssertTrue(reloaded.hideTypingIndicators);
	XCTAssertFalse(reloaded.disableSendingTypingIndicators);

	/* New keys win over the legacy one. */
	IRCChannelConfig *mixed = [self channelConfigWithValues:@{@"disableTypingIndicators" : @(YES), @"disableSendingTypingIndicators" : @(YES)}];

	XCTAssertFalse(mixed.hideTypingIndicators);
	XCTAssertTrue(mixed.disableSendingTypingIndicators);
}

- (void)testChannelTypingSettingsBothOnWriteLegacyKey
{
	IRCChannelConfigMutable *config = [[self channelConfigWithValues:@{}] mutableCopy];

	config.disableTypingIndicators = YES;

	XCTAssertTrue(config.hideTypingIndicators);
	XCTAssertTrue(config.disableSendingTypingIndicators);
	XCTAssertEqualObjects(config.dictionaryValue[@"disableTypingIndicators"], @(YES));
}

- (void)testChannelSettingSummaryInheritsGlobalAndOnlyOptsOut
{
	/* "Use default": the channel follows Preferences, whatever it says. */
	XCTAssertEqualObjects([IRCTypingTracker channelSettingSummaryWithGlobalEnabled:YES channelOverride:NO], @"Inherited: On");
	XCTAssertEqualObjects([IRCTypingTracker channelSettingSummaryWithGlobalEnabled:NO channelOverride:NO], @"Inherited: Off");

	/* "Never": off in this channel; it cannot turn on what Preferences turns off. */
	XCTAssertEqualObjects([IRCTypingTracker channelSettingSummaryWithGlobalEnabled:YES channelOverride:YES], @"Off in this channel");
	XCTAssertEqualObjects([IRCTypingTracker channelSettingSummaryWithGlobalEnabled:NO channelOverride:YES], @"Off in this channel");

	/* A new channel starts on "Use default" for both directions. */
	IRCChannelConfig *config = [self channelConfigWithValues:@{}];

	XCTAssertFalse(config.hideTypingIndicators);
	XCTAssertFalse(config.disableSendingTypingIndicators);
}

@end
