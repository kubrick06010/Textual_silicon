@import XCTest;

#import "IRCv3Core.h"
#import "IRCMessage.h"
#import "IRCMessageBatchPrivate.h"
#import "IRCSendingMessage.h"

@interface IRCv3CoreTests : XCTestCase
@end

@implementation IRCv3CoreTests

#pragma mark - Message Tags Escaping & Formatting

- (void)testMessageTagEscapingAndSinglePassUnescapingSpecVectors
{
	/* Standard escapes */
	XCTAssertEqualObjects(IRCv3EncodeMessageTagValue(@"hello world;a\\b\r\n"), @"hello\\sworld\\:a\\\\b\\r\\n");
	XCTAssertEqualObjects(IRCv3DecodeMessageTagValue(@"hello\\sworld\\:a\\\\b\\r\\n"), @"hello world;a\\b\r\n");

	/* Regression: double-unescaping \\s must decode to literal \s, NOT a space */
	XCTAssertEqualObjects(IRCv3DecodeMessageTagValue(@"\\\\s"), @"\\s");
	XCTAssertEqualObjects(IRCv3DecodeMessageTagValue(@"\\\\\\\\"), @"\\\\");

	/* Regression: trailing escaped backslash \\ must preserve a single backslash */
	XCTAssertEqualObjects(IRCv3DecodeMessageTagValue(@"trail\\\\"), @"trail\\");

	/* Spec: lone trailing backslash MUST be dropped */
	XCTAssertEqualObjects(IRCv3DecodeMessageTagValue(@"trail\\"), @"trail");
	XCTAssertEqualObjects(IRCv3DecodeMessageTagValue(@"\\"), @"");

	/* Spec: unknown escape sequence drops the backslash */
	XCTAssertEqualObjects(IRCv3DecodeMessageTagValue(@"\\x\\y\\1"), @"xy1");

	/* Unicode / surrogate pairs round-trip cleanly (for +react emojis) */
	NSString *emojiValue = @"👍 café; test";
	XCTAssertEqualObjects(IRCv3DecodeMessageTagValue(IRCv3EncodeMessageTagValue(emojiValue)), emojiValue);
}

- (void)testMessageTagKeyValidationAndSerialization
{
	XCTAssertTrue(IRCv3IsValidMessageTagKey(@"msgid"));
	XCTAssertTrue(IRCv3IsValidMessageTagKey(@"label"));
	XCTAssertTrue(IRCv3IsValidMessageTagKey(@"+typing"));
	XCTAssertTrue(IRCv3IsValidMessageTagKey(@"+draft/react"));
	XCTAssertTrue(IRCv3IsValidMessageTagKey(@"example.com/custom-tag"));

	XCTAssertFalse(IRCv3IsValidMessageTagKey(@""));
	XCTAssertFalse(IRCv3IsValidMessageTagKey(@"+"));
	XCTAssertFalse(IRCv3IsValidMessageTagKey(@"/key"));
	XCTAssertFalse(IRCv3IsValidMessageTagKey(@"vendor/"));
	XCTAssertFalse(IRCv3IsValidMessageTagKey(@"bad key"));
	XCTAssertFalse(IRCv3IsValidMessageTagKey(@"bad;key"));
	XCTAssertFalse(IRCv3IsValidMessageTagKey(@"bad=key"));

	NSString *formatted = IRCv3FormatMessageTags(@{
		@"label": @"ts1",
		@"+reply": @"abc;123",
		@"flag": @"",
		@"bad key": @"ignored",
	});
	XCTAssertEqualObjects(formatted, @"@+reply=abc\\:123;flag;label=ts1");

	/* Prepending merges cleanly onto lines with or without existing tags */
	XCTAssertEqualObjects(IRCv3PrependMessageTagsToLine(@{@"label": @"ts1"}, @"CHATHISTORY LATEST #textual * 50"),
						  @"@label=ts1 CHATHISTORY LATEST #textual * 50");
	XCTAssertEqualObjects(IRCv3PrependMessageTagsToLine(@{@"label": @"ts2"}, @"@+typing=active TAGMSG #textual"),
						  @"@label=ts2;+typing=active TAGMSG #textual");
	/* Rejects CRLF injection */
	XCTAssertNil(IRCv3PrependMessageTagsToLine(@{@"label": @"ts3"}, @"PRIVMSG #a :hi\r\nQUIT"));
	XCTAssertNil(IRCv3PrependMessageTagsToLine(@{@"label": @"ts3"}, @""));

	/* IRCSendingMessage tag overload */
	NSString *sent = [IRCSendingMessage stringWithCommand:@"TAGMSG"
												arguments:@[@"#textual"]
											  messageTags:@{@"+typing": @"active"}];
	XCTAssertEqualObjects(sent, @"@+typing=active TAGMSG #textual");
}

#pragma mark - CAP 302 Negotiation

- (void)testCapabilityTokenSplitsOnFirstEqualsAndPreservesModifiers
{
	IRCv3CapabilityToken *sts = [IRCv3CapabilityToken tokenFromRawString:@"sts=port=6697,duration=2592000"];
	XCTAssertNotNil(sts);
	XCTAssertEqualObjects(sts.name, @"sts");
	XCTAssertEqualObjects(sts.value, @"port=6697,duration=2592000");
	XCTAssertFalse(sts.isDisable);

	IRCv3CapabilityToken *sasl = [IRCv3CapabilityToken tokenFromRawString:@"sasl=PLAIN,EXTERNAL,SCRAM-SHA-256"];
	XCTAssertNotNil(sasl);
	XCTAssertEqualObjects(sasl.name, @"sasl");
	XCTAssertEqualObjects(sasl.commaSeparatedOptions, (@[@"PLAIN", @"EXTERNAL", @"SCRAM-SHA-256"]));

	IRCv3CapabilityToken *disabled = [IRCv3CapabilityToken tokenFromRawString:@"-away-notify"];
	XCTAssertNotNil(disabled);
	XCTAssertEqualObjects(disabled.name, @"away-notify");
	XCTAssertTrue(disabled.isDisable);
	XCTAssertNil(disabled.value);

	IRCv3CapabilityToken *sticky = [IRCv3CapabilityToken tokenFromRawString:@"=multi-prefix"];
	XCTAssertNotNil(sticky);
	XCTAssertEqualObjects(sticky.name, @"multi-prefix");
	XCTAssertTrue(sticky.isSticky);
	XCTAssertNil(sticky.value);

	XCTAssertNil([IRCv3CapabilityToken tokenFromRawString:@""]);
	XCTAssertNil([IRCv3CapabilityToken tokenFromRawString:@"-"]);
	XCTAssertNil([IRCv3CapabilityToken tokenFromRawString:@"="]);
}

- (void)testMultilineCapLSWaitsForFinalLineBeforeReqOrEnd
{
	IRCv3CapabilityNegotiator *negotiator = [IRCv3CapabilityNegotiator new];

	/* Line 1 of multiline CAP * LS * :... */
	IRCv3CapEvent *ls1 = [IRCv3CapEvent eventWithParameters:@[@"*", @"LS", @"*", @"multi-prefix sasl=PLAIN,EXTERNAL sts=port=6697,duration=600"]];
	XCTAssertNotNil(ls1);
	XCTAssertEqual(ls1.subcommand, IRCv3CapSubcommandLS);
	XCTAssertTrue(ls1.isMultilineContinuation);
	XCTAssertEqual(ls1.tokens.count, 3U);

	[negotiator beginLSResponseMultiline:ls1.isMultilineContinuation];
	for (IRCv3CapabilityToken *token in ls1.tokens) {
		[negotiator recordAdvertisedToken:token];
	}
	[negotiator enqueueRequestForCapabilityNamed:@"multi-prefix"];

	/* Must NOT dequeue REQ or send CAP END while awaiting final LS line */
	XCTAssertTrue(negotiator.isAwaitingLSFinalLine);
	XCTAssertNil([negotiator dequeueNextCapabilityToRequest]);
	XCTAssertFalse([negotiator shouldSendCapEnd]);

	/* Line 2 (final) of CAP * LS :... */
	IRCv3CapEvent *ls2 = [IRCv3CapEvent eventWithParameters:@[@"*", @"LS", @"labeled-response standard-replies draft/chathistory"]];
	XCTAssertNotNil(ls2);
	XCTAssertEqual(ls2.subcommand, IRCv3CapSubcommandLS);
	XCTAssertFalse(ls2.isMultilineContinuation);

	[negotiator beginLSResponseMultiline:ls2.isMultilineContinuation];
	for (IRCv3CapabilityToken *token in ls2.tokens) {
		[negotiator recordAdvertisedToken:token];
	}
	[negotiator enqueueRequestForCapabilityNamed:@"labeled-response"];
	[negotiator enqueueRequestForCapabilityNamed:@"standard-replies"];

	/* Advertised values stored cleanly across multiline LS */
	XCTAssertTrue([negotiator isCapabilityAdvertised:@"draft/chathistory"]);
	XCTAssertNil([negotiator valueForAdvertisedCapability:@"draft/chathistory"]);
	XCTAssertEqualObjects([negotiator valueForAdvertisedCapability:@"sts"], @"port=6697,duration=600");
	XCTAssertEqualObjects([negotiator valueForAdvertisedCapability:@"sasl"], @"PLAIN,EXTERNAL");

	/* Now REQs dequeue in order; CAP END only after queue empties */
	XCTAssertEqualObjects([negotiator dequeueNextCapabilityToRequest], @"multi-prefix");
	XCTAssertFalse([negotiator shouldSendCapEnd]);
	XCTAssertEqualObjects([negotiator dequeueNextCapabilityToRequest], @"labeled-response");
	XCTAssertEqualObjects([negotiator dequeueNextCapabilityToRequest], @"standard-replies");
	XCTAssertNil([negotiator dequeueNextCapabilityToRequest]);
	XCTAssertTrue([negotiator shouldSendCapEnd]);

	[negotiator markRegistrationCompleted];
	XCTAssertFalse([negotiator shouldSendCapEnd]);
}

- (void)testPostRegistrationCapNewAndDelNeverEmitCapEnd
{
	IRCv3CapabilityNegotiator *negotiator = [IRCv3CapabilityNegotiator new];
	[negotiator markRegistrationCompleted];

	/* CAP NEW post-registration queues new cap and dequeues REQ, never CAP END */
	IRCv3CapEvent *newEvent = [IRCv3CapEvent eventWithParameters:@[@"nick", @"NEW", @"away-notify draft/read-marker"]];
	XCTAssertEqual(newEvent.subcommand, IRCv3CapSubcommandNEW);

	for (IRCv3CapabilityToken *token in newEvent.tokens) {
		[negotiator recordAdvertisedToken:token];
	}
	[negotiator enqueueRequestForCapabilityNamed:@"away-notify"];

	XCTAssertEqualObjects([negotiator dequeueNextCapabilityToRequest], @"away-notify");
	XCTAssertNil([negotiator dequeueNextCapabilityToRequest]);
	XCTAssertFalse([negotiator shouldSendCapEnd]);

	/* CAP DEL removes advertised cap and never emits CAP END */
	IRCv3CapEvent *delEvent = [IRCv3CapEvent eventWithParameters:@[@"nick", @"DEL", @"away-notify"]];
	XCTAssertEqual(delEvent.subcommand, IRCv3CapSubcommandDEL);

	for (IRCv3CapabilityToken *token in delEvent.tokens) {
		[negotiator removeAdvertisedCapabilityNamed:token.name];
	}
	XCTAssertFalse([negotiator isCapabilityAdvertised:@"away-notify"]);
	XCTAssertFalse([negotiator shouldSendCapEnd]);
}

- (void)testPauseAndResumeProtectSASLNegotiation
{
	IRCv3CapabilityNegotiator *negotiator = [IRCv3CapabilityNegotiator new];
	[negotiator beginLSResponseMultiline:NO];
	[negotiator enqueueRequestForCapabilityNamed:@"sasl"];
	[negotiator enqueueRequestForCapabilityNamed:@"server-time"];

	XCTAssertEqualObjects([negotiator dequeueNextCapabilityToRequest], @"sasl");
	[negotiator pause];

	XCTAssertNil([negotiator dequeueNextCapabilityToRequest]);
	XCTAssertFalse([negotiator shouldSendCapEnd]);

	[negotiator resume];
	XCTAssertEqualObjects([negotiator dequeueNextCapabilityToRequest], @"server-time");
	XCTAssertTrue([negotiator shouldSendCapEnd]);
}

#pragma mark - Standard Replies

- (void)testParsesAndFormatsStandardReplies
{
	IRCv3StandardReply *failWithContext = [IRCv3StandardReply replyWithCommand:@"FAIL"
																	parameters:@[@"CHATHISTORY", @"INVALID_PARAMS", @"#textual", @"Invalid timestamp format"]];
	XCTAssertNotNil(failWithContext);
	XCTAssertEqual(failWithContext.type, IRCv3StandardReplyTypeFail);
	XCTAssertEqualObjects(failWithContext.command, @"CHATHISTORY");
	XCTAssertEqualObjects(failWithContext.code, @"INVALID_PARAMS");
	XCTAssertEqualObjects(failWithContext.context, (@[@"#textual"]));
	XCTAssertEqualObjects(failWithContext.descriptionText, @"Invalid timestamp format");
	XCTAssertEqualObjects([failWithContext formattedDisplayString],
						  @"[FAIL CHATHISTORY/INVALID_PARAMS (#textual)] Invalid timestamp format");

	IRCv3StandardReply *wildcardNote = [IRCv3StandardReply replyWithCommand:@"NOTE"
																 parameters:@[@"*", @"MOTD_UPDATED", @"Server MOTD has been updated"]];
	XCTAssertNotNil(wildcardNote);
	XCTAssertEqual(wildcardNote.type, IRCv3StandardReplyTypeNote);
	XCTAssertEqualObjects(wildcardNote.context, @[]);
	XCTAssertEqualObjects([wildcardNote formattedDisplayString],
						  @"[NOTE MOTD_UPDATED] Server MOTD has been updated");

	IRCv3StandardReply *warnMultiContext = [IRCv3StandardReply replyWithCommand:@"WARN"
																	 parameters:@[@"MARKREAD", @"INVALID_TIMESTAMP", @"#irc", @"2026-99-99", @"Ignored"]];
	XCTAssertNotNil(warnMultiContext);
	XCTAssertEqual(warnMultiContext.type, IRCv3StandardReplyTypeWarn);
	XCTAssertEqualObjects(warnMultiContext.context, (@[@"#irc", @"2026-99-99"]));
	XCTAssertEqualObjects([warnMultiContext formattedDisplayString],
						  @"[WARN MARKREAD/INVALID_TIMESTAMP (#irc 2026-99-99)] Ignored");

	/* Malformed replies rejected safely */
	XCTAssertNil(([IRCv3StandardReply replyWithCommand:@"FAIL" parameters:@[@"ONLY_TWO", @"PARAMS"]]));
	XCTAssertNil(([IRCv3StandardReply replyWithCommand:@"PRIVMSG" parameters:@[@"#chan", @"CODE", @"desc"]]));
}

#pragma mark - Labeled Response Tracker

- (void)testLabeledResponseHandlesSingleBatchAckTimeoutAndCancel
{
	IRCv3LabeledResponseTracker *tracker = [IRCv3LabeledResponseTracker new];

	/* 1. Single message consumed */
	__block IRCv3LabeledResponse *singleResult = nil;
	NSString *label1 = [tracker registerRequestForCommand:@"MARKREAD" timeout:10.0 atTime:100.0 completion:^BOOL(IRCv3LabeledResponse *response) {
		singleResult = response;
		return YES;
	}];
	XCTAssertTrue(label1.length > 0 && label1.length <= 64);
	XCTAssertTrue([tracker hasPendingRequestForLabel:label1]);
	XCTAssertTrue([tracker completeLabel:label1 withSingleMessage:@"msg1"]);
	XCTAssertFalse([tracker hasPendingRequestForLabel:label1]);
	XCTAssertEqual(singleResult.kind, IRCv3LabeledResponseKindSingleMessage);
	XCTAssertEqualObjects(singleResult.messages, (@[@"msg1"]));

	/* 2. Batch response non-consuming */
	__block IRCv3LabeledResponse *batchResult = nil;
	NSString *label2 = [tracker registerRequestForCommand:@"WHOIS" timeout:10.0 atTime:100.0 completion:^BOOL(IRCv3LabeledResponse *response) {
		batchResult = response;
		return NO;
	}];
	XCTAssertFalse(([tracker completeLabel:label2 withBatchMessages:@[@"311", @"318"]]));
	XCTAssertEqual(batchResult.kind, IRCv3LabeledResponseKindBatch);
	XCTAssertEqualObjects(batchResult.messages, (@[@"311", @"318"]));

	/* 3. ACK response (empty response) */
	__block IRCv3LabeledResponse *ackResult = nil;
	NSString *label3 = [tracker registerRequestForCommand:@"PING" timeout:10.0 atTime:100.0 completion:^BOOL(IRCv3LabeledResponse *response) {
		ackResult = response;
		return YES;
	}];
	XCTAssertTrue([tracker completeLabelWithAck:label3]);
	XCTAssertEqual(ackResult.kind, IRCv3LabeledResponseKindAck);
	XCTAssertEqual(ackResult.messages.count, 0U);
	XCTAssertFalse([tracker completeLabelWithAck:label3]);

	/* 4. Timeout expiration */
	__block IRCv3LabeledResponse *timedOutResult = nil;
	NSString *label4 = [tracker registerRequestForCommand:@"CHATHISTORY" timeout:5.0 atTime:200.0 completion:^BOOL(IRCv3LabeledResponse *response) {
		timedOutResult = response;
		return YES;
	}];
	XCTAssertEqual([tracker expirePendingRequestsAtTime:204.9], 0U);
	XCTAssertTrue([tracker hasPendingRequestForLabel:label4]);
	XCTAssertEqual([tracker expirePendingRequestsAtTime:205.0], 1U);
	XCTAssertEqual(timedOutResult.kind, IRCv3LabeledResponseKindTimedOut);

	/* 5. Disconnect cancellation */
	__block IRCv3LabeledResponse *cancelledResult = nil;
	(void)[tracker registerRequestForCommand:@"CHATHISTORY" timeout:30.0 atTime:300.0 completion:^BOOL(IRCv3LabeledResponse *response) {
		cancelledResult = response;
		return YES;
	}];
	[tracker cancelAllPendingRequests];
	XCTAssertEqual(tracker.pendingRequestCount, 0U);
	XCTAssertEqual(cancelledResult.kind, IRCv3LabeledResponseKindCancelled);
}

#pragma mark - Message ID Deduplication

- (void)testMessageDeduplicatorPerTargetIsolationAndBoundedEviction
{
	IRCv3MessageDeduplicator *dedup = [[IRCv3MessageDeduplicator alloc] initWithCapacityPerTarget:3];

	/* Nil / empty msgids are always accepted */
	XCTAssertTrue([dedup recordMessageIdentifier:nil forTarget:@"#textual"]);
	XCTAssertTrue([dedup recordMessageIdentifier:@"" forTarget:@"#textual"]);

	/* First occurrence accepted; duplicate rejected (target case-insensitive, msgid case-sensitive) */
	XCTAssertTrue([dedup recordMessageIdentifier:@"Msg1" forTarget:@"#Textual"]);
	XCTAssertFalse([dedup recordMessageIdentifier:@"Msg1" forTarget:@"#textual"]);
	XCTAssertTrue([dedup recordMessageIdentifier:@"msg1" forTarget:@"#textual"]);

	/* Same msgid on a different target is independent */
	XCTAssertTrue([dedup recordMessageIdentifier:@"Msg1" forTarget:@"#other"]);

	/* Eviction after exceeding capacity (3): currently #textual has [Msg1, msg1] */
	XCTAssertTrue([dedup recordMessageIdentifier:@"Msg3" forTarget:@"#textual"]);
	XCTAssertTrue([dedup recordMessageIdentifier:@"Msg4" forTarget:@"#textual"]);
	/* Msg1 evicted, msg1/Msg3/Msg4 retained */
	XCTAssertFalse([dedup hasRecordedMessageIdentifier:@"Msg1" forTarget:@"#textual"]);
	XCTAssertTrue([dedup hasRecordedMessageIdentifier:@"Msg4" forTarget:@"#textual"]);

	/* Clear target resets only that target */
	[dedup clearTarget:@"#textual"];
	XCTAssertFalse([dedup hasRecordedMessageIdentifier:@"Msg4" forTarget:@"#textual"]);
	XCTAssertTrue([dedup hasRecordedMessageIdentifier:@"Msg1" forTarget:@"#other"]);
}

#pragma mark - Batch Container Detach & Metadata

- (void)testBatchContainerDetachPreservesChildEntriesInsideParent
{
	IRCMessageBatchMessageContainer *container = [IRCMessageBatchMessageContainer new];

	IRCMessageBatchMessage *outer = [IRCMessageBatchMessage new];
	outer.batchToken = @"outer1";
	outer.batchType = @"labeled-response";
	outer.batchTags = @{@"label": @"ts7"};
	outer.batchIsOpen = YES;
	[container queueEntry:outer];

	IRCMessageBatchMessage *inner = [IRCMessageBatchMessage new];
	inner.batchToken = @"inner1";
	inner.batchType = @"chathistory";
	inner.batchParameters = @[@"#textual"];
	inner.parentBatchMessage = outer;
	inner.batchIsOpen = YES;
	[outer queueEntry:inner];
	[container queueEntry:inner];

	IRCMessage *msg = [[IRCMessage alloc] initWithLine:@"@batch=inner1;msgid=m99 :alice!u@h PRIVMSG #textual :hello"];
	XCTAssertNotNil(msg);
	XCTAssertEqualObjects(msg.messageIdentifier, @"m99");
	[inner queueEntry:msg];

	/* Closing child detaches token from active lookup while preserving child entries in outer */
	inner.batchIsOpen = NO;
	[container detachEntryWithBatchToken:@"inner1"];

	XCTAssertNil([container queuedEntryWithBatchToken:@"inner1"]);
	XCTAssertEqualObjects(outer.batchLabel, @"ts7");
	XCTAssertEqual(outer.queuedEntries.count, 1U);
	XCTAssertEqual(inner.queuedEntries.count, 1U);
	XCTAssertEqualObjects(inner.batchParameters, (@[@"#textual"]));
}

#pragma mark - User Identity & Metadata (Block 2)

- (void)testAccountNormalizationAndMessageAccountAndBotTags
{
	XCTAssertEqualObjects(IRCv3NormalizeAccountName(@"alice"), @"alice");
	XCTAssertNil(IRCv3NormalizeAccountName(@"*"));
	XCTAssertNil(IRCv3NormalizeAccountName(@""));
	XCTAssertNil(IRCv3NormalizeAccountName(nil));

	IRCMessage *botMsg = [[IRCMessage alloc] initWithLine:@"@account=buildbot;bot;msgid=b1 :ci!bot@example.net PRIVMSG #dev :build green"];
	XCTAssertNotNil(botMsg);
	XCTAssertEqualObjects(botMsg.senderAccountName, @"buildbot");
	XCTAssertTrue(botMsg.senderIsBot);

	IRCMessage *draftBotMsg = [[IRCMessage alloc] initWithLine:@"@draft/bot :ci2!bot@example.net PRIVMSG #dev :ok"];
	XCTAssertNotNil(draftBotMsg);
	XCTAssertNil(draftBotMsg.senderAccountName);
	XCTAssertTrue(draftBotMsg.senderIsBot);

	IRCMessage *unauthMsg = [[IRCMessage alloc] initWithLine:@"@account=* :guest!u@h PRIVMSG #dev :hello"];
	XCTAssertNotNil(unauthMsg);
	XCTAssertNil(unauthMsg.senderAccountName);
	XCTAssertFalse(unauthMsg.senderIsBot);
}

- (void)testExtendedJoinParsingClassicLoggedInAndLoggedOut
{
	IRCv3ExtendedJoinInfo *classic = [IRCv3ExtendedJoinInfo infoWithJoinParameters:@[@"#textual"]];
	XCTAssertNotNil(classic);
	XCTAssertEqualObjects(classic.channelName, @"#textual");
	XCTAssertFalse(classic.hasExtendedInfo);
	XCTAssertNil(classic.accountName);
	XCTAssertNil(classic.realName);

	IRCv3ExtendedJoinInfo *loggedIn = [IRCv3ExtendedJoinInfo infoWithJoinParameters:@[@"#textual", @"alice", @"Alice Example"]];
	XCTAssertNotNil(loggedIn);
	XCTAssertTrue(loggedIn.hasExtendedInfo);
	XCTAssertEqualObjects(loggedIn.channelName, @"#textual");
	XCTAssertEqualObjects(loggedIn.accountName, @"alice");
	XCTAssertEqualObjects(loggedIn.realName, @"Alice Example");

	IRCv3ExtendedJoinInfo *loggedOut = [IRCv3ExtendedJoinInfo infoWithJoinParameters:@[@"#textual", @"*", @"Guest User"]];
	XCTAssertNotNil(loggedOut);
	XCTAssertTrue(loggedOut.hasExtendedInfo);
	XCTAssertNil(loggedOut.accountName);
	XCTAssertEqualObjects(loggedOut.realName, @"Guest User");

	XCTAssertNil([IRCv3ExtendedJoinInfo infoWithJoinParameters:@[]]);
	XCTAssertNil([IRCv3ExtendedJoinInfo infoWithJoinParameters:@[@""]]);
}

- (void)testBotWhoFlagDetectionAndThirdPartyInviteFormatting
{
	/* Case-sensitive bot mode symbol matching in RPL_WHOREPLY flags */
	XCTAssertTrue(IRCv3WhoFlagsContainBotMode(@"H*B@", @"B"));
	XCTAssertTrue(IRCv3WhoFlagsContainBotMode(@"GB", @"B"));
	XCTAssertFalse(IRCv3WhoFlagsContainBotMode(@"H*b@", @"B"));
	XCTAssertFalse(IRCv3WhoFlagsContainBotMode(@"H@", @"B"));
	XCTAssertFalse(IRCv3WhoFlagsContainBotMode(@"HB", nil));
	XCTAssertFalse(IRCv3WhoFlagsContainBotMode(@"HB", @"BB"));

	/* invite-notify third-party formatting */
	XCTAssertEqualObjects(IRCv3FormatThirdPartyInviteMessage(@"alice", @"bob", @"#textual"),
						  @"alice invited bob into #textual");
	XCTAssertNil(IRCv3FormatThirdPartyInviteMessage(@"", @"bob", @"#textual"));
	XCTAssertNil(IRCv3FormatThirdPartyInviteMessage(@"alice", @"", @"#textual"));
	XCTAssertNil(IRCv3FormatThirdPartyInviteMessage(@"alice", @"bob", @""));
}

#pragma mark - ISO-8601 Timestamps, Chat History & Read Marker (Block 3)

- (void)testISOTimestampFormattingParsingAndValidation
{
	NSDate *parsed = IRCv3ParseISOTimestamp(@"2026-12-14T03:45:12.345Z");
	XCTAssertNotNil(parsed);
	XCTAssertEqualObjects(IRCv3FormatISOTimestamp(parsed), @"2026-12-14T03:45:12.345Z");

	/* Also accepts whole-second UTC ISO-8601 */
	NSDate *wholeSec = IRCv3ParseISOTimestamp(@"2026-12-14T03:45:12Z");
	XCTAssertNotNil(wholeSec);
	XCTAssertEqualObjects(IRCv3FormatISOTimestamp(wholeSec), @"2026-12-14T03:45:12.000Z");

	/* 999.9ms rounds cleanly into next second, never .1000Z */
	NSDate *carryDate = [NSDate dateWithTimeIntervalSince1970:(wholeSec.timeIntervalSince1970 + 0.9999)];
	XCTAssertEqualObjects(IRCv3FormatISOTimestamp(carryDate), @"2026-12-14T03:45:13.000Z");

	/* Rejects malformed or impossible calendar dates */
	XCTAssertNil(IRCv3ParseISOTimestamp(@"2026-02-30T12:00:00.000Z"));
	XCTAssertNil(IRCv3ParseISOTimestamp(@"2026-13-01T00:00:00Z"));
	XCTAssertNil(IRCv3ParseISOTimestamp(@"not-a-timestamp"));
	XCTAssertNil(IRCv3ParseISOTimestamp(nil));
}

- (void)testChatHistoryRequestBuildingClampingAndSlashCommandParsing
{
	XCTAssertEqual(IRCv3ClampChatHistoryLimit(0, 0), 50U);
	XCTAssertEqual(IRCv3ClampChatHistoryLimit(100, 50), 50U);
	XCTAssertEqual(IRCv3ClampChatHistoryLimit(25, 100), 25U);
	XCTAssertEqual(IRCv3ClampChatHistoryLimit(200, 0), 200U);

	NSDate *refDate = IRCv3ParseISOTimestamp(@"2026-12-14T01:00:00.000Z");
	XCTAssertEqualObjects(IRCv3ChatHistoryReferenceString(@"m42", refDate), @"msgid=m42");
	XCTAssertEqualObjects(IRCv3ChatHistoryReferenceString(nil, refDate), @"timestamp=2026-12-14T01:00:00.000Z");
	XCTAssertEqualObjects(IRCv3ChatHistoryReferenceString(nil, nil), @"*");

	/* Slash command shorthand forms */
	IRCv3ChatHistoryRequest *def = [IRCv3ChatHistoryRequest requestFromSlashCommandArguments:@"" defaultTarget:@"#textual" serverMaxLimit:100];
	XCTAssertEqualObjects(def.arguments, (@[@"LATEST", @"#textual", @"*", @"50"]));

	IRCv3ChatHistoryRequest *clamped = [IRCv3ChatHistoryRequest requestFromSlashCommandArguments:@"200" defaultTarget:@"#textual" serverMaxLimit:50];
	XCTAssertEqualObjects(clamped.arguments, (@[@"LATEST", @"#textual", @"*", @"50"]));

	IRCv3ChatHistoryRequest *beforeShort = [IRCv3ChatHistoryRequest requestFromSlashCommandArguments:@"before msgid=abc 20" defaultTarget:@"#textual" serverMaxLimit:100];
	XCTAssertEqualObjects(beforeShort.arguments, (@[@"BEFORE", @"#textual", @"msgid=abc", @"20"]));

	IRCv3ChatHistoryRequest *betweenExplicit = [IRCv3ChatHistoryRequest requestFromSlashCommandArguments:@"between #irc timestamp=2026-12-14T00:00:00.000Z * 30" defaultTarget:@"#textual" serverMaxLimit:100];
	XCTAssertEqualObjects(betweenExplicit.arguments, (@[@"BETWEEN", @"#irc", @"timestamp=2026-12-14T00:00:00.000Z", @"*", @"30"]));

	IRCv3ChatHistoryRequest *targetsReq = [IRCv3ChatHistoryRequest requestFromSlashCommandArguments:@"targets timestamp=2026-12-13T00:00:00.000Z timestamp=2026-12-14T00:00:00.000Z 15" defaultTarget:nil serverMaxLimit:100];
	XCTAssertEqualObjects(targetsReq.arguments, (@[@"TARGETS", @"timestamp=2026-12-13T00:00:00.000Z", @"timestamp=2026-12-14T00:00:00.000Z", @"15"]));

	/* Rejects invalid refs or missing target */
	XCTAssertNil([IRCv3ChatHistoryRequest requestFromSlashCommandArguments:@"" defaultTarget:nil serverMaxLimit:100]);
	XCTAssertNil([IRCv3ChatHistoryRequest requestFromSlashCommandArguments:@"before #textual * 10" defaultTarget:@"#textual" serverMaxLimit:100]);
	XCTAssertNil([IRCv3ChatHistoryRequest requestFromSlashCommandArguments:@"unknown #textual" defaultTarget:@"#textual" serverMaxLimit:100]);
}

- (void)testReadMarkerEventParsingMonotonicSyncAndUnreadDecisions
{
	/* Parse MARKREAD with timestamp and wildcard */
	IRCv3ReadMarkerEvent *wild = [IRCv3ReadMarkerEvent eventWithParameters:@[@"#textual", @"*"]];
	XCTAssertNotNil(wild);
	XCTAssertEqualObjects(wild.target, @"#textual");
	XCTAssertFalse(wild.hasTimestamp);
	XCTAssertNil(wild.date);

	IRCv3ReadMarkerEvent *marked = [IRCv3ReadMarkerEvent eventWithParameters:@[@"#textual", @"timestamp=2026-12-14T02:00:00.000Z"]];
	XCTAssertNotNil(marked);
	XCTAssertTrue(marked.hasTimestamp);
	XCTAssertNotNil(marked.date);

	/* Rejects malformed MARKREAD */
	XCTAssertNil(([IRCv3ReadMarkerEvent eventWithParameters:@[@"#textual"]]));
	XCTAssertNil(([IRCv3ReadMarkerEvent eventWithParameters:@[@"#textual", @"timestamp=invalid"]]));

	IRCv3ReadMarkerTracker *tracker = [IRCv3ReadMarkerTracker new];
	[tracker recordIncomingEvent:marked];

	NSDate *older = IRCv3ParseISOTimestamp(@"2026-12-14T01:55:00.000Z");
	NSDate *exact = IRCv3ParseISOTimestamp(@"2026-12-14T02:00:00.000Z");
	NSDate *newer = IRCv3ParseISOTimestamp(@"2026-12-14T02:05:00.000Z");

	/* Read vs unread checks */
	XCTAssertTrue([tracker isMessageTimestampRead:older.timeIntervalSince1970 forTarget:@"#TEXTUAL"]);
	XCTAssertTrue([tracker isMessageTimestampRead:exact.timeIntervalSince1970 forTarget:@"#textual"]);
	XCTAssertFalse([tracker isMessageTimestampRead:newer.timeIntervalSince1970 forTarget:@"#textual"]);
	XCTAssertTrue([tracker shouldClearLocalUnreadForTarget:@"#textual" latestLocalMessageTimestamp:exact.timeIntervalSince1970]);
	XCTAssertFalse([tracker shouldClearLocalUnreadForTarget:@"#textual" latestLocalMessageTimestamp:newer.timeIntervalSince1970]);

	/* Outgoing MARKREAD advances monotonically and suppresses redundant sends */
	XCTAssertNil([tracker markReadTimestampParameterIfAdvancingForTarget:@"#textual" date:older]);
	XCTAssertNil([tracker markReadTimestampParameterIfAdvancingForTarget:@"#textual" date:exact]);
	XCTAssertEqualObjects([tracker markReadTimestampParameterIfAdvancingForTarget:@"#textual" date:newer],
						  @"timestamp=2026-12-14T02:05:00.000Z");
	/* Repeating the same timestamp does NOT re-send */
	XCTAssertNil([tracker markReadTimestampParameterIfAdvancingForTarget:@"#textual" date:newer]);

	[tracker reset];
	XCTAssertEqual([tracker serverTimestampForTarget:@"#textual"], 0.0);
}

#pragma mark - Replies (+reply) & Reactions (+draft/react)

- (void)testReplyAndReactionTagValidationAndExtraction
{
	XCTAssertTrue(IRCv3IsValidMessageIdentifier(@"abc-123_XYZ"));
	XCTAssertFalse(IRCv3IsValidMessageIdentifier(nil));
	XCTAssertFalse(IRCv3IsValidMessageIdentifier(@""));
	XCTAssertFalse(IRCv3IsValidMessageIdentifier(@"has space"));
	XCTAssertFalse(IRCv3IsValidMessageIdentifier(@"semi;colon"));
	XCTAssertFalse(IRCv3IsValidMessageIdentifier(@"line\nbreak"));

	XCTAssertTrue(IRCv3IsValidReactionValue(@"\U0001F44D"));
	XCTAssertTrue(IRCv3IsValidReactionValue(@"\u2764\uFE0F"));
	XCTAssertTrue(IRCv3IsValidReactionValue(@"\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466"));
	XCTAssertFalse(IRCv3IsValidReactionValue(nil));
	XCTAssertFalse(IRCv3IsValidReactionValue(@""));
	XCTAssertFalse(IRCv3IsValidReactionValue(@"two words"));
	XCTAssertFalse(IRCv3IsValidReactionValue(@"semi;colon"));
	XCTAssertFalse(IRCv3IsValidReactionValue(@"<b>hi</b>"));

	NSDictionary<NSString *, NSString *> *bothReplies = @{
		@"+reply" : @"msg-primary",
		@"+draft/reply" : @"msg-legacy"
	};
	XCTAssertEqualObjects(IRCv3ReplyMessageIdentifierFromTags(bothReplies), @"msg-primary");
	XCTAssertEqualObjects(IRCv3ReplyMessageIdentifierFromTags((@{ @"+draft/reply" : @"msg-legacy" })), @"msg-legacy");
	XCTAssertNil(IRCv3ReplyMessageIdentifierFromTags((@{ @"+reply" : @"bad id" })));

	NSDictionary<NSString *, NSString *> *bothReacts = @{
		@"+draft/react" : @"\U0001F680",
		@"+react" : @"\U0001F44D"
	};
	XCTAssertEqualObjects(IRCv3ReactionValueFromTags(bothReacts), @"\U0001F680");
	XCTAssertEqualObjects(IRCv3ReactionValueFromTags((@{ @"+react" : @"\U0001F44D" })), @"\U0001F44D");
	XCTAssertNil(IRCv3ReactionValueFromTags((@{ @"+draft/react" : @"not allowed" })));

	NSDictionary<NSString *, NSString *> *replyTags = IRCv3ReplyMessageTags(@"msg-42");
	XCTAssertEqualObjects(replyTags, (@{ @"+reply" : @"msg-42" }));
	XCTAssertEqualObjects(IRCv3PrependMessageTagsToLine(replyTags, @"PRIVMSG #dev :hi"),
						  @"@+reply=msg-42 PRIVMSG #dev :hi");
	XCTAssertNil(IRCv3ReplyMessageTags(@"bad id"));

	NSDictionary<NSString *, NSString *> *reactTags = IRCv3ReactionMessageTags(@"\U0001F44D", @"msg-42");
	XCTAssertNotNil(reactTags);
	XCTAssertEqualObjects(reactTags[@"+draft/react"], @"\U0001F44D");
	XCTAssertEqualObjects(reactTags[@"+reply"], @"msg-42");
	XCTAssertNil(IRCv3ReactionMessageTags(@"bad emoji", @"msg-42"));
	XCTAssertNil(IRCv3ReactionMessageTags(@"\U0001F44D", @"bad id"));
}

- (void)testReplyDraftSanitizationAndSlashCommandParsers
{
	IRCv3ReplyDraft *draft = [IRCv3ReplyDraft draftWithMessageIdentifier:@"msg-100"
														  senderNickname:@"  alice \n"
														  messagePreview:@"Hello\n\tworld   from   IRCv3"];
	XCTAssertNotNil(draft);
	XCTAssertEqualObjects(draft.messageIdentifier, @"msg-100");
	XCTAssertEqualObjects(draft.senderNickname, @"alice");
	XCTAssertEqualObjects(draft.messagePreview, @"Hello world from IRCv3");

	NSMutableString *veryLong = [NSMutableString string];
	for (NSUInteger i = 0; i < 200; i++) {
		[veryLong appendString:@"a"];
	}
	IRCv3ReplyDraft *capped = [IRCv3ReplyDraft draftWithMessageIdentifier:@"msg-101"
														   senderNickname:nil
														   messagePreview:veryLong];
	XCTAssertNotNil(capped);
	XCTAssertTrue(capped.messagePreview.length <= 140);
	XCTAssertTrue([capped.messagePreview hasSuffix:@"\u2026"]);
	XCTAssertNil(([IRCv3ReplyDraft draftWithMessageIdentifier:@"invalid id" senderNickname:@"alice" messagePreview:@"hi"]));

	NSString *parsedId = nil;
	NSString *parsedBody = nil;
	XCTAssertTrue(IRCv3ParseReplySlashCommandArguments(@"msg-77   hello there world", &parsedId, &parsedBody));
	XCTAssertEqualObjects(parsedId, @"msg-77");
	XCTAssertEqualObjects(parsedBody, @"hello there world");
	XCTAssertFalse(IRCv3ParseReplySlashCommandArguments(@"msg-77", &parsedId, &parsedBody));
	XCTAssertFalse(IRCv3ParseReplySlashCommandArguments(@"bad;id hello", &parsedId, &parsedBody));

	NSString *reactId = nil;
	NSString *reactEmoji = nil;
	XCTAssertTrue(IRCv3ParseReactSlashCommandArguments(@"msg-77 \U0001F680", &reactId, &reactEmoji));
	XCTAssertEqualObjects(reactId, @"msg-77");
	XCTAssertEqualObjects(reactEmoji, @"\U0001F680");
	XCTAssertFalse(IRCv3ParseReactSlashCommandArguments(@"msg-77 \U0001F680 extra", &reactId, &reactEmoji));
	XCTAssertFalse(IRCv3ParseReactSlashCommandArguments(@"msg-77", &reactId, &reactEmoji));
}

- (void)testReactionEventAndTrackerDeduplicationAndEviction
{
	IRCv3ReactionEvent *event = [IRCv3ReactionEvent eventWithTags:@{ @"+draft/react" : @"\U0001F44D", @"+reply" : @"m-1" }
												   senderNickname:@"alice"];
	XCTAssertNotNil(event);
	XCTAssertEqualObjects(event.messageIdentifier, @"m-1");
	XCTAssertEqualObjects(event.reaction, @"\U0001F44D");
	XCTAssertEqualObjects(event.senderNickname, @"alice");

	XCTAssertNil(([IRCv3ReactionEvent eventWithTags:@{ @"+draft/react" : @"\U0001F44D" } senderNickname:@"alice"]));
	XCTAssertNil(([IRCv3ReactionEvent eventWithTags:@{ @"+reply" : @"m-1" } senderNickname:@"alice"]));
	XCTAssertNil(([IRCv3ReactionEvent eventWithTags:@{ @"+draft/react" : @"\U0001F44D", @"+reply" : @"m-1" } senderNickname:@""]));

	IRCv3ReactionTracker *tracker = [[IRCv3ReactionTracker alloc] initWithCapacityPerTarget:2];

	/* First reaction accepted; duplicate from same sender (case-insensitive) ignored */
	XCTAssertTrue([tracker recordReaction:@"\U0001F44D" forMessageIdentifier:@"m-1" sender:@"Alice" inTarget:@"#dev"]);
	XCTAssertFalse([tracker recordReaction:@"\U0001F44D" forMessageIdentifier:@"m-1" sender:@"alice" inTarget:@"#DEV"]);
	XCTAssertTrue([tracker recordReaction:@"\U0001F44D" forMessageIdentifier:@"m-1" sender:@"bob" inTarget:@"#dev"]);
	XCTAssertTrue([tracker recordReaction:@"\U0001F680" forMessageIdentifier:@"m-1" sender:@"bob" inTarget:@"#dev"]);

	NSArray<IRCv3ReactionSummary *> *summaries = [tracker reactionsForMessageIdentifier:@"m-1" inTarget:@"#dev"];
	XCTAssertEqual(summaries.count, 2U);
	XCTAssertEqualObjects(summaries[0].reaction, @"\U0001F44D");
	XCTAssertEqual(summaries[0].count, 2U);
	XCTAssertTrue([summaries[0] containsSenderNickname:@"ALICE"]);
	XCTAssertFalse([summaries[0] containsSenderNickname:@"carol"]);

	NSArray<NSDictionary<NSString *, id> *> *serialized =
		[tracker serializedReactionsForMessageIdentifier:@"m-1" inTarget:@"#dev" localNickname:@"bob"];
	XCTAssertEqual(serialized.count, 2U);
	XCTAssertEqualObjects(serialized[0][@"count"], @(2));
	XCTAssertEqualObjects(serialized[0][@"mine"], @(YES));
	XCTAssertEqualObjects(serialized[1][@"emoji"], @"\U0001F680");

	/* Bounded FIFO eviction at capacityPerTarget == 2 */
	XCTAssertTrue([tracker recordReaction:@"\U0001F44D" forMessageIdentifier:@"m-2" sender:@"alice" inTarget:@"#dev"]);
	XCTAssertTrue([tracker recordReaction:@"\U0001F44D" forMessageIdentifier:@"m-3" sender:@"alice" inTarget:@"#dev"]);
	XCTAssertEqual([tracker reactionsForMessageIdentifier:@"m-1" inTarget:@"#dev"].count, 0U);
	XCTAssertEqual([tracker reactionsForMessageIdentifier:@"m-2" inTarget:@"#dev"].count, 1U);
	XCTAssertEqual([tracker reactionsForMessageIdentifier:@"m-3" inTarget:@"#dev"].count, 1U);

	[tracker clearTarget:@"#dev"];
	XCTAssertEqual([tracker trackedMessageIdentifiersInTarget:@"#dev"].count, 0U);
}

#pragma mark - SASL Framing & SCRAM-SHA-256 (RFC 7677)

- (void)testSASLChunkEncodingAndReassembly
{
	/* Empty payload emits single "+" */
	XCTAssertEqualObjects(IRCv3EncodeSASLPayloadChunks([NSData data]), (@[@"+"]));

	/* 300 raw bytes -> exactly 400 Base64 chars -> must append terminating "+" */
	NSMutableData *exact300 = [NSMutableData dataWithLength:300];
	memset(exact300.mutableBytes, 0x41, 300);
	NSArray<NSString *> *exactChunks = IRCv3EncodeSASLPayloadChunks(exact300);
	XCTAssertEqual(exactChunks.count, 2U);
	XCTAssertEqual(exactChunks[0].length, 400U);
	XCTAssertEqualObjects(exactChunks[1], @"+");

	IRCv3SASLChunkBuffer *buffer = [IRCv3SASLChunkBuffer new];
	NSData *decoded = nil;
	BOOL hadError = NO;
	XCTAssertFalse([buffer appendEncodedChunk:exactChunks[0] completePayloadData:&decoded error:&hadError]);
	XCTAssertTrue([buffer appendEncodedChunk:exactChunks[1] completePayloadData:&decoded error:&hadError]);
	XCTAssertFalse(hadError);
	XCTAssertEqualObjects(decoded, exact300);

	/* Username escaping per RFC 5802 */
	XCTAssertEqualObjects(IRCv3EscapeSASLUsername(@"alice=bob,carol"), @"alice=3Dbob=2Ccarol");
	XCTAssertNil(IRCv3EscapeSASLUsername(@""));
	XCTAssertNil(IRCv3EscapeSASLUsername(@"bad\nuser"));
}

- (void)testSCRAMSHA256OfficialRFC7677TestVector
{
	/* Official RFC 7677 Section 3 test vector */
	IRCv3SCRAMSHA256Session *session =
		[[IRCv3SCRAMSHA256Session alloc] initWithUsername:@"user"
												 password:@"pencil"
											  clientNonce:@"rOprNGfwEbeRWgbNEkqO"];
	XCTAssertNotNil(session);
	XCTAssertEqual(session.state, IRCv3SCRAMStateInitial);

	NSString *clientFirst = [session clientFirstMessage];
	XCTAssertEqualObjects(clientFirst, @"n,,n=user,r=rOprNGfwEbeRWgbNEkqO");
	XCTAssertEqual(session.state, IRCv3SCRAMStateAwaitingServerFirst);

	NSString *serverFirst = @"r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096";
	NSString *clientFinal = [session processServerFirstMessage:serverFirst];
	XCTAssertEqualObjects(clientFinal,
						  @"c=biws,r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,p=dHzbZapWIk4jUhN+Ute9ytag9zjfMHgsqmmiz7AndVQ=");
	XCTAssertEqual(session.state, IRCv3SCRAMStateAwaitingServerFinal);

	NSString *serverFinal = @"v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4=";
	XCTAssertTrue([session verifyServerFinalMessage:serverFinal]);
	XCTAssertEqual(session.state, IRCv3SCRAMStateAuthenticated);
}

- (void)testSCRAMSHA256RejectsInvalidChallengesAndTamperedSignature
{
	/* Reject mismatched nonce prefix */
	IRCv3SCRAMSHA256Session *s1 = [[IRCv3SCRAMSHA256Session alloc] initWithUsername:@"user" password:@"pencil" clientNonce:@"abc123"];
	[s1 clientFirstMessage];
	XCTAssertNil([s1 processServerFirstMessage:@"r=wrongprefix999,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096"]);
	XCTAssertEqual(s1.state, IRCv3SCRAMStateFailed);

	/* Reject server nonce with no server entropy */
	IRCv3SCRAMSHA256Session *s2 = [[IRCv3SCRAMSHA256Session alloc] initWithUsername:@"user" password:@"pencil" clientNonce:@"abc123"];
	[s2 clientFirstMessage];
	XCTAssertNil([s2 processServerFirstMessage:@"r=abc123,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096"]);

	/* Reject iterations below 4096 or above 1,000,000 */
	IRCv3SCRAMSHA256Session *s3 = [[IRCv3SCRAMSHA256Session alloc] initWithUsername:@"user" password:@"pencil" clientNonce:@"abc123"];
	[s3 clientFirstMessage];
	XCTAssertNil([s3 processServerFirstMessage:@"r=abc123server,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=100"]);

	IRCv3SCRAMSHA256Session *s4 = [[IRCv3SCRAMSHA256Session alloc] initWithUsername:@"user" password:@"pencil" clientNonce:@"abc123"];
	[s4 clientFirstMessage];
	XCTAssertNil([s4 processServerFirstMessage:@"r=abc123server,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=5000000"]);

	/* Reject mandatory extension m= */
	IRCv3SCRAMSHA256Session *s5 = [[IRCv3SCRAMSHA256Session alloc] initWithUsername:@"user" password:@"pencil" clientNonce:@"abc123"];
	[s5 clientFirstMessage];
	XCTAssertNil([s5 processServerFirstMessage:@"m=mandatory,r=abc123server,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096"]);

	/* Reject tampered server verifier */
	IRCv3SCRAMSHA256Session *s6 = [[IRCv3SCRAMSHA256Session alloc] initWithUsername:@"user" password:@"pencil" clientNonce:@"rOprNGfwEbeRWgbNEkqO"];
	[s6 clientFirstMessage];
	XCTAssertNotNil([s6 processServerFirstMessage:@"r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096"]);
	XCTAssertFalse([s6 verifyServerFinalMessage:@"v=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="]);
	XCTAssertEqual(s6.state, IRCv3SCRAMStateFailed);
}

#pragma mark - Strict Transport Security (sts)

- (void)testSTSPolicyParsingAndStoreLifecycle
{
	IRCv3STSPolicy *plainUpgrade = [IRCv3STSPolicy policyWithCapabilityValue:@"port=6697"];
	XCTAssertNotNil(plainUpgrade);
	XCTAssertEqual(plainUpgrade.port, 6697);
	XCTAssertFalse(plainUpgrade.hasDuration);

	IRCv3STSPolicy *securePolicy = [IRCv3STSPolicy policyWithCapabilityValue:@"duration=2592000,preload,unknown=value"];
	XCTAssertNotNil(securePolicy);
	XCTAssertEqual(securePolicy.port, 0);
	XCTAssertTrue(securePolicy.hasDuration);
	XCTAssertEqual(securePolicy.duration, 2592000ULL);
	XCTAssertTrue(securePolicy.isPreload);

	IRCv3STSPolicy *clearPolicy = [IRCv3STSPolicy policyWithCapabilityValue:@"duration=0"];
	XCTAssertNotNil(clearPolicy);
	XCTAssertTrue(clearPolicy.hasDuration);
	XCTAssertEqual(clearPolicy.duration, 0ULL);

	XCTAssertNil([IRCv3STSPolicy policyWithCapabilityValue:@"port=0"]);
	XCTAssertNil([IRCv3STSPolicy policyWithCapabilityValue:@"port=70000"]);
	XCTAssertNil([IRCv3STSPolicy policyWithCapabilityValue:@"preload"]);

	IRCv3STSPolicyStore *store = [[IRCv3STSPolicyStore alloc] initWithUserDefaults:nil storageKey:nil];
	NSTimeInterval t0 = 1700000000.0;

	/* On secure connections, port= in capability is ignored; connectedPort is recorded */
	IRCv3STSPolicy *both = [IRCv3STSPolicy policyWithCapabilityValue:@"port=9999,duration=3600"];
	[store applyPolicy:both forSecureHostname:@"IRC.Libera.Chat" connectedPort:6697 atTimestamp:t0];

	IRCv3STSCachedPolicy *active = [store activePolicyForHostname:@"irc.libera.chat" atTimestamp:(t0 + 100.0)];
	XCTAssertNotNil(active);
	XCTAssertEqual(active.port, 6697);
	XCTAssertEqual(active.duration, 3600ULL);

	/* Expires cleanly at t0 + 3600 */
	XCTAssertNil([store activePolicyForHostname:@"irc.libera.chat" atTimestamp:(t0 + 3600.0)]);

	/* Re-apply and clear via duration=0 */
	[store applyPolicy:both forSecureHostname:@"irc.libera.chat" connectedPort:6697 atTimestamp:t0];
	XCTAssertNotNil([store activePolicyForHostname:@"irc.libera.chat" atTimestamp:(t0 + 10.0)]);
	[store applyPolicy:clearPolicy forSecureHostname:@"irc.libera.chat" connectedPort:6697 atTimestamp:(t0 + 20.0)];
	XCTAssertNil([store activePolicyForHostname:@"irc.libera.chat" atTimestamp:(t0 + 20.0)]);
}

#pragma mark - Multiline (draft/multiline)

- (void)testMultilineLimitsParsing
{
	IRCv3MultilineLimits *both = [IRCv3MultilineLimits limitsWithCapabilityValue:@"max-bytes=4096,max-lines=24"];
	XCTAssertNotNil(both);
	XCTAssertEqual(both.maxBytes, 4096U);
	XCTAssertEqual(both.maxLines, 24U);

	IRCv3MultilineLimits *bytesOnly = [IRCv3MultilineLimits limitsWithCapabilityValue:@"max-bytes=2048"];
	XCTAssertNotNil(bytesOnly);
	XCTAssertEqual(bytesOnly.maxBytes, 2048U);
	XCTAssertEqual(bytesOnly.maxLines, 0U);

	XCTAssertNil([IRCv3MultilineLimits limitsWithCapabilityValue:@"max-lines=10"]);
	XCTAssertNil([IRCv3MultilineLimits limitsWithCapabilityValue:@"max-bytes=0"]);
	XCTAssertNil([IRCv3MultilineLimits limitsWithCapabilityValue:@""]);
}

- (void)testMultilineAssemblyOutgoingSplittingAndWireFormatting
{
	/* Incoming assembly preserves blank lines and concatenates concat-tagged lines */
	NSArray<IRCv3MultilineBatchLine *> *incoming = @[
		[IRCv3MultilineBatchLine lineWithText:@"hello " isConcatenation:NO],
		[IRCv3MultilineBatchLine lineWithText:@"world" isConcatenation:YES],
		[IRCv3MultilineBatchLine lineWithText:@"" isConcatenation:NO],
		[IRCv3MultilineBatchLine lineWithText:@"line 3" isConcatenation:NO]
	];
	XCTAssertEqualObjects(IRCv3AssembleIncomingMultilineText(incoming), @"hello world\n\nline 3");

	/* Short single line does not use a multiline batch */
	XCTAssertNil(IRCv3BuildOutgoingMultilineLines(@"just one line", 4096, 24, 400));

	/* Multi-line with CRLF and blank line round-trips cleanly */
	NSArray<IRCv3MultilineBatchLine *> *built =
		IRCv3BuildOutgoingMultilineLines(@"first\r\n\r\nthird", 4096, 24, 400);
	XCTAssertNotNil(built);
	XCTAssertEqual(built.count, 3U);
	XCTAssertEqualObjects(built[1].text, @"");
	XCTAssertFalse(built[1].isConcatenation);
	XCTAssertEqualObjects(IRCv3AssembleIncomingMultilineText(built), @"first\n\nthird");

	/* Long UTF-8 line splits with concat at safe emoji boundaries */
	NSString *emojiRun = @"\U0001F680\U0001F680\U0001F680\U0001F680"; /* 16 UTF-8 bytes */
	NSArray<IRCv3MultilineBatchLine *> *concatBuilt =
		IRCv3BuildOutgoingMultilineLines(emojiRun, 100, 10, 9);
	XCTAssertNotNil(concatBuilt);
	XCTAssertEqual(concatBuilt.count, 2U);
	XCTAssertFalse(concatBuilt[0].isConcatenation);
	XCTAssertTrue(concatBuilt[1].isConcatenation);
	XCTAssertEqualObjects(IRCv3AssembleIncomingMultilineText(concatBuilt), emojiRun);

	/* Respects max-bytes and max-lines ceilings */
	XCTAssertNil(IRCv3BuildOutgoingMultilineLines(@"a\nb\nc", 3, 10, 400));
	XCTAssertNil(IRCv3BuildOutgoingMultilineLines(@"a\nb\nc", 100, 2, 400));

	/* Wire formatting emits opening BATCH (with optional +reply), child lines, and closing BATCH */
	NSArray<NSString *> *wire = IRCv3MultilineBatchWireLines(@"tsml1",
															 @"draft/multiline",
															 @"PRIVMSG",
															 @"#dev",
															 concatBuilt,
															 (@{ @"+reply" : @"m-10" }),
															 @"draft/multiline-concat");
	XCTAssertNotNil(wire);
	XCTAssertEqual(wire.count, 4U);
	XCTAssertEqualObjects(wire[0], @"@+reply=m-10 BATCH +tsml1 draft/multiline #dev");
	XCTAssertEqualObjects(wire[1], @"@batch=tsml1 PRIVMSG #dev :\U0001F680\U0001F680");
	XCTAssertEqualObjects(wire[2], @"@batch=tsml1;draft/multiline-concat PRIVMSG #dev :\U0001F680\U0001F680");
	XCTAssertEqualObjects(wire[3], @"BATCH -tsml1");
}

#pragma mark - Block 6: Own Message Tracker, Relative Age, Disabled Caps, Reconnect Policy, Unsent Store

- (void)testReplyDraftTimestampAndRelativeMessageAge
{
	IRCv3ReplyDraft *legacyDraft = [IRCv3ReplyDraft draftWithMessageIdentifier:@"m-1"
																senderNickname:@"alice"
																messagePreview:@"hello"];
	XCTAssertNotNil(legacyDraft);
	XCTAssertEqual(legacyDraft.messageTimestamp, 0.0);

	IRCv3ReplyDraft *timedDraft = [IRCv3ReplyDraft draftWithMessageIdentifier:@"m-2"
															   senderNickname:@"alice"
															   messagePreview:@"older msg"
															 messageTimestamp:1700000000.0];
	XCTAssertNotNil(timedDraft);
	XCTAssertEqualWithAccuracy(timedDraft.messageTimestamp, 1700000000.0, 0.001);

	BOOL isStale = YES;
	XCTAssertNil(IRCv3FormatRelativeMessageAge(0.0, 1700000500.0, &isStale));
	XCTAssertFalse(isStale);

	/* Under 60 seconds -> nil */
	XCTAssertNil(IRCv3FormatRelativeMessageAge(1700000000.0, 1700000045.0, &isStale));
	XCTAssertFalse(isStale);

	/* 12 minutes -> "12m ago", not stale */
	XCTAssertEqualObjects(IRCv3FormatRelativeMessageAge(1700000000.0, 1700000720.0, &isStale), @"12m ago");
	XCTAssertFalse(isStale);

	/* 2 hours -> "2h ago", stale */
	XCTAssertEqualObjects(IRCv3FormatRelativeMessageAge(1700000000.0, 1700007200.0, &isStale), @"2h ago");
	XCTAssertTrue(isStale);

	/* 3 days -> "3d ago", stale */
	XCTAssertEqualObjects(IRCv3FormatRelativeMessageAge(1700000000.0, 1700260000.0, &isStale), @"3d ago");
	XCTAssertTrue(isStale);
}

- (void)testOwnMessageTrackerBoundedAndCaseInsensitive
{
	IRCv3OwnMessageTracker *tracker = [[IRCv3OwnMessageTracker alloc] initWithCapacityPerTarget:2];

	[tracker recordOwnMessageIdentifier:@"m1" forTarget:@"#Dev"];
	[tracker recordOwnMessageIdentifier:@"m2" forTarget:@"#dev"];
	XCTAssertTrue([tracker isOwnMessageIdentifier:@"m1" forTarget:@"#DEV"]);
	XCTAssertTrue([tracker isOwnMessageIdentifier:@"m2" forTarget:@"#dev"]);
	XCTAssertFalse([tracker isOwnMessageIdentifier:@"m1" forTarget:@"#other"]);

	/* Evicts oldest (m1) when exceeding capacity 2 */
	[tracker recordOwnMessageIdentifier:@"m3" forTarget:@"#dev"];
	XCTAssertFalse([tracker isOwnMessageIdentifier:@"m1" forTarget:@"#dev"]);
	XCTAssertTrue([tracker isOwnMessageIdentifier:@"m2" forTarget:@"#dev"]);
	XCTAssertTrue([tracker isOwnMessageIdentifier:@"m3" forTarget:@"#dev"]);

	[tracker clearTarget:@"#DEV"];
	XCTAssertFalse([tracker isOwnMessageIdentifier:@"m2" forTarget:@"#dev"]);
}

- (void)testDisabledCapabilitiesNormalizationAndDraftEquivalence
{
	XCTAssertEqualObjects(IRCv3NormalizeCapabilityName(@"  ~DRAFT/ChatHistory=100 "), @"draft/chathistory");
	XCTAssertEqualObjects(IRCv3NormalizeCapabilityName(@"-sts=port=6697"), @"sts");
	XCTAssertNil(IRCv3NormalizeCapabilityName(@"   "));
	XCTAssertNil(IRCv3NormalizeCapabilityName(@"two words"));

	NSArray<NSString *> *normalized = IRCv3NormalizedDisabledCapabilities((@[ @"  Draft/Multiline ", @"multiline", @"DRAFT/MULTILINE", @"" ]));
	XCTAssertEqualObjects(normalized, ((@[ @"draft/multiline", @"multiline" ])));

	NSArray<NSString *> *disabled = @[ @"chathistory", @"draft/multiline" ];
	XCTAssertTrue(IRCv3IsCapabilityDisabled(@"draft/chathistory", disabled));
	XCTAssertTrue(IRCv3IsCapabilityDisabled(@"CHATHISTORY", disabled));
	XCTAssertTrue(IRCv3IsCapabilityDisabled(@"multiline", disabled));
	XCTAssertTrue(IRCv3IsCapabilityDisabled(@"draft/multiline=max-bytes=4096", disabled));
	XCTAssertFalse(IRCv3IsCapabilityDisabled(@"message-tags", disabled));
}

- (void)testReconnectPolicyBackoffWakeAndFatalSuppression
{
	IRCv3ReconnectPolicy *policy = [IRCv3ReconnectPolicy new];

	/* Exponential backoff capped at 300s */
	XCTAssertEqual([policy nextDelayForReconnectAttempt], 20.0);
	XCTAssertEqual([policy nextDelayForReconnectAttempt], 40.0);
	XCTAssertEqual([policy nextDelayForReconnectAttempt], 80.0);
	XCTAssertEqual([policy nextDelayForReconnectAttempt], 160.0);
	XCTAssertEqual([policy nextDelayForReconnectAttempt], 300.0);
	XCTAssertEqual([policy nextDelayForReconnectAttempt], 300.0);

	/* Sleep deferral yields 8s wake delay once */
	[policy markReconnectDeferredForSleep];
	XCTAssertTrue(policy.hasPendingReconnectAfterWake);
	XCTAssertEqual([policy consumeWakeDelayIfPending], IRCv3ReconnectPostWakeDelay);
	XCTAssertFalse(policy.hasPendingReconnectAfterWake);
	XCTAssertEqual([policy consumeWakeDelayIfPending], 0.0);

	/* Fatal suppression halts future backoff and wake retries until manual connect */
	[policy markFatalErrorWithReason:@"banned from server (465)"];
	XCTAssertTrue(policy.suppressedDueToFatalError);
	XCTAssertEqual([policy nextDelayForReconnectAttempt], 0.0);
	[policy markReconnectDeferredForSleep];
	XCTAssertEqual([policy consumeWakeDelayIfPending], 0.0);

	/* Manual connect resets everything */
	[policy resetForManualConnect];
	XCTAssertFalse(policy.suppressedDueToFatalError);
	XCTAssertEqual([policy nextDelayForReconnectAttempt], 20.0);

	/* Fatal error classifiers */
	NSString *reason = nil;
	XCTAssertTrue(IRCv3IsFatalAuthOrBanNumeric(464, &reason));
	XCTAssertNotNil(reason);
	XCTAssertTrue(IRCv3IsFatalAuthOrBanNumeric(465, &reason));
	XCTAssertTrue(IRCv3IsFatalAuthOrBanNumeric(902, &reason));
	XCTAssertFalse(IRCv3IsFatalAuthOrBanNumeric(433, &reason));

	XCTAssertTrue(IRCv3IsFatalDisconnectErrorMessage(@"Closing Link: user (K-lined: abuse)", &reason));
	XCTAssertTrue(IRCv3IsFatalDisconnectErrorMessage(@"Closing Link: user (Excess Flood)", &reason));
	XCTAssertTrue(IRCv3IsFatalDisconnectErrorMessage(@"Closing Link: user (You are banned from this server)", &reason));
	XCTAssertFalse(IRCv3IsFatalDisconnectErrorMessage(@"Closing Link: user (Ping timeout: 240 seconds)", &reason));
	XCTAssertFalse(IRCv3IsFatalDisconnectErrorMessage(@"Closing Link: user (Connection reset by peer)", &reason));
}

- (void)testUnsentMessageStoreBoundedLifecycle
{
	IRCv3UnsentMessageStore *store = [[IRCv3UnsentMessageStore alloc] initWithCapacity:2];

	NSString *t1 = [store storeMessageText:@"first offline"
								targetName:@"#dev"
								commandTag:100
				  replyToMessageIdentifier:@"m-42"];
	NSString *t2 = [store storeMessageText:@"second offline"
								targetName:@"#dev"
								commandTag:100
				  replyToMessageIdentifier:nil];
	XCTAssertNotNil(t1);
	XCTAssertNotNil(t2);
	XCTAssertEqualObjects([store recordForToken:t1].replyToMessageIdentifier, @"m-42");

	/* Evicts oldest when exceeding capacity 2 */
	NSString *t3 = [store storeMessageText:@"third offline"
								targetName:@"#ops"
								commandTag:100
				  replyToMessageIdentifier:nil];
	XCTAssertNil([store recordForToken:t1]);
	XCTAssertNotNil([store recordForToken:t2]);
	XCTAssertNotNil([store recordForToken:t3]);

	/* Consume removes and returns record once */
	IRCv3UnsentMessageRecord *consumed = [store consumeRecordForToken:t2];
	XCTAssertEqualObjects(consumed.text, @"second offline");
	XCTAssertNil([store recordForToken:t2]);

	/* Target cleanup */
	[store removeRecordsForTarget:@"#OPS"];
	XCTAssertNil([store recordForToken:t3]);
}

#pragma mark - Block 7: draft/metadata-2

- (void)testMetadataValueSanitization
{
	XCTAssertTrue(IRCv3IsValidAvatarURLString(@"https://example.com/me.png"));
	XCTAssertFalse(IRCv3IsValidAvatarURLString(@"http://example.com/me.png"));
	XCTAssertFalse(IRCv3IsValidAvatarURLString(@"ftp://example.com/me.png"));
	XCTAssertFalse(IRCv3IsValidAvatarURLString(@"https:///nohost.png"));
	XCTAssertFalse(IRCv3IsValidAvatarURLString(@"https://example.com/a b.png"));
	XCTAssertFalse(IRCv3IsValidAvatarURLString(@"javascript:alert(1)"));
	XCTAssertFalse(IRCv3IsValidAvatarURLString(nil));

	XCTAssertEqualObjects(IRCv3NormalizedMetadataColor(@"#2F6F5E"), @"#2f6f5e");
	XCTAssertEqualObjects(IRCv3NormalizedMetadataColor(@" #abc "), @"#aabbcc");
	XCTAssertNil(IRCv3NormalizedMetadataColor(@"2f6f5e"));
	XCTAssertNil(IRCv3NormalizedMetadataColor(@"#12345"));
	XCTAssertNil(IRCv3NormalizedMetadataColor(@"#ggg"));
	XCTAssertNil(IRCv3NormalizedMetadataColor(@"red; background:url(x)"));

	XCTAssertEqualObjects(IRCv3SanitizedMetadataValue(@"display-name", @"  Ana Ruiz "), @"Ana Ruiz");
	XCTAssertNil(IRCv3SanitizedMetadataValue(@"display-name", @"line\nbreak"));
	XCTAssertNil(IRCv3SanitizedMetadataValue(@"display-name", [@"" stringByPaddingToLength:65 withString:@"x" startingAtIndex:0]));
	XCTAssertEqualObjects(IRCv3SanitizedMetadataValue(@"homepage", @"http://ana.example.dev"), @"http://ana.example.dev");
	XCTAssertNil(IRCv3SanitizedMetadataValue(@"homepage", @"mailto:ana@example.dev"));
	XCTAssertEqualObjects(IRCv3SanitizedMetadataValue(@"STATUS", @"In a meeting"), @"In a meeting");
	XCTAssertNil(IRCv3SanitizedMetadataValue(@"status", @"   "));

	NSDictionary *profile = IRCv3SanitizedMetadataProfile(@{@"avatar": @"http://insecure/x.png",
															 @"display-name": @"Haa",
															 @"color": @"#ABC",
															 @"unknown": @"x",
															 @"status": @42});
	XCTAssertEqualObjects(profile, (@{@"display-name": @"Haa", @"color": @"#aabbcc"}));
}

- (void)testMetadataSetAndSubscribeCommands
{
	NSArray *lines = IRCv3MetadataSetCommandLines((@{@"avatar": @"https://x.example/a.png", @"status": @"Hacking on it"}), nil);
	XCTAssertEqualObjects(lines, (@[@"METADATA * SET avatar :https://x.example/a.png",
									@"METADATA * SET status :Hacking on it"]));

	/* Unchanged keys are skipped, removed keys are cleared */
	lines = IRCv3MetadataSetCommandLines(@{@"avatar": @"https://x.example/a.png"},
										 @{@"avatar": @"https://x.example/a.png", @"status": @"old"});
	XCTAssertEqualObjects(lines, (@[@"METADATA * SET status"]));

	XCTAssertEqualObjects(IRCv3MetadataSetCommandLines(nil, nil), (@[]));

	XCTAssertEqualObjects(IRCv3MetadataSubscribeCommandLine(IRCv3MetadataProfileKeys()),
						  @"METADATA * SUB avatar display-name color status homepage");
	XCTAssertNil((IRCv3MetadataSubscribeCommandLine(@[@"bad key"])));
	XCTAssertNil(IRCv3MetadataSubscribeCommandLine(nil));
}

- (void)testMetadataCapabilityAndEvents
{
	IRCv3MetadataCapability *capability = [IRCv3MetadataCapability capabilityWithValue:@"before-connect,max-subs=10,max-keys=5,max-value-bytes=300"];
	XCTAssertTrue(capability.beforeConnect);
	XCTAssertEqual(capability.maximumSubscriptions, 10u);
	XCTAssertEqual(capability.maximumKeys, 5u);
	XCTAssertEqual(capability.maximumValueBytes, 300u);

	IRCv3MetadataCapability *empty = [IRCv3MetadataCapability capabilityWithValue:nil];
	XCTAssertFalse(empty.beforeConnect);
	XCTAssertEqual(empty.maximumSubscriptions, 0u);

	IRCv3MetadataEvent *event = [IRCv3MetadataEvent eventWithMetadataParameters:@[@"ana", @"Avatar", @"*", @"https://x.example/a.png"]];
	XCTAssertEqualObjects(event.target, @"ana");
	XCTAssertEqualObjects(event.key, @"avatar");
	XCTAssertEqualObjects(event.value, @"https://x.example/a.png");

	IRCv3MetadataEvent *removed = [IRCv3MetadataEvent eventWithMetadataParameters:@[@"ana", @"status", @"*"]];
	XCTAssertNil(removed.value);

	IRCv3MetadataEvent *numeric = [IRCv3MetadataEvent eventWithKeyValueNumericParameters:@[@"me", @"bob", @"color", @"*", @"#ff0000"]];
	XCTAssertEqualObjects(numeric.target, @"bob");
	XCTAssertEqualObjects(numeric.value, @"#ff0000");

	IRCv3MetadataEvent *notSet = [IRCv3MetadataEvent eventWithKeyNotSetNumericParameters:@[@"me", @"bob", @"avatar", @"key not set"]];
	XCTAssertEqualObjects(notSet.key, @"avatar");
	XCTAssertNil(notSet.value);

	XCTAssertNil(([IRCv3MetadataEvent eventWithMetadataParameters:@[@"ana", @"bad key", @"*"]]));
	XCTAssertNil(([IRCv3MetadataEvent eventWithMetadataParameters:@[@"ana"]]));
}

- (void)testAvatarPolicyAndSniffing
{
	XCTAssertTrue(IRCv3ShouldDisplayAvatar(IRCv3AvatarDisplayPolicyNever, NO, YES));
	XCTAssertFalse(IRCv3ShouldDisplayAvatar(IRCv3AvatarDisplayPolicyNever, YES, NO));
	XCTAssertTrue(IRCv3ShouldDisplayAvatar(IRCv3AvatarDisplayPolicyPrivateConversations, YES, NO));
	XCTAssertFalse(IRCv3ShouldDisplayAvatar(IRCv3AvatarDisplayPolicyPrivateConversations, NO, NO));
	XCTAssertTrue(IRCv3ShouldDisplayAvatar(IRCv3AvatarDisplayPolicyEveryone, NO, NO));

	const unsigned char png[] = {0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D};
	const unsigned char jpeg[] = {0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, 'J', 'F', 'I', 'F', 0, 1};
	const unsigned char gif[] = {'G', 'I', 'F', '8', '9', 'a', 1, 0, 1, 0, 0, 0};
	const unsigned char webp[] = {'R', 'I', 'F', 'F', 0, 0, 0, 0, 'W', 'E', 'B', 'P'};

	XCTAssertEqualObjects(IRCv3SniffedAvatarMIMEType([NSData dataWithBytes:png length:sizeof(png)]), @"image/png");
	XCTAssertEqualObjects(IRCv3SniffedAvatarMIMEType([NSData dataWithBytes:jpeg length:sizeof(jpeg)]), @"image/jpeg");
	XCTAssertEqualObjects(IRCv3SniffedAvatarMIMEType([NSData dataWithBytes:gif length:sizeof(gif)]), @"image/gif");
	XCTAssertEqualObjects(IRCv3SniffedAvatarMIMEType([NSData dataWithBytes:webp length:sizeof(webp)]), @"image/webp");
	XCTAssertNil(IRCv3SniffedAvatarMIMEType([@"<svg onload=alert(1)></svg>" dataUsingEncoding:NSUTF8StringEncoding]));
	XCTAssertNil(IRCv3SniffedAvatarMIMEType(nil));

	NSString *dataURI = IRCv3AvatarDataURIForData([NSData dataWithBytes:png length:sizeof(png)]);
	XCTAssertTrue([dataURI hasPrefix:@"data:image/png;base64,"]);

	NSMutableData *oversized = [NSMutableData dataWithBytes:png length:sizeof(png)];
	oversized.length = IRCv3AvatarMaximumByteCount + 1;
	XCTAssertNil(IRCv3AvatarDataURIForData(oversized));
}

#pragma mark - Block 7: draft/message-redaction

- (void)testRedactParsingAndCommand
{
	IRCv3RedactEvent *event = [IRCv3RedactEvent eventWithParameters:@[@"#silicon", @"abc123", @"spam"]];
	XCTAssertEqualObjects(event.target, @"#silicon");
	XCTAssertEqualObjects(event.messageIdentifier, @"abc123");
	XCTAssertEqualObjects(event.reason, @"spam");

	XCTAssertNil(([IRCv3RedactEvent eventWithParameters:@[@"#silicon", @"abc123", @"   "]].reason));
	XCTAssertNil(([IRCv3RedactEvent eventWithParameters:@[@"#silicon"]]));
	XCTAssertNil(([IRCv3RedactEvent eventWithParameters:@[@"#silicon", @"bad id"]]));

	XCTAssertEqualObjects(IRCv3RedactCommandLine(@"#silicon", @"abc123", nil), @"REDACT #silicon abc123");
	XCTAssertEqualObjects(IRCv3RedactCommandLine(@"#silicon", @"abc123", @" typo "), @"REDACT #silicon abc123 :typo");
	XCTAssertNil(IRCv3RedactCommandLine(@"#silicon", @"abc123", @"bad\r\nQUIT"));
	XCTAssertNil(IRCv3RedactCommandLine(@"#silicon", @":abc", nil));

	XCTAssertEqualObjects(IRCv3RedactionPlaceholderText(@"bob", @"bob", nil), @"Message deleted by bob");
	XCTAssertEqualObjects(IRCv3RedactionPlaceholderText(@"ana", @"bob", @"spam"), @"Message removed by ana. Reason: spam");
	XCTAssertEqualObjects(IRCv3RedactionPlaceholderText(@"bob", nil, nil), @"Message deleted by bob");
	XCTAssertEqualObjects(IRCv3RedactionPlaceholderText(nil, nil, nil), @"Message deleted");
}

- (void)testRedactFailureDescription
{
	XCTAssertTrue([IRCv3RedactFailureDescription(@"REDACT_FORBIDDEN", @"You are not authorized to delete this message") hasPrefix:@"The message was not deleted: the server does not allow you to delete it."]);
	XCTAssertTrue([IRCv3RedactFailureDescription(@"redact_window_expired", nil) containsString:@"too old"]);
	XCTAssertTrue([IRCv3RedactFailureDescription(@"UNKNOWN_MSGID", nil) containsString:@"no longer knows"]);
	XCTAssertTrue([IRCv3RedactFailureDescription(@"INVALID_TARGET", nil) containsString:@"cannot be deleted in this conversation"]);

	/* Unknown codes keep the server's text; never the raw code or message id. */
	XCTAssertEqualObjects(IRCv3RedactFailureDescription(@"SOMETHING_NEW", @" Try later "), @"The message was not deleted: Try later");
	XCTAssertEqualObjects(IRCv3RedactFailureDescription(@"SOMETHING_NEW", nil), @"The message was not deleted.");
}

- (void)testRedactionTrackerBoundsAndRename
{
	IRCv3RedactionTracker *tracker = [[IRCv3RedactionTracker alloc] initWithCapacityPerTarget:2];

	XCTAssertTrue([tracker recordRedactionOfMessageIdentifier:@"m1" inTarget:@"#Dev" redactedBy:@"bob" reason:nil]);
	XCTAssertFalse([tracker recordRedactionOfMessageIdentifier:@"m1" inTarget:@"#dev" redactedBy:@"bob" reason:nil]);
	XCTAssertTrue([tracker recordRedactionOfMessageIdentifier:@"m2" inTarget:@"#dev" redactedBy:@"ana" reason:@"spam"]);
	XCTAssertTrue([tracker recordRedactionOfMessageIdentifier:@"m3" inTarget:@"#dev" redactedBy:nil reason:nil]);

	XCTAssertFalse([tracker hasRedactionForMessageIdentifier:@"m1" inTarget:@"#dev"]);
	XCTAssertTrue([tracker hasRedactionForMessageIdentifier:@"m3" inTarget:@"#DEV"]);

	NSArray *redactions = [tracker redactionsInTarget:@"#dev"];
	XCTAssertEqual(redactions.count, 2u);
	XCTAssertEqualObjects(redactions[0], (@{@"msgid": @"m2", @"by": @"ana", @"reason": @"spam"}));
	XCTAssertEqualObjects(redactions[1], (@{@"msgid": @"m3"}));

	[tracker renameTarget:@"#dev" to:@"#silicon"];
	XCTAssertEqual([tracker redactionsInTarget:@"#dev"].count, 0u);
	XCTAssertTrue([tracker hasRedactionForMessageIdentifier:@"m2" inTarget:@"#silicon"]);

	[tracker clearTarget:@"#silicon"];
	XCTAssertEqual([tracker redactionsInTarget:@"#silicon"].count, 0u);
}

#pragma mark - Block 7: draft/channel-rename, account-registration, channel-context, pre-away

- (void)testRenameEventParsing
{
	IRCv3RenameEvent *event = [IRCv3RenameEvent eventWithParameters:@[@"#textual-dev", @"#silicon", @"Project renamed"]];
	XCTAssertEqualObjects(event.oldChannelName, @"#textual-dev");
	XCTAssertEqualObjects(event.channelName, @"#silicon");
	XCTAssertEqualObjects(event.reason, @"Project renamed");

	XCTAssertNil(([IRCv3RenameEvent eventWithParameters:@[@"#a", @"#b"]].reason));
	XCTAssertNil(([IRCv3RenameEvent eventWithParameters:@[@"#only"]]));
	XCTAssertNil(([IRCv3RenameEvent eventWithParameters:@[@"#a", @"bad name"]]));
}

- (void)testAccountRegistration
{
	IRCv3AccountRegistrationCapability *capability = [IRCv3AccountRegistrationCapability capabilityWithValue:@"before-connect,email-required,custom-account-name"];
	XCTAssertTrue(capability.beforeConnect);
	XCTAssertTrue(capability.emailRequired);
	XCTAssertTrue(capability.customAccountName);
	XCTAssertFalse([IRCv3AccountRegistrationCapability capabilityWithValue:@""].emailRequired);

	IRCv3AccountRegistrationReply *reply = [IRCv3AccountRegistrationReply replyWithCommand:@"REGISTER"
																			   parameters:@[@"VERIFICATION_REQUIRED", @"Haa", @"Check your email"]];
	XCTAssertEqual(reply.kind, IRCv3AccountRegistrationReplyKindVerificationRequired);
	XCTAssertEqualObjects(reply.accountName, @"Haa");
	XCTAssertEqualObjects(reply.message, @"Check your email");

	XCTAssertEqual(([IRCv3AccountRegistrationReply replyWithCommand:@"register" parameters:@[@"success", @"Haa"]].kind),
				   IRCv3AccountRegistrationReplyKindRegistered);
	XCTAssertEqual(([IRCv3AccountRegistrationReply replyWithCommand:@"VERIFY" parameters:@[@"SUCCESS", @"Haa", @"ok"]].kind),
				   IRCv3AccountRegistrationReplyKindVerified);
	XCTAssertNil(([IRCv3AccountRegistrationReply replyWithCommand:@"VERIFY" parameters:@[@"VERIFICATION_REQUIRED", @"Haa"]]));
	XCTAssertNil(([IRCv3AccountRegistrationReply replyWithCommand:@"REGISTER" parameters:@[@"SUCCESS"]]));

	XCTAssertEqualObjects(IRCv3RegisterCommandLine(@"Haa", @"haa@example.com", @"correct horse"),
						  @"REGISTER Haa haa@example.com :correct horse");
	XCTAssertEqualObjects(IRCv3RegisterCommandLine(@"*", nil, @"pw"), @"REGISTER * * :pw");
	XCTAssertNil(IRCv3RegisterCommandLine(@"Haa", @"not-an-email", @"pw"));
	XCTAssertNil(IRCv3RegisterCommandLine(@"Haa Bad", nil, @"pw"));
	XCTAssertNil(IRCv3RegisterCommandLine(@"Haa", nil, @"pw\r\nQUIT"));
	XCTAssertNil(IRCv3RegisterCommandLine(@"Haa", nil, @""));

	XCTAssertEqualObjects(IRCv3VerifyCommandLine(@"Haa", @" 4F7-K2Q "), @"VERIFY Haa 4F7-K2Q");
	XCTAssertNil(IRCv3VerifyCommandLine(@"Haa", @"two words"));
}

- (void)testChannelContextAndPreAway
{
	XCTAssertEqualObjects((IRCv3ChannelContextFromTags(@{@"+draft/channel-context": @"#silicon"}, nil)), @"#silicon");
	XCTAssertEqualObjects((IRCv3ChannelContextFromTags(@{@"+draft/channel-context": @"!chan"}, @[@"!"])), @"!chan");
	XCTAssertNil((IRCv3ChannelContextFromTags(@{@"+draft/channel-context": @"nick"}, nil)));
	XCTAssertNil((IRCv3ChannelContextFromTags(@{@"+draft/channel-context": @"#"}, nil)));
	XCTAssertNil(IRCv3ChannelContextFromTags(@{}, nil));
	XCTAssertNil(IRCv3ChannelContextFromTags(nil, nil));

	XCTAssertEqualObjects(IRCv3AwayMessageToRestoreOnReconnect(YES, YES, @" Lunch "), @"Lunch");
	XCTAssertNil(IRCv3AwayMessageToRestoreOnReconnect(NO, YES, @"Lunch"));
	XCTAssertNil(IRCv3AwayMessageToRestoreOnReconnect(YES, NO, @"Lunch"));
	XCTAssertNil(IRCv3AwayMessageToRestoreOnReconnect(YES, YES, @"  "));
	XCTAssertNil(IRCv3AwayMessageToRestoreOnReconnect(YES, YES, @"bad\nline"));

	/* Failed reconnect attempts before 001 must not wipe the pending away message */
	NSString *pending = IRCv3NextAwayCommentToRestoreOnDisconnect(YES, YES, YES, @"Lunch", nil);
	XCTAssertEqualObjects(pending, @"Lunch");
	XCTAssertEqualObjects(IRCv3NextAwayCommentToRestoreOnDisconnect(YES, NO, NO, @"Lunch", pending), @"Lunch");
	XCTAssertNil(IRCv3NextAwayCommentToRestoreOnDisconnect(NO, NO, NO, @"Lunch", pending));
	XCTAssertNil(IRCv3NextAwayCommentToRestoreOnDisconnect(YES, YES, NO, @"Lunch", pending));
	XCTAssertNil(IRCv3NextAwayCommentToRestoreOnDisconnect(YES, NO, NO, @"Lunch", @"bad\r\n"));
}

#pragma mark - Block 8: chat history on join

- (void)testPlaybackOrChatHistoryForMissedMessages
{
	/* No playback capability: never playback. */
	XCTAssertFalse(IRCv3UsesPlaybackForMissedMessages(NO, NO, NO));
	XCTAssertFalse(IRCv3UsesPlaybackForMissedMessages(NO, YES, NO));
	XCTAssertFalse(IRCv3UsesPlaybackForMissedMessages(NO, YES, YES));

	/* Playback only (bouncer without CHATHISTORY): playback. */
	XCTAssertTrue(IRCv3UsesPlaybackForMissedMessages(YES, NO, NO));
	XCTAssertTrue(IRCv3UsesPlaybackForMissedMessages(YES, NO, YES));

	/* Real ZNC keeps its playback module even if CHATHISTORY is offered. */
	XCTAssertTrue(IRCv3UsesPlaybackForMissedMessages(YES, YES, YES));

	/* Ergo: emulated znc.in/playback plus CHATHISTORY, not ZNC: CHATHISTORY. */
	XCTAssertFalse(IRCv3UsesPlaybackForMissedMessages(YES, YES, NO));
}

- (void)testChatHistoryEventParameters
{
	XCTAssertEqualObjects(IRCv3ChatHistoryEventParameters(@"JOIN", @[@"#ergo", @"*", @"Real Name"], @"#ergo"), (@[@"#ergo", @"*", @"Real Name"]));
	XCTAssertEqualObjects(IRCv3ChatHistoryEventParameters(@"part", @[@"#ergo", @"bye"], @"#ergo"), (@[@"#ergo", @"bye"]));

	/* QUIT and NICK carry no channel: the batch target goes first. */
	XCTAssertEqualObjects(IRCv3ChatHistoryEventParameters(@"QUIT", @[@"Ping timeout"], @"#ergo"), (@[@"#ergo", @"Ping timeout"]));
	XCTAssertEqualObjects(IRCv3ChatHistoryEventParameters(@"QUIT", @[], @"#ergo"), (@[@"#ergo"]));
	XCTAssertEqualObjects(IRCv3ChatHistoryEventParameters(@"NICK", @[@"newnick"], @"#ergo"), (@[@"#ergo", @"newnick"]));
	XCTAssertNil(IRCv3ChatHistoryEventParameters(@"NICK", @[], @"#ergo"));
	XCTAssertNil(IRCv3ChatHistoryEventParameters(@"QUIT", @[@"bye"], @""));

	/* Messages are not events. */
	XCTAssertNil(IRCv3ChatHistoryEventParameters(@"PRIVMSG", @[@"#ergo", @"hello"], @"#ergo"));
	XCTAssertNil(IRCv3ChatHistoryEventParameters(@"TAGMSG", @[@"#ergo"], @"#ergo"));

	XCTAssertTrue(IRCv3ChatHistoryIsHistServMessage(@"HistServ"));
	XCTAssertTrue(IRCv3ChatHistoryIsHistServMessage(@"histserv"));
	XCTAssertFalse(IRCv3ChatHistoryIsHistServMessage(@"mhtrtc"));
	XCTAssertFalse(IRCv3ChatHistoryIsHistServMessage(nil));
}

- (void)testChatHistoryJoinReference
{
	XCTAssertEqualObjects(IRCv3ChatHistoryJoinReference(NO, 0), @"*");
	XCTAssertEqualObjects(IRCv3ChatHistoryJoinReference(NO, 1797384000), @"*");
	XCTAssertEqualObjects(IRCv3ChatHistoryJoinReference(YES, 0), @"*");
	XCTAssertEqualObjects(IRCv3ChatHistoryJoinReference(YES, -5), @"*");

	/* 2026-12-16T00:00:00Z */
	XCTAssertEqualObjects(IRCv3ChatHistoryJoinReference(YES, 1797379200), @"timestamp=2026-12-16T00:00:00.000Z");

	IRCv3ChatHistoryRequest *request =
	[IRCv3ChatHistoryRequest latestRequestForTarget:@"#ergo"
										  reference:IRCv3ChatHistoryJoinReference(NO, 0)
											  limit:IRCv3ChatHistoryDefaultLimit
									 serverMaxLimit:0];
	XCTAssertEqualObjects(request.arguments, (@[@"LATEST", @"#ergo", @"*", @"50"]));
}

#pragma mark - Block 8: membership event visibility

- (void)testMembershipEventVisibility
{
	NSTimeInterval now = 10000.0;

	XCTAssertTrue(IRCShouldShowMembershipEvent(IRCMembershipEventVisibilityAll, 0, now, 3600, NO));
	XCTAssertFalse(IRCShouldShowMembershipEvent(IRCMembershipEventVisibilityNone, now - 1, now, 3600, YES));

	XCTAssertFalse(IRCShouldShowMembershipEvent(IRCMembershipEventVisibilityActivePeople, 0, now, 3600, NO));
	XCTAssertTrue(IRCShouldShowMembershipEvent(IRCMembershipEventVisibilityActivePeople, now - 60, now, 3600, NO));
	XCTAssertTrue(IRCShouldShowMembershipEvent(IRCMembershipEventVisibilityActivePeople, now - 3600, now, 3600, NO));
	XCTAssertFalse(IRCShouldShowMembershipEvent(IRCMembershipEventVisibilityActivePeople, now - 3601, now, 3600, NO));
	XCTAssertTrue(IRCShouldShowMembershipEvent(IRCMembershipEventVisibilityActivePeople, 0, now, 3600, YES));

	/* Window 0 falls back to the default hour */
	XCTAssertTrue(IRCShouldShowMembershipEvent(IRCMembershipEventVisibilityActivePeople, now - 1800, now, 0, NO));
}

- (void)testSpeakerActivityTracker
{
	IRCSpeakerActivityTracker *tracker = [[IRCSpeakerActivityTracker alloc] initWithCapacityPerTarget:2];

	[tracker recordActivityForNickname:@"Ana" inTarget:@"#Madrid" atTime:100];
	[tracker recordActivityForNickname:@"bob" inTarget:@"#madrid" atTime:200];
	XCTAssertEqual([tracker lastActivityForNickname:@"ANA" inTarget:@"#madrid"], 100.0);
	XCTAssertEqual([tracker lastActivityForNickname:@"carol" inTarget:@"#madrid"], 0.0);

	/* Capacity 2: the least recently active (Ana) is dropped */
	[tracker recordActivityForNickname:@"carol" inTarget:@"#madrid" atTime:300];
	XCTAssertEqual([tracker lastActivityForNickname:@"ana" inTarget:@"#madrid"], 0.0);
	XCTAssertEqual([tracker lastActivityForNickname:@"bob" inTarget:@"#madrid"], 200.0);

	[tracker renameNickname:@"bob" to:@"Bobby"];
	XCTAssertEqual([tracker lastActivityForNickname:@"bob" inTarget:@"#madrid"], 0.0);
	XCTAssertEqual([tracker lastActivityForNickname:@"bobby" inTarget:@"#madrid"], 200.0);

	[tracker renameTarget:@"#madrid" to:@"#madrid2"];
	XCTAssertEqual([tracker lastActivityForNickname:@"carol" inTarget:@"#madrid2"], 300.0);

	[tracker clearTarget:@"#madrid2"];
	XCTAssertEqual([tracker lastActivityForNickname:@"carol" inTarget:@"#madrid2"], 0.0);
}

#pragma mark - Block 8: connection indicator

- (void)testConnectionIndicator
{
	XCTAssertEqual(IRCConnectionIndicatorStateMake(YES, YES, YES, YES), IRCConnectionIndicatorStateConnected);
	XCTAssertEqual(IRCConnectionIndicatorStateMake(NO, YES, YES, NO), IRCConnectionIndicatorStateConnecting);
	XCTAssertEqual(IRCConnectionIndicatorStateMake(NO, NO, YES, YES), IRCConnectionIndicatorStateReconnecting);
	XCTAssertEqual(IRCConnectionIndicatorStateMake(NO, NO, NO, YES), IRCConnectionIndicatorStateFailed);
	XCTAssertEqual(IRCConnectionIndicatorStateMake(NO, NO, NO, NO), IRCConnectionIndicatorStateDisconnected);

	NSSet *symbols = [NSSet setWithArray:@[IRCConnectionIndicatorSymbolName(IRCConnectionIndicatorStateConnected),
										   IRCConnectionIndicatorSymbolName(IRCConnectionIndicatorStateConnecting),
										   IRCConnectionIndicatorSymbolName(IRCConnectionIndicatorStateReconnecting),
										   IRCConnectionIndicatorSymbolName(IRCConnectionIndicatorStateFailed),
										   IRCConnectionIndicatorSymbolName(IRCConnectionIndicatorStateDisconnected)]];
	XCTAssertEqual(symbols.count, 5u);

	XCTAssertEqualObjects(IRCConnectionIndicatorDescription(IRCConnectionIndicatorStateConnected, YES, nil), @"Connected \u00B7 TLS");
	XCTAssertEqualObjects(IRCConnectionIndicatorDescription(IRCConnectionIndicatorStateConnected, NO, nil), @"Connected \u00B7 Not encrypted");
	XCTAssertEqualObjects(IRCConnectionIndicatorDescription(IRCConnectionIndicatorStateConnecting, YES, nil), @"Connecting\u2026");
	XCTAssertEqualObjects(IRCConnectionIndicatorDescription(IRCConnectionIndicatorStateFailed, NO, @" Login rejected (465) "), @"Not reconnecting: Login rejected (465)");
	XCTAssertEqualObjects(IRCConnectionIndicatorDescription(IRCConnectionIndicatorStateFailed, NO, nil), @"Not reconnecting");
	XCTAssertEqualObjects(IRCConnectionIndicatorDescription(IRCConnectionIndicatorStateDisconnected, YES, nil), @"Disconnected");
}

#pragma mark - Block 8: mentions

- (void)testMentionStore
{
	IRCMentionStore *store = [[IRCMentionStore alloc] initWithCapacity:3];
	NSDate *date = [NSDate dateWithTimeIntervalSince1970:1797379200];

	XCTAssertNotNil([store recordMentionFromSender:@"carlota45" clientIdentifier:@"c1" serverLabel:@"hispano" targetName:@"#madrid" isPrivateConversation:NO text:@"Dalboz ¿sigues por aquí?" date:date]);
	XCTAssertNotNil([store recordMentionFromSender:@"tiresi-as" clientIdentifier:@"c1" serverLabel:@"hispano" targetName:@"tiresi-as" isPrivateConversation:YES text:@"prueba 2" date:date]);
	XCTAssertNotNil([store recordMentionFromSender:@"someone" clientIdentifier:@"c2" serverLabel:@"libera" targetName:@"#textual" isPrivateConversation:NO text:@"ping Dalboz" date:date]);
	XCTAssertNil([store recordMentionFromSender:@"x" clientIdentifier:@"c2" serverLabel:@"libera" targetName:@"#textual" isPrivateConversation:NO text:@"" date:date]);

	XCTAssertEqual(store.unreadCount, 3u);
	XCTAssertEqualObjects([store mentionsMatchingFilter:nil unreadOnly:NO].firstObject.senderNickname, @"someone");

	/* Capacity 3: the oldest is dropped */
	[store recordMentionFromSender:@"ana" clientIdentifier:@"c1" serverLabel:@"hispano" targetName:@"#madrid" isPrivateConversation:NO text:@"hola Dalboz" date:date];
	XCTAssertEqual([store mentionsMatchingFilter:nil unreadOnly:NO].count, 3u);
	XCTAssertEqual([store mentionsMatchingFilter:@"carlota" unreadOnly:NO].count, 0u);

	XCTAssertEqual([store mentionsMatchingFilter:@"LIBERA" unreadOnly:NO].count, 1u);
	XCTAssertEqual([store mentionsMatchingFilter:@"aqui" unreadOnly:NO].count, 0u);

	[store markReadForClientIdentifier:@"c1" targetName:@"#MADRID"];
	XCTAssertEqual(store.unreadCount, 2u);
	XCTAssertEqual([store mentionsMatchingFilter:nil unreadOnly:YES].count, 2u);

	[store markAllRead];
	XCTAssertEqual(store.unreadCount, 0u);

	[store removeAll];
	XCTAssertEqual([store mentionsMatchingFilter:nil unreadOnly:NO].count, 0u);
}

@end
