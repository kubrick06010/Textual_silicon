@import XCTest;

#import "IRCMessage.h"
#import "IRCPrefix.h"

@interface IRCMessageTests : XCTestCase
@end

@implementation IRCMessageTests

- (void)testParsesUserPrefixCommandAndTrailingParameter
{
	IRCMessage *message = [[IRCMessage alloc] initWithLine:@":nick!user@example.com PRIVMSG #textual :hello world"];

	XCTAssertNotNil(message);
	XCTAssertEqualObjects(message.command, @"PRIVMSG");
	XCTAssertEqual(message.commandNumeric, 0U);
	XCTAssertEqualObjects(message.senderNickname, @"nick");
	XCTAssertEqualObjects(message.senderUsername, @"user");
	XCTAssertEqualObjects(message.senderAddress, @"example.com");
	XCTAssertEqualObjects(message.params, (@[@"#textual", @"hello world"]));
	XCTAssertEqualObjects(message.sequence, @"hello world");
}

- (void)testNormalizesTextCommandToUppercase
{
	IRCMessage *message = [[IRCMessage alloc] initWithLine:@":irc.example.net notice nick :maintenance"];

	XCTAssertEqualObjects(message.command, @"NOTICE");
	XCTAssertTrue(message.senderIsServer);
	XCTAssertEqualObjects(message.senderNickname, @"irc.example.net");
}

- (void)testParsesNumericCommand
{
	IRCMessage *message = [[IRCMessage alloc] initWithLine:@":irc.example.net 001 nick :Welcome"];

	XCTAssertEqualObjects(message.command, @"001");
	XCTAssertEqual(message.commandNumeric, 1U);
	XCTAssertEqualObjects([message paramAt:0], @"nick");
	XCTAssertEqualObjects([message paramAt:1], @"Welcome");
}

- (void)testParsesAndUnescapesIRCv3MessageTags
{
	IRCMessage *message = [[IRCMessage alloc] initWithLine:@"@example=value\\swith\\sspaces;escaped=\\\\s;trail=end\\\\;msgid=abc-123;label=ts9;account=alice;bot;flag :server.example NOTICE * :hello"];

	XCTAssertEqualObjects(message.messageTags[@"example"], @"value with spaces");
	XCTAssertEqualObjects(message.messageTags[@"escaped"], @"\\s");
	XCTAssertEqualObjects(message.messageTags[@"trail"], @"end\\");
	XCTAssertEqualObjects(message.messageIdentifier, @"abc-123");
	XCTAssertEqualObjects(message.messageLabel, @"ts9");
	XCTAssertEqualObjects(message.senderAccountName, @"alice");
	XCTAssertTrue(message.senderIsBot);
	XCTAssertNotNil(message.messageTags[@"flag"]);
}

- (void)testSequenceFromIndexJoinsRemainingParameters
{
	IRCMessage *message = [[IRCMessage alloc] initWithLine:@":server.example COMMAND one two :three four"];

	XCTAssertEqualObjects([message sequence:0], @"one two three four");
	XCTAssertEqualObjects([message sequence:2], @"three four");
	XCTAssertEqualObjects([message sequence:99], @"");
}

- (void)testOutOfBoundsParameterReturnsEmptyString
{
	IRCMessage *message = [[IRCMessage alloc] initWithLine:@":server.example PING token"];

	XCTAssertEqualObjects([message paramAt:99], @"");
}

- (void)testRejectsMissingCommand
{
	XCTAssertNil([[IRCMessage alloc] initWithLine:@":server.example"]);
	XCTAssertNil([[IRCMessage alloc] initWithLine:@"@tag=value :server.example"]);
}

- (void)testPreservesEmptyTrailingParameter
{
	IRCMessage *message = [[IRCMessage alloc] initWithLine:@":server.example PING :"];

	XCTAssertEqual(message.paramsCount, 1U);
	XCTAssertEqualObjects([message paramAt:0], @"");
}

- (void)testParsesIRCv3ReplyAndReactionClientTags
{
	IRCMessage *reply = [[IRCMessage alloc] initWithLine:@"@msgid=m-200;+reply=m-100 :alice!u@h PRIVMSG #textual :Agreed!"];
	XCTAssertNotNil(reply);
	XCTAssertEqualObjects(reply.messageIdentifier, @"m-200");
	XCTAssertEqualObjects(reply.replyToMessageIdentifier, @"m-100");
	XCTAssertNil(reply.reactionValue);

	IRCMessage *draftReply = [[IRCMessage alloc] initWithLine:@"@+draft/reply=m-99 :bob!u@h PRIVMSG #textual :Legacy draft tag"];
	XCTAssertEqualObjects(draftReply.replyToMessageIdentifier, @"m-99");

	IRCMessage *reaction = [[IRCMessage alloc] initWithLine:@"@+draft/react=\U0001F680;+reply=m-100 :alice!u@h TAGMSG #textual"];
	XCTAssertNotNil(reaction);
	XCTAssertEqualObjects(reaction.command, @"TAGMSG");
	XCTAssertEqualObjects(reaction.replyToMessageIdentifier, @"m-100");
	XCTAssertEqualObjects(reaction.reactionValue, @"\U0001F680");
}

@end
