/* *********************************************************************
 *                  _____         _               _
 *                 |_   _|____  _| |_ _   _  __ _| |
 *                   | |/ _ \ \/ / __| | | |/ _` | |
 *                   | |  __/>  <| |_| |_| | (_| | |
 *                   |_|\___/_/\_\\__|\__,_|\__,_|_|
 *
 * Copyright (c) 2026 Textual Silicon contributors.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 *
 *  * Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 *  * Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *  * Neither the name of Textual Silicon nor the names of its contributors
 *    may be used to endorse or promote products derived from this software
 *    without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 *********************************************************************** */

#import "../Headers/IRCv3Core.h"
#import <CommonCrypto/CommonCrypto.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>
#import <time.h>

NS_ASSUME_NONNULL_BEGIN

NSTimeInterval const IRCv3LabeledResponseDefaultTimeoutInterval = 30.0;
NSUInteger const IRCv3MessageDeduplicatorDefaultCapacityPerTarget = 1000;
NSUInteger const IRCv3ChatHistoryDefaultLimit = 50;

#pragma mark - IRCv3 Message Tags

NSString *IRCv3EncodeMessageTagValue(NSString *value)
{
	NSCParameterAssert(value != nil);

	NSUInteger length = value.length;

	if (length == 0) {
		return @"";
	}

	NSMutableString *encoded = [NSMutableString stringWithCapacity:length];

	for (NSUInteger i = 0; i < length; i++) {
		unichar c = [value characterAtIndex:i];

		switch (c) {
			case '\\':
				[encoded appendString:@"\\\\"];
				break;
			case ';':
				[encoded appendString:@"\\:"];
				break;
			case ' ':
				[encoded appendString:@"\\s"];
				break;
			case '\r':
				[encoded appendString:@"\\r"];
				break;
			case '\n':
				[encoded appendString:@"\\n"];
				break;
			default:
				CFStringAppendCharacters((CFMutableStringRef)encoded, &c, 1);
				break;
		}
	}

	return [encoded copy];
}

NSString *IRCv3DecodeMessageTagValue(NSString *value)
{
	NSCParameterAssert(value != nil);

	NSUInteger length = value.length;

	if (length == 0) {
		return @"";
	}

	NSMutableString *decoded = [NSMutableString stringWithCapacity:length];

	for (NSUInteger i = 0; i < length; i++) {
		unichar c = [value characterAtIndex:i];

		if (c != '\\') {
			CFStringAppendCharacters((CFMutableStringRef)decoded, &c, 1);
			continue;
		}

		/* Per IRCv3 message-tags spec: a lone trailing backslash MUST be dropped. */
		if ((i + 1) >= length) {
			break;
		}

		i += 1;
		unichar escaped = [value characterAtIndex:i];

		switch (escaped) {
			case ':':
				[decoded appendString:@";"];
				break;
			case 's':
				[decoded appendString:@" "];
				break;
			case '\\':
				[decoded appendString:@"\\"];
				break;
			case 'r':
				[decoded appendString:@"\r"];
				break;
			case 'n':
				[decoded appendString:@"\n"];
				break;
			default:
				/* Per IRCv3 message-tags spec: unknown escape sequences drop the backslash. */
				CFStringAppendCharacters((CFMutableStringRef)decoded, &escaped, 1);
				break;
		}
	}

	return [decoded copy];
}

static BOOL IRCv3IsKeyNameChar(unichar c)
{
	return ((c >= 'A' && c <= 'Z') ||
			(c >= 'a' && c <= 'z') ||
			(c >= '0' && c <= '9') ||
			c == '-');
}

static BOOL IRCv3IsVendorChar(unichar c)
{
	return (IRCv3IsKeyNameChar(c) || c == '.');
}

BOOL IRCv3IsValidMessageTagKey(NSString *key)
{
	if (key.length == 0) {
		return NO;
	}

	NSUInteger index = 0;
	NSUInteger length = key.length;

	/* Optional client-only prefix '+' */
	if ([key characterAtIndex:index] == '+') {
		index += 1;

		if (index >= length) {
			return NO;
		}
	}

	/* Optional vendor prefix '<vendor>/' */
	NSRange slashRange = [key rangeOfString:@"/" options:0 range:NSMakeRange(index, length - index)];

	if (slashRange.location != NSNotFound) {
		NSUInteger vendorLength = (slashRange.location - index);

		if (vendorLength == 0) {
			return NO;
		}

		for (NSUInteger i = index; i < slashRange.location; i++) {
			if (IRCv3IsVendorChar([key characterAtIndex:i]) == NO) {
				return NO;
			}
		}

		index = (slashRange.location + 1);

		if (index >= length) {
			return NO;
		}
	}

	/* Key name must be non-empty [A-Za-z0-9-]+ */
	for (NSUInteger i = index; i < length; i++) {
		if (IRCv3IsKeyNameChar([key characterAtIndex:i]) == NO) {
			return NO;
		}
	}

	return YES;
}

NSString * _Nullable IRCv3FormatMessageTags(NSDictionary<NSString *, NSString *> *tags)
{
	if (tags.count == 0) {
		return nil;
	}

	NSArray<NSString *> *sortedKeys =
	[tags.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
		return [a compare:b options:NSLiteralSearch];
	}];

	NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:sortedKeys.count];

	for (NSString *key in sortedKeys) {
		if ([key isKindOfClass:[NSString class]] == NO || IRCv3IsValidMessageTagKey(key) == NO) {
			continue;
		}

		id rawValue = tags[key];

		if ([rawValue isKindOfClass:[NSString class]] == NO) {
			continue;
		}

		NSString *stringValue = (NSString *)rawValue;

		if (stringValue.length == 0) {
			[parts addObject:key];
		} else {
			NSString *encodedValue = IRCv3EncodeMessageTagValue(stringValue);
			[parts addObject:[NSString stringWithFormat:@"%@=%@", key, encodedValue]];
		}
	}

	if (parts.count == 0) {
		return nil;
	}

	return [@"@" stringByAppendingString:[parts componentsJoinedByString:@";"]];
}

NSString * _Nullable IRCv3PrependMessageTagsToLine(NSDictionary<NSString *, NSString *> * _Nullable tags, NSString *line)
{
	if (line.length == 0) {
		return nil;
	}

	if ([line rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]].location != NSNotFound) {
		return nil;
	}

	if (tags.count == 0) {
		return [line copy];
	}

	NSString *formattedTags = IRCv3FormatMessageTags(tags);

	if (formattedTags == nil) {
		return [line copy];
	}

	if ([line hasPrefix:@"@"]) {
		NSRange firstSpace = [line rangeOfString:@" "];

		if (firstSpace.location == NSNotFound || (firstSpace.location + 1) >= line.length) {
			return nil;
		}

		if (firstSpace.location == 1) {
			return [NSString stringWithFormat:@"%@%@", formattedTags, [line substringFromIndex:1]];
		}

		return [NSString stringWithFormat:@"%@;%@", formattedTags, [line substringFromIndex:1]];
	}

	return [NSString stringWithFormat:@"%@ %@", formattedTags, line];
}

#pragma mark - IRCv3 CAP 302 Negotiation

@interface IRCv3CapabilityToken ()
@property (nonatomic, copy, readwrite) NSString *rawToken;
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy, readwrite, nullable) NSString *value;
@property (nonatomic, assign, readwrite) BOOL isDisable;
@property (nonatomic, assign, readwrite) BOOL requiresAck;
@property (nonatomic, assign, readwrite) BOOL isSticky;
@end

@implementation IRCv3CapabilityToken

+ (nullable instancetype)tokenFromRawString:(NSString *)rawToken
{
	if (rawToken.length == 0) {
		return nil;
	}

	NSString *trimmed = [rawToken stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

	if (trimmed.length == 0) {
		return nil;
	}

	BOOL isDisable = NO;
	BOOL requiresAck = NO;
	BOOL isSticky = NO;

	NSUInteger index = 0;
	NSUInteger length = trimmed.length;

	while (index < length) {
		unichar c = [trimmed characterAtIndex:index];

		if (c == '-') {
			isDisable = YES;
			index += 1;
		} else if (c == '~') {
			requiresAck = YES;
			index += 1;
		} else if (c == '=') {
			isSticky = YES;
			index += 1;
		} else {
			break;
		}
	}

	if (index >= length) {
		return nil;
	}

	NSString *remainder = [trimmed substringFromIndex:index];
	NSRange equalRange = [remainder rangeOfString:@"="];

	NSString *name = nil;
	NSString *value = nil;

	if (equalRange.location == NSNotFound) {
		name = remainder;
	} else {
		name = [remainder substringToIndex:equalRange.location];
		value = [remainder substringFromIndex:(equalRange.location + 1)];
	}

	if (name.length == 0) {
		return nil;
	}

	IRCv3CapabilityToken *token = [IRCv3CapabilityToken new];
	token.rawToken = trimmed;
	token.name = name;
	token.value = value;
	token.isDisable = isDisable;
	token.requiresAck = requiresAck;
	token.isSticky = isSticky;

	return token;
}

- (nullable NSArray<NSString *> *)commaSeparatedOptions
{
	if (self.value.length == 0) {
		return nil;
	}

	NSArray<NSString *> *rawOptions = [self.value componentsSeparatedByString:@","];
	NSMutableArray<NSString *> *options = [NSMutableArray arrayWithCapacity:rawOptions.count];

	for (NSString *option in rawOptions) {
		if (option.length > 0) {
			[options addObject:option];
		}
	}

	return (options.count > 0) ? [options copy] : nil;
}

@end

@interface IRCv3CapEvent ()
@property (nonatomic, assign, readwrite) IRCv3CapSubcommand subcommand;
@property (nonatomic, copy, readwrite) NSString *target;
@property (nonatomic, assign, readwrite) BOOL isMultilineContinuation;
@property (nonatomic, copy, readwrite) NSArray<IRCv3CapabilityToken *> *tokens;
@end

@implementation IRCv3CapEvent

+ (IRCv3CapSubcommand)_subcommandFromString:(NSString *)string
{
	if ([string caseInsensitiveCompare:@"LS"] == NSOrderedSame) {
		return IRCv3CapSubcommandLS;
	} else if ([string caseInsensitiveCompare:@"LIST"] == NSOrderedSame) {
		return IRCv3CapSubcommandLIST;
	} else if ([string caseInsensitiveCompare:@"ACK"] == NSOrderedSame) {
		return IRCv3CapSubcommandACK;
	} else if ([string caseInsensitiveCompare:@"NAK"] == NSOrderedSame) {
		return IRCv3CapSubcommandNAK;
	} else if ([string caseInsensitiveCompare:@"NEW"] == NSOrderedSame) {
		return IRCv3CapSubcommandNEW;
	} else if ([string caseInsensitiveCompare:@"DEL"] == NSOrderedSame) {
		return IRCv3CapSubcommandDEL;
	}

	return IRCv3CapSubcommandUnknown;
}

+ (nullable instancetype)eventWithParameters:(NSArray<NSString *> *)parameters
{
	if (parameters.count < 2) {
		return nil;
	}

	NSString *target = parameters[0];
	IRCv3CapSubcommand subcommand = [self _subcommandFromString:parameters[1]];

	if (subcommand == IRCv3CapSubcommandUnknown) {
		return nil;
	}

	BOOL isMultilineContinuation = NO;
	NSUInteger tokenStartIndex = 2;

	if ((subcommand == IRCv3CapSubcommandLS || subcommand == IRCv3CapSubcommandLIST) &&
		parameters.count >= 4 &&
		[parameters[2] isEqualToString:@"*"])
	{
		isMultilineContinuation = YES;
		tokenStartIndex = 3;
	}

	NSMutableArray<IRCv3CapabilityToken *> *tokens = [NSMutableArray array];

	for (NSUInteger i = tokenStartIndex; i < parameters.count; i++) {
		NSString *param = parameters[i];

		if (param.length == 0) {
			continue;
		}

		NSArray<NSString *> *parts = [param componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

		for (NSString *part in parts) {
			if (part.length == 0) {
				continue;
			}

			IRCv3CapabilityToken *token = [IRCv3CapabilityToken tokenFromRawString:part];

			if (token != nil) {
				[tokens addObject:token];
			}
		}
	}

	IRCv3CapEvent *event = [IRCv3CapEvent new];
	event.subcommand = subcommand;
	event.target = target;
	event.isMultilineContinuation = isMultilineContinuation;
	event.tokens = [tokens copy];

	return event;
}

@end

@interface IRCv3CapabilityNegotiator ()
@property (nonatomic, assign, readwrite) BOOL isPaused;
@property (nonatomic, assign, readwrite) BOOL isAwaitingLSFinalLine;
@property (nonatomic, assign, readwrite) BOOL isRegistrationCompleted;
@property (nonatomic, strong) NSMutableSet<NSString *> *advertisedSet;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *advertisedValues;
@property (nonatomic, strong) NSMutableArray<NSString *> *pendingQueue;
@end

@implementation IRCv3CapabilityNegotiator

- (instancetype)init
{
	if ((self = [super init])) {
		self.advertisedSet = [NSMutableSet set];
		self.advertisedValues = [NSMutableDictionary dictionary];
		self.pendingQueue = [NSMutableArray array];
	}

	return self;
}

- (void)reset
{
	@synchronized (self) {
		self.isPaused = NO;
		self.isAwaitingLSFinalLine = NO;
		self.isRegistrationCompleted = NO;
		[self.advertisedSet removeAllObjects];
		[self.advertisedValues removeAllObjects];
		[self.pendingQueue removeAllObjects];
	}
}

- (NSUInteger)pendingRequestCount
{
	@synchronized (self) {
		return self.pendingQueue.count;
	}
}

- (NSSet<NSString *> *)advertisedCapabilities
{
	@synchronized (self) {
		return [self.advertisedSet copy];
	}
}

- (NSDictionary<NSString *, NSString *> *)advertisedCapabilityValues
{
	@synchronized (self) {
		return [self.advertisedValues copy];
	}
}

- (void)recordAdvertisedToken:(IRCv3CapabilityToken *)token
{
	NSParameterAssert(token != nil);

	NSString *key = token.name.lowercaseString;

	if (key.length == 0) {
		return;
	}

	@synchronized (self) {
		[self.advertisedSet addObject:key];

		if (token.value != nil) {
			self.advertisedValues[key] = token.value;
		} else {
			[self.advertisedValues removeObjectForKey:key];
		}
	}
}

- (void)removeAdvertisedCapabilityNamed:(NSString *)capabilityName
{
	if (capabilityName.length == 0) {
		return;
	}

	NSString *key = capabilityName.lowercaseString;

	@synchronized (self) {
		[self.advertisedSet removeObject:key];
		[self.advertisedValues removeObjectForKey:key];

		for (NSInteger i = (NSInteger)self.pendingQueue.count - 1; i >= 0; i--) {
			if ([self.pendingQueue[(NSUInteger)i] caseInsensitiveCompare:capabilityName] == NSOrderedSame) {
				[self.pendingQueue removeObjectAtIndex:(NSUInteger)i];
			}
		}
	}
}

- (BOOL)isCapabilityAdvertised:(NSString *)capabilityName
{
	if (capabilityName.length == 0) {
		return NO;
	}

	@synchronized (self) {
		return [self.advertisedSet containsObject:capabilityName.lowercaseString];
	}
}

- (nullable NSString *)valueForAdvertisedCapability:(NSString *)capabilityName
{
	if (capabilityName.length == 0) {
		return nil;
	}

	@synchronized (self) {
		return self.advertisedValues[capabilityName.lowercaseString];
	}
}

- (void)beginLSResponseMultiline:(BOOL)isMultilineContinuation
{
	@synchronized (self) {
		self.isAwaitingLSFinalLine = isMultilineContinuation;
	}
}

- (void)enqueueRequestForCapabilityNamed:(NSString *)capabilityName
{
	if (capabilityName.length == 0) {
		return;
	}

	@synchronized (self) {
		for (NSString *existing in self.pendingQueue) {
			if ([existing caseInsensitiveCompare:capabilityName] == NSOrderedSame) {
				return;
			}
		}

		[self.pendingQueue addObject:[capabilityName copy]];
	}
}

- (nullable NSString *)dequeueNextCapabilityToRequest
{
	@synchronized (self) {
		if (self.isPaused || self.isAwaitingLSFinalLine || self.pendingQueue.count == 0) {
			return nil;
		}

		NSString *next = self.pendingQueue.firstObject;
		[self.pendingQueue removeObjectAtIndex:0];

		return next;
	}
}

- (BOOL)shouldSendCapEnd
{
	@synchronized (self) {
		return (self.isRegistrationCompleted == NO &&
				self.isPaused == NO &&
				self.isAwaitingLSFinalLine == NO &&
				self.pendingQueue.count == 0);
	}
}

- (void)markRegistrationCompleted
{
	@synchronized (self) {
		self.isRegistrationCompleted = YES;
		self.isAwaitingLSFinalLine = NO;
	}
}

- (void)pause
{
	@synchronized (self) {
		self.isPaused = YES;
	}
}

- (void)resume
{
	@synchronized (self) {
		self.isPaused = NO;
	}
}

@end

#pragma mark - IRCv3 Standard Replies

@interface IRCv3StandardReply ()
@property (nonatomic, assign, readwrite) IRCv3StandardReplyType type;
@property (nonatomic, copy, readwrite) NSString *typeString;
@property (nonatomic, copy, readwrite) NSString *command;
@property (nonatomic, copy, readwrite) NSString *code;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *context;
@property (nonatomic, copy, readwrite) NSString *descriptionText;
@end

@implementation IRCv3StandardReply

+ (nullable instancetype)replyWithCommand:(NSString *)replyTypeCommand
							   parameters:(NSArray<NSString *> *)parameters
{
	if (replyTypeCommand.length == 0 || parameters.count < 3) {
		return nil;
	}

	IRCv3StandardReplyType type = IRCv3StandardReplyTypeNote;
	NSString *typeString = nil;

	if ([replyTypeCommand caseInsensitiveCompare:@"FAIL"] == NSOrderedSame) {
		type = IRCv3StandardReplyTypeFail;
		typeString = @"FAIL";
	} else if ([replyTypeCommand caseInsensitiveCompare:@"WARN"] == NSOrderedSame) {
		type = IRCv3StandardReplyTypeWarn;
		typeString = @"WARN";
	} else if ([replyTypeCommand caseInsensitiveCompare:@"NOTE"] == NSOrderedSame) {
		type = IRCv3StandardReplyTypeNote;
		typeString = @"NOTE";
	} else {
		return nil;
	}

	NSString *command = parameters[0];
	NSString *code = parameters[1];
	NSString *descriptionText = parameters.lastObject;

	if (command.length == 0 || code.length == 0) {
		return nil;
	}

	NSArray<NSString *> *context = @[];

	if (parameters.count > 3) {
		context = [parameters subarrayWithRange:NSMakeRange(2, parameters.count - 3)];
	}

	IRCv3StandardReply *reply = [IRCv3StandardReply new];
	reply.type = type;
	reply.typeString = typeString;
	reply.command = command;
	reply.code = code;
	reply.context = context;
	reply.descriptionText = descriptionText;

	return reply;
}

- (NSString *)formattedDisplayString
{
	NSMutableString *header = [NSMutableString stringWithString:self.typeString];

	if ([self.command isEqualToString:@"*"]) {
		[header appendFormat:@" %@", self.code];
	} else {
		[header appendFormat:@" %@/%@", self.command, self.code];
	}

	if (self.context.count > 0) {
		[header appendFormat:@" (%@)", [self.context componentsJoinedByString:@" "]];
	}

	if (self.descriptionText.length > 0) {
		return [NSString stringWithFormat:@"[%@] %@", header, self.descriptionText];
	}

	return [NSString stringWithFormat:@"[%@]", header];
}

@end

#pragma mark - IRCv3 Labeled Response

@interface IRCv3LabeledResponse ()
@property (nonatomic, copy, readwrite) NSString *label;
@property (nonatomic, copy, readwrite) NSString *command;
@property (nonatomic, assign, readwrite) IRCv3LabeledResponseKind kind;
@property (nonatomic, copy, readwrite) NSArray *messages;
@end

@implementation IRCv3LabeledResponse
@end

@interface IRCv3PendingLabeledRequest : NSObject
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *command;
@property (nonatomic, assign) NSTimeInterval expiresAt;
@property (nonatomic, copy, nullable) IRCv3LabeledResponseHandler completion;
@end

@implementation IRCv3PendingLabeledRequest
@end

@interface IRCv3LabeledResponseTracker ()
@property (nonatomic, assign) uint64_t sequenceNumber;
@property (nonatomic, strong) NSMutableDictionary<NSString *, IRCv3PendingLabeledRequest *> *pendingByLabel;
@end

@implementation IRCv3LabeledResponseTracker

- (instancetype)init
{
	if ((self = [super init])) {
		self.pendingByLabel = [NSMutableDictionary dictionary];
	}

	return self;
}

- (NSUInteger)pendingRequestCount
{
	@synchronized (self) {
		return self.pendingByLabel.count;
	}
}

- (NSString *)registerRequestForCommand:(NSString *)command
								timeout:(NSTimeInterval)timeout
								 atTime:(NSTimeInterval)timestamp
							 completion:(nullable IRCv3LabeledResponseHandler)completion
{
	NSParameterAssert(command != nil);

	NSTimeInterval effectiveTimeout = (timeout > 0.0) ? timeout : IRCv3LabeledResponseDefaultTimeoutInterval;

	@synchronized (self) {
		self.sequenceNumber += 1;

		NSString *label = [NSString stringWithFormat:@"ts%llu", (unsigned long long)self.sequenceNumber];

		IRCv3PendingLabeledRequest *request = [IRCv3PendingLabeledRequest new];
		request.label = label;
		request.command = command;
		request.expiresAt = (timestamp + effectiveTimeout);
		request.completion = completion;

		self.pendingByLabel[label] = request;

		return label;
	}
}

- (BOOL)hasPendingRequestForLabel:(nullable NSString *)label
{
	if (label.length == 0) {
		return NO;
	}

	@synchronized (self) {
		return (self.pendingByLabel[label] != nil);
	}
}

- (void)discardPendingRequestForLabel:(NSString *)label
{
	(void)[self _takePendingRequestForLabel:label];
}

- (nullable IRCv3PendingLabeledRequest *)_takePendingRequestForLabel:(NSString *)label
{
	if (label.length == 0) {
		return nil;
	}

	@synchronized (self) {
		IRCv3PendingLabeledRequest *request = self.pendingByLabel[label];

		if (request != nil) {
			[self.pendingByLabel removeObjectForKey:label];
		}

		return request;
	}
}

- (BOOL)completeLabel:(NSString *)label withSingleMessage:(id)message
{
	NSParameterAssert(message != nil);

	IRCv3PendingLabeledRequest *request = [self _takePendingRequestForLabel:label];

	if (request == nil || request.completion == nil) {
		return NO;
	}

	IRCv3LabeledResponse *response = [IRCv3LabeledResponse new];
	response.label = request.label;
	response.command = request.command;
	response.kind = IRCv3LabeledResponseKindSingleMessage;
	response.messages = @[message];

	return request.completion(response);
}

- (BOOL)completeLabel:(NSString *)label withBatchMessages:(NSArray *)messages
{
	NSParameterAssert(messages != nil);

	IRCv3PendingLabeledRequest *request = [self _takePendingRequestForLabel:label];

	if (request == nil || request.completion == nil) {
		return NO;
	}

	IRCv3LabeledResponse *response = [IRCv3LabeledResponse new];
	response.label = request.label;
	response.command = request.command;
	response.kind = IRCv3LabeledResponseKindBatch;
	response.messages = [messages copy];

	return request.completion(response);
}

- (BOOL)completeLabelWithAck:(NSString *)label
{
	IRCv3PendingLabeledRequest *request = [self _takePendingRequestForLabel:label];

	if (request == nil) {
		return NO;
	}

	if (request.completion != nil) {
		IRCv3LabeledResponse *response = [IRCv3LabeledResponse new];
		response.label = request.label;
		response.command = request.command;
		response.kind = IRCv3LabeledResponseKindAck;
		response.messages = @[];

		(void)request.completion(response);
	}

	return YES;
}

- (NSUInteger)expirePendingRequestsAtTime:(NSTimeInterval)timestamp
{
	NSMutableArray<IRCv3PendingLabeledRequest *> *expired = [NSMutableArray array];

	@synchronized (self) {
		NSArray<NSString *> *allLabels = self.pendingByLabel.allKeys;

		for (NSString *label in allLabels) {
			IRCv3PendingLabeledRequest *request = self.pendingByLabel[label];

			if (request.expiresAt <= timestamp) {
				[expired addObject:request];
				[self.pendingByLabel removeObjectForKey:label];
			}
		}
	}

	for (IRCv3PendingLabeledRequest *request in expired) {
		if (request.completion != nil) {
			IRCv3LabeledResponse *response = [IRCv3LabeledResponse new];
			response.label = request.label;
			response.command = request.command;
			response.kind = IRCv3LabeledResponseKindTimedOut;
			response.messages = @[];

			(void)request.completion(response);
		}
	}

	return expired.count;
}

- (void)cancelAllPendingRequests
{
	NSArray<IRCv3PendingLabeledRequest *> *cancelled = nil;

	@synchronized (self) {
		cancelled = self.pendingByLabel.allValues;
		[self.pendingByLabel removeAllObjects];
	}

	for (IRCv3PendingLabeledRequest *request in cancelled) {
		if (request.completion != nil) {
			IRCv3LabeledResponse *response = [IRCv3LabeledResponse new];
			response.label = request.label;
			response.command = request.command;
			response.kind = IRCv3LabeledResponseKindCancelled;
			response.messages = @[];

			(void)request.completion(response);
		}
	}
}

@end

#pragma mark - IRCv3 Message ID Deduplication

@interface IRCv3TargetDeduplicationWindow : NSObject
@property (nonatomic, strong) NSMutableSet<NSString *> *seenSet;
@property (nonatomic, strong) NSMutableArray<NSString *> *insertionOrder;
@end

@implementation IRCv3TargetDeduplicationWindow

- (instancetype)init
{
	if ((self = [super init])) {
		self.seenSet = [NSMutableSet set];
		self.insertionOrder = [NSMutableArray array];
	}

	return self;
}

@end

@interface IRCv3MessageDeduplicator ()
@property (nonatomic, assign, readwrite) NSUInteger capacityPerTarget;
@property (nonatomic, strong) NSMutableDictionary<NSString *, IRCv3TargetDeduplicationWindow *> *windowsByTarget;
@end

@implementation IRCv3MessageDeduplicator

- (instancetype)init
{
	return [self initWithCapacityPerTarget:IRCv3MessageDeduplicatorDefaultCapacityPerTarget];
}

- (instancetype)initWithCapacityPerTarget:(NSUInteger)capacityPerTarget
{
	if ((self = [super init])) {
		self.capacityPerTarget = (capacityPerTarget > 0) ? capacityPerTarget : IRCv3MessageDeduplicatorDefaultCapacityPerTarget;
		self.windowsByTarget = [NSMutableDictionary dictionary];
	}

	return self;
}

- (BOOL)recordMessageIdentifier:(nullable NSString *)messageIdentifier forTarget:(NSString *)targetName
{
	if (messageIdentifier.length == 0 || targetName.length == 0) {
		return YES;
	}

	NSString *targetKey = targetName.lowercaseString;

	@synchronized (self) {
		IRCv3TargetDeduplicationWindow *window = self.windowsByTarget[targetKey];

		if (window == nil) {
			window = [IRCv3TargetDeduplicationWindow new];
			self.windowsByTarget[targetKey] = window;
		}

		if ([window.seenSet containsObject:messageIdentifier]) {
			return NO;
		}

		NSString *copiedId = [messageIdentifier copy];
		[window.seenSet addObject:copiedId];
		[window.insertionOrder addObject:copiedId];

		while (window.insertionOrder.count > self.capacityPerTarget) {
			NSString *evicted = window.insertionOrder.firstObject;
			[window.insertionOrder removeObjectAtIndex:0];
			[window.seenSet removeObject:evicted];
		}

		return YES;
	}
}

- (BOOL)hasRecordedMessageIdentifier:(nullable NSString *)messageIdentifier forTarget:(NSString *)targetName
{
	if (messageIdentifier.length == 0 || targetName.length == 0) {
		return NO;
	}

	NSString *targetKey = targetName.lowercaseString;

	@synchronized (self) {
		IRCv3TargetDeduplicationWindow *window = self.windowsByTarget[targetKey];
		return [window.seenSet containsObject:messageIdentifier];
	}
}

- (void)clearTarget:(NSString *)targetName
{
	if (targetName.length == 0) {
		return;
	}

	@synchronized (self) {
		[self.windowsByTarget removeObjectForKey:targetName.lowercaseString];
	}
}

- (void)resetAll
{
	@synchronized (self) {
		[self.windowsByTarget removeAllObjects];
	}
}

@end

#pragma mark - IRCv3 User Identity & Metadata Helpers

NSString * _Nullable IRCv3NormalizeAccountName(NSString * _Nullable rawAccount)
{
	if (rawAccount.length == 0 || [rawAccount isEqualToString:@"*"]) {
		return nil;
	}

	return [rawAccount copy];
}

BOOL IRCv3WhoFlagsContainBotMode(NSString * _Nullable flags, NSString * _Nullable botModeSymbol)
{
	if (flags.length == 0 || botModeSymbol.length != 1) {
		return NO;
	}

	return ([flags rangeOfString:botModeSymbol options:NSLiteralSearch].location != NSNotFound);
}

NSString * _Nullable IRCv3FormatThirdPartyInviteMessage(NSString *inviterNickname,
														NSString *invitedNickname,
														NSString *channelName)
{
	if (inviterNickname.length == 0 || invitedNickname.length == 0 || channelName.length == 0) {
		return nil;
	}

	return [NSString stringWithFormat:@"%@ invited %@ into %@", inviterNickname, invitedNickname, channelName];
}

@interface IRCv3ExtendedJoinInfo ()
@property (nonatomic, copy, readwrite) NSString *channelName;
@property (nonatomic, assign, readwrite) BOOL hasExtendedInfo;
@property (nonatomic, copy, readwrite, nullable) NSString *accountName;
@property (nonatomic, copy, readwrite, nullable) NSString *realName;
@end

@implementation IRCv3ExtendedJoinInfo

+ (nullable instancetype)infoWithJoinParameters:(NSArray<NSString *> *)parameters
{
	if (parameters.count == 0) {
		return nil;
	}

	NSString *channelName = parameters[0];

	if (channelName.length == 0) {
		return nil;
	}

	IRCv3ExtendedJoinInfo *info = [IRCv3ExtendedJoinInfo new];
	info.channelName = channelName;

	if (parameters.count >= 3) {
		info.hasExtendedInfo = YES;
		info.accountName = IRCv3NormalizeAccountName(parameters[1]);
		info.realName = parameters[2];
	} else {
		info.hasExtendedInfo = NO;
	}

	return info;
}

@end

#pragma mark - IRCv3 ISO-8601 UTC Timestamps

NSString * _Nullable IRCv3FormatISOTimestamp(NSDate *date)
{
	if (date == nil) {
		return nil;
	}

	double epoch = date.timeIntervalSince1970;

	if (isfinite(epoch) == NO) {
		return nil;
	}

	int64_t totalMillis = (int64_t)llround(epoch * 1000.0);
	int64_t millis = totalMillis % 1000;
	int64_t secs = totalMillis / 1000;

	if (millis < 0) {
		millis += 1000;
		secs -= 1;
	}

	time_t timeValue = (time_t)secs;
	struct tm utcTm;

	if (gmtime_r(&timeValue, &utcTm) == NULL) {
		return nil;
	}

	int year = utcTm.tm_year + 1900;

	if (year < 0 || year > 9999) {
		return nil;
	}

	return [NSString stringWithFormat:@"%04d-%02d-%02dT%02d:%02d:%02d.%03lldZ",
			year,
			utcTm.tm_mon + 1,
			utcTm.tm_mday,
			utcTm.tm_hour,
			utcTm.tm_min,
			utcTm.tm_sec,
			(long long)millis];
}

static BOOL IRCv3ParseFixedDigits(const char *str, size_t count, int *outValue)
{
	int value = 0;

	for (size_t i = 0; i < count; i++) {
		char c = str[i];

		if (c < '0' || c > '9') {
			return NO;
		}

		value = (value * 10) + (c - '0');
	}

	*outValue = value;
	return YES;
}

NSDate * _Nullable IRCv3ParseISOTimestamp(NSString * _Nullable timestampString)
{
	if (timestampString.length < 20) {
		return nil;
	}

	const char *s = timestampString.UTF8String;

	if (s == NULL) {
		return nil;
	}

	size_t len = strlen(s);

	if (len < 20 || s[4] != '-' || s[7] != '-' || s[10] != 'T' || s[13] != ':' || s[16] != ':' || s[len - 1] != 'Z') {
		return nil;
	}

	int year = 0, month = 0, day = 0, hour = 0, minute = 0, second = 0;

	if (IRCv3ParseFixedDigits(s + 0, 4, &year) == NO ||
		IRCv3ParseFixedDigits(s + 5, 2, &month) == NO ||
		IRCv3ParseFixedDigits(s + 8, 2, &day) == NO ||
		IRCv3ParseFixedDigits(s + 11, 2, &hour) == NO ||
		IRCv3ParseFixedDigits(s + 14, 2, &minute) == NO ||
		IRCv3ParseFixedDigits(s + 17, 2, &second) == NO)
	{
		return nil;
	}

	if (month < 1 || month > 12 || day < 1 || day > 31 || hour < 0 || hour > 23 || minute < 0 || minute > 59 || second < 0 || second > 59) {
		return nil;
	}

	double fractionalSeconds = 0.0;

	if (len == 20) {
		/* Exact YYYY-MM-DDThh:mm:ssZ */
	} else if (len >= 22 && s[19] == '.') {
		size_t fracLen = len - 21;

		if (fracLen == 0 || fracLen > 9) {
			return nil;
		}

		double scale = 0.1;

		for (size_t i = 0; i < fracLen; i++) {
			char c = s[20 + i];

			if (c < '0' || c > '9') {
				return nil;
			}

			fractionalSeconds += (double)(c - '0') * scale;
			scale *= 0.1;
		}
	} else {
		return nil;
	}

	struct tm utcTm;
	memset(&utcTm, 0, sizeof(utcTm));
	utcTm.tm_year = year - 1900;
	utcTm.tm_mon = month - 1;
	utcTm.tm_mday = day;
	utcTm.tm_hour = hour;
	utcTm.tm_min = minute;
	utcTm.tm_sec = second;

	time_t epochSecs = timegm(&utcTm);

	/* Validate calendar normalization (rejects dates like Feb 30). */
	struct tm verifyTm;

	if (gmtime_r(&epochSecs, &verifyTm) == NULL ||
		verifyTm.tm_year != (year - 1900) ||
		verifyTm.tm_mon != (month - 1) ||
		verifyTm.tm_mday != day ||
		verifyTm.tm_hour != hour ||
		verifyTm.tm_min != minute ||
		verifyTm.tm_sec != second)
	{
		return nil;
	}

	return [NSDate dateWithTimeIntervalSince1970:((double)epochSecs + fractionalSeconds)];
}

#pragma mark - IRCv3 Chat History (draft/chathistory)

NSUInteger IRCv3ClampChatHistoryLimit(NSUInteger requestedLimit, NSUInteger serverMaxLimit)
{
	NSUInteger limit = (requestedLimit > 0) ? requestedLimit : IRCv3ChatHistoryDefaultLimit;

	if (serverMaxLimit > 0 && limit > serverMaxLimit) {
		limit = serverMaxLimit;
	}

	return limit;
}

static BOOL IRCv3IsSafeWireToken(NSString * _Nullable token)
{
	if (token.length == 0) {
		return NO;
	}

	if ([token rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound) {
		return NO;
	}

	return YES;
}

static BOOL IRCv3IsValidChatHistoryReference(NSString * _Nullable reference, BOOL allowWildcard)
{
	if (IRCv3IsSafeWireToken(reference) == NO) {
		return NO;
	}

	if ([reference isEqualToString:@"*"]) {
		return allowWildcard;
	}

	if ([reference hasPrefix:@"msgid="]) {
		return (reference.length > 6);
	}

	if ([reference hasPrefix:@"timestamp="]) {
		return (IRCv3ParseISOTimestamp([reference substringFromIndex:10]) != nil);
	}

	return NO;
}

static BOOL IRCv3ParsePositiveIntegerToken(NSString *token, NSUInteger *outValue)
{
	if (token.length == 0) {
		return NO;
	}

	NSUInteger value = 0;

	for (NSUInteger i = 0; i < token.length; i++) {
		unichar c = [token characterAtIndex:i];

		if (c < '0' || c > '9') {
			return NO;
		}

		if (value > (NSUIntegerMax - 9) / 10) {
			return NO;
		}

		value = (value * 10) + (NSUInteger)(c - '0');
	}

	if (value == 0) {
		return NO;
	}

	*outValue = value;
	return YES;
}

NSString *IRCv3ChatHistoryReferenceString(NSString * _Nullable messageIdentifier, NSDate * _Nullable timestamp)
{
	if (IRCv3IsSafeWireToken(messageIdentifier)) {
		return [@"msgid=" stringByAppendingString:messageIdentifier];
	}

	if (timestamp != nil) {
		NSString *iso = IRCv3FormatISOTimestamp(timestamp);

		if (iso != nil) {
			return [@"timestamp=" stringByAppendingString:iso];
		}
	}

	return @"*";
}

NSArray<NSString *> * _Nullable IRCv3ChatHistoryEventParameters(NSString *command, NSArray<NSString *> *parameters, NSString *batchTarget)
{
	NSString *upperCommand = command.uppercaseString;

	if ([@[@"JOIN", @"PART", @"KICK", @"MODE", @"TOPIC"] containsObject:upperCommand]) {
		return (parameters.count > 0 ? parameters : nil);
	}

	if ([@[@"QUIT", @"NICK"] containsObject:upperCommand]) {
		if (batchTarget.length == 0) {
			return nil;
		}

		if ([upperCommand isEqualToString:@"NICK"] && parameters.count == 0) {
			return nil;
		}

		return [@[batchTarget] arrayByAddingObjectsFromArray:parameters];
	}

	return nil;
}

BOOL IRCv3ChatHistoryIsHistServMessage(NSString * _Nullable senderNickname)
{
	return [senderNickname isEqualToStringIgnoringCase:@"HistServ"];
}

NSString *IRCv3ChatHistoryJoinReference(BOOL hasPreviousSessionMessages, NSTimeInterval lastSeenServerTime)
{
	if (hasPreviousSessionMessages == NO || lastSeenServerTime <= 0.0) {
		return @"*";
	}

	return IRCv3ChatHistoryReferenceString(nil, [NSDate dateWithTimeIntervalSince1970:lastSeenServerTime]);
}

BOOL IRCv3UsesPlaybackForMissedMessages(BOOL playbackEnabled, BOOL chatHistoryEnabled, BOOL connectedToZNC)
{
	if (playbackEnabled == NO) {
		return NO;
	}

	return (connectedToZNC || chatHistoryEnabled == NO);
}

@interface IRCv3ChatHistoryRequest ()
@property (nonatomic, copy, readwrite) NSString *subcommand;
@property (nonatomic, copy, readwrite, nullable) NSString *target;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *arguments;
@end

@implementation IRCv3ChatHistoryRequest

+ (instancetype)_requestWithSubcommand:(NSString *)subcommand
								target:(nullable NSString *)target
							 arguments:(NSArray<NSString *> *)arguments
{
	IRCv3ChatHistoryRequest *request = [IRCv3ChatHistoryRequest new];
	request.subcommand = subcommand;
	request.target = target;
	request.arguments = arguments;

	return request;
}

+ (nullable instancetype)latestRequestForTarget:(NSString *)target
									  reference:(nullable NSString *)reference
										  limit:(NSUInteger)limit
								 serverMaxLimit:(NSUInteger)serverMaxLimit
{
	if (IRCv3IsSafeWireToken(target) == NO) {
		return nil;
	}

	NSString *effectiveRef = (reference.length > 0) ? reference : @"*";

	if (IRCv3IsValidChatHistoryReference(effectiveRef, YES) == NO) {
		return nil;
	}

	NSUInteger effectiveLimit = IRCv3ClampChatHistoryLimit(limit, serverMaxLimit);
	NSString *limitString = [NSString stringWithFormat:@"%lu", (unsigned long)effectiveLimit];

	return [self _requestWithSubcommand:@"LATEST"
								 target:target
							  arguments:@[@"LATEST", target, effectiveRef, limitString]];
}

+ (nullable instancetype)beforeRequestForTarget:(NSString *)target
									  reference:(NSString *)reference
										  limit:(NSUInteger)limit
								 serverMaxLimit:(NSUInteger)serverMaxLimit
{
	if (IRCv3IsSafeWireToken(target) == NO || IRCv3IsValidChatHistoryReference(reference, NO) == NO) {
		return nil;
	}

	NSUInteger effectiveLimit = IRCv3ClampChatHistoryLimit(limit, serverMaxLimit);
	NSString *limitString = [NSString stringWithFormat:@"%lu", (unsigned long)effectiveLimit];

	return [self _requestWithSubcommand:@"BEFORE"
								 target:target
							  arguments:@[@"BEFORE", target, reference, limitString]];
}

+ (nullable instancetype)afterRequestForTarget:(NSString *)target
									 reference:(NSString *)reference
										 limit:(NSUInteger)limit
								serverMaxLimit:(NSUInteger)serverMaxLimit
{
	if (IRCv3IsSafeWireToken(target) == NO || IRCv3IsValidChatHistoryReference(reference, NO) == NO) {
		return nil;
	}

	NSUInteger effectiveLimit = IRCv3ClampChatHistoryLimit(limit, serverMaxLimit);
	NSString *limitString = [NSString stringWithFormat:@"%lu", (unsigned long)effectiveLimit];

	return [self _requestWithSubcommand:@"AFTER"
								 target:target
							  arguments:@[@"AFTER", target, reference, limitString]];
}

+ (nullable instancetype)aroundRequestForTarget:(NSString *)target
									  reference:(NSString *)reference
										  limit:(NSUInteger)limit
								 serverMaxLimit:(NSUInteger)serverMaxLimit
{
	if (IRCv3IsSafeWireToken(target) == NO || IRCv3IsValidChatHistoryReference(reference, NO) == NO) {
		return nil;
	}

	NSUInteger effectiveLimit = IRCv3ClampChatHistoryLimit(limit, serverMaxLimit);
	NSString *limitString = [NSString stringWithFormat:@"%lu", (unsigned long)effectiveLimit];

	return [self _requestWithSubcommand:@"AROUND"
								 target:target
							  arguments:@[@"AROUND", target, reference, limitString]];
}

+ (nullable instancetype)betweenRequestForTarget:(NSString *)target
								  startReference:(NSString *)startReference
									endReference:(NSString *)endReference
										   limit:(NSUInteger)limit
								  serverMaxLimit:(NSUInteger)serverMaxLimit
{
	if (IRCv3IsSafeWireToken(target) == NO ||
		IRCv3IsValidChatHistoryReference(startReference, YES) == NO ||
		IRCv3IsValidChatHistoryReference(endReference, YES) == NO)
	{
		return nil;
	}

	NSUInteger effectiveLimit = IRCv3ClampChatHistoryLimit(limit, serverMaxLimit);
	NSString *limitString = [NSString stringWithFormat:@"%lu", (unsigned long)effectiveLimit];

	return [self _requestWithSubcommand:@"BETWEEN"
								 target:target
							  arguments:@[@"BETWEEN", target, startReference, endReference, limitString]];
}

+ (nullable instancetype)targetsRequestWithStartTimestamp:(NSDate *)startDate
											 endTimestamp:(NSDate *)endDate
													limit:(NSUInteger)limit
										   serverMaxLimit:(NSUInteger)serverMaxLimit
{
	NSString *startISO = IRCv3FormatISOTimestamp(startDate);
	NSString *endISO = IRCv3FormatISOTimestamp(endDate);

	if (startISO == nil || endISO == nil) {
		return nil;
	}

	NSUInteger effectiveLimit = IRCv3ClampChatHistoryLimit(limit, serverMaxLimit);
	NSString *limitString = [NSString stringWithFormat:@"%lu", (unsigned long)effectiveLimit];

	return [self _requestWithSubcommand:@"TARGETS"
								 target:nil
							  arguments:@[@"TARGETS",
										  [@"timestamp=" stringByAppendingString:startISO],
										  [@"timestamp=" stringByAppendingString:endISO],
										  limitString]];
}

+ (nullable instancetype)requestFromSlashCommandArguments:(nullable NSString *)arguments
											defaultTarget:(nullable NSString *)defaultTarget
										   serverMaxLimit:(NSUInteger)serverMaxLimit
{
	NSMutableArray<NSString *> *tokens = [NSMutableArray array];

	if (arguments.length > 0) {
		NSArray<NSString *> *rawParts = [arguments componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

		for (NSString *part in rawParts) {
			if (part.length > 0) {
				[tokens addObject:part];
			}
		}
	}

	/* /chathistory -> LATEST <defaultTarget> * <defaultLimit> */
	if (tokens.count == 0) {
		if (defaultTarget.length == 0) {
			return nil;
		}

		return [self latestRequestForTarget:defaultTarget reference:@"*" limit:0 serverMaxLimit:serverMaxLimit];
	}

	/* /chathistory <limit> -> LATEST <defaultTarget> * <limit> */
	NSUInteger parsedLimit = 0;

	if (tokens.count == 1 && IRCv3ParsePositiveIntegerToken(tokens[0], &parsedLimit)) {
		if (defaultTarget.length == 0) {
			return nil;
		}

		return [self latestRequestForTarget:defaultTarget reference:@"*" limit:parsedLimit serverMaxLimit:serverMaxLimit];
	}

	NSString *subcommand = tokens[0].uppercaseString;
	NSArray<NSString *> *rest = [tokens subarrayWithRange:NSMakeRange(1, tokens.count - 1)];

	if ([subcommand isEqualToString:@"LATEST"]) {
		if (rest.count == 0) {
			return (defaultTarget.length > 0)
				? [self latestRequestForTarget:defaultTarget reference:@"*" limit:0 serverMaxLimit:serverMaxLimit]
				: nil;
		}

		NSUInteger limitVal = 0;

		if (rest.count == 1) {
			if (IRCv3ParsePositiveIntegerToken(rest[0], &limitVal)) {
				return (defaultTarget.length > 0)
					? [self latestRequestForTarget:defaultTarget reference:@"*" limit:limitVal serverMaxLimit:serverMaxLimit]
					: nil;
			}

			if (IRCv3IsValidChatHistoryReference(rest[0], YES)) {
				return (defaultTarget.length > 0)
					? [self latestRequestForTarget:defaultTarget reference:rest[0] limit:0 serverMaxLimit:serverMaxLimit]
					: nil;
			}

			return [self latestRequestForTarget:rest[0] reference:@"*" limit:0 serverMaxLimit:serverMaxLimit];
		}

		if (rest.count == 2) {
			if (IRCv3IsValidChatHistoryReference(rest[0], YES) && IRCv3ParsePositiveIntegerToken(rest[1], &limitVal)) {
				return (defaultTarget.length > 0)
					? [self latestRequestForTarget:defaultTarget reference:rest[0] limit:limitVal serverMaxLimit:serverMaxLimit]
					: nil;
			}

			if (IRCv3ParsePositiveIntegerToken(rest[1], &limitVal)) {
				return [self latestRequestForTarget:rest[0] reference:@"*" limit:limitVal serverMaxLimit:serverMaxLimit];
			}

			return [self latestRequestForTarget:rest[0] reference:rest[1] limit:0 serverMaxLimit:serverMaxLimit];
		}

		if (rest.count == 3 && IRCv3ParsePositiveIntegerToken(rest[2], &limitVal)) {
			return [self latestRequestForTarget:rest[0] reference:rest[1] limit:limitVal serverMaxLimit:serverMaxLimit];
		}

		return nil;
	}

	if ([subcommand isEqualToString:@"BEFORE"] ||
		[subcommand isEqualToString:@"AFTER"] ||
		[subcommand isEqualToString:@"AROUND"])
	{
		NSString *target = nil;
		NSString *reference = nil;
		NSUInteger limitVal = 0;

		if (rest.count == 1 && IRCv3IsValidChatHistoryReference(rest[0], NO)) {
			target = defaultTarget;
			reference = rest[0];
		} else if (rest.count == 2) {
			if (IRCv3IsValidChatHistoryReference(rest[0], NO) && IRCv3ParsePositiveIntegerToken(rest[1], &limitVal)) {
				target = defaultTarget;
				reference = rest[0];
			} else {
				target = rest[0];
				reference = rest[1];
			}
		} else if (rest.count == 3 && IRCv3ParsePositiveIntegerToken(rest[2], &limitVal)) {
			target = rest[0];
			reference = rest[1];
		} else {
			return nil;
		}

		if (target.length == 0 || reference.length == 0) {
			return nil;
		}

		if ([subcommand isEqualToString:@"BEFORE"]) {
			return [self beforeRequestForTarget:target reference:reference limit:limitVal serverMaxLimit:serverMaxLimit];
		} else if ([subcommand isEqualToString:@"AFTER"]) {
			return [self afterRequestForTarget:target reference:reference limit:limitVal serverMaxLimit:serverMaxLimit];
		} else {
			return [self aroundRequestForTarget:target reference:reference limit:limitVal serverMaxLimit:serverMaxLimit];
		}
	}

	if ([subcommand isEqualToString:@"BETWEEN"]) {
		NSString *target = nil;
		NSString *startRef = nil;
		NSString *endRef = nil;
		NSUInteger limitVal = 0;

		if (rest.count == 2 &&
			IRCv3IsValidChatHistoryReference(rest[0], YES) &&
			IRCv3IsValidChatHistoryReference(rest[1], YES))
		{
			target = defaultTarget;
			startRef = rest[0];
			endRef = rest[1];
		} else if (rest.count == 3) {
			if (IRCv3IsValidChatHistoryReference(rest[0], YES) &&
				IRCv3IsValidChatHistoryReference(rest[1], YES) &&
				IRCv3ParsePositiveIntegerToken(rest[2], &limitVal))
			{
				target = defaultTarget;
				startRef = rest[0];
				endRef = rest[1];
			} else {
				target = rest[0];
				startRef = rest[1];
				endRef = rest[2];
			}
		} else if (rest.count == 4 && IRCv3ParsePositiveIntegerToken(rest[3], &limitVal)) {
			target = rest[0];
			startRef = rest[1];
			endRef = rest[2];
		} else {
			return nil;
		}

		if (target.length == 0 || startRef.length == 0 || endRef.length == 0) {
			return nil;
		}

		return [self betweenRequestForTarget:target
							  startReference:startRef
								endReference:endRef
									   limit:limitVal
							  serverMaxLimit:serverMaxLimit];
	}

	if ([subcommand isEqualToString:@"TARGETS"]) {
		if (rest.count != 2 && rest.count != 3) {
			return nil;
		}

		if (IRCv3IsValidChatHistoryReference(rest[0], NO) == NO ||
			IRCv3IsValidChatHistoryReference(rest[1], NO) == NO ||
			[rest[0] hasPrefix:@"timestamp="] == NO ||
			[rest[1] hasPrefix:@"timestamp="] == NO)
		{
			return nil;
		}

		NSUInteger limitVal = 0;

		if (rest.count == 3 && IRCv3ParsePositiveIntegerToken(rest[2], &limitVal) == NO) {
			return nil;
		}

		NSUInteger effectiveLimit = IRCv3ClampChatHistoryLimit(limitVal, serverMaxLimit);
		NSString *limitString = [NSString stringWithFormat:@"%lu", (unsigned long)effectiveLimit];

		return [self _requestWithSubcommand:@"TARGETS"
									 target:nil
								  arguments:@[@"TARGETS", rest[0], rest[1], limitString]];
	}

	return nil;
}

@end

#pragma mark - IRCv3 Read Marker (draft/read-marker / MARKREAD)

static NSTimeInterval const IRCv3ReadMarkerTimestampEpsilon = 0.0005;

@interface IRCv3ReadMarkerEvent ()
@property (nonatomic, copy, readwrite) NSString *target;
@property (nonatomic, assign, readwrite) BOOL hasTimestamp;
@property (nonatomic, assign, readwrite) NSTimeInterval timestamp;
@property (nonatomic, copy, readwrite, nullable) NSDate *date;
@end

@implementation IRCv3ReadMarkerEvent

+ (nullable instancetype)eventWithParameters:(NSArray<NSString *> *)parameters
{
	if (parameters.count < 2) {
		return nil;
	}

	NSString *target = parameters[0];
	NSString *markerParam = parameters[1];

	if (IRCv3IsSafeWireToken(target) == NO || markerParam.length == 0) {
		return nil;
	}

	IRCv3ReadMarkerEvent *event = [IRCv3ReadMarkerEvent new];
	event.target = target;

	if ([markerParam isEqualToString:@"*"]) {
		event.hasTimestamp = NO;
		event.timestamp = 0.0;
		event.date = nil;

		return event;
	}

	if ([markerParam hasPrefix:@"timestamp="] == NO) {
		return nil;
	}

	NSDate *parsedDate = IRCv3ParseISOTimestamp([markerParam substringFromIndex:10]);

	if (parsedDate == nil) {
		return nil;
	}

	event.hasTimestamp = YES;
	event.date = parsedDate;
	event.timestamp = parsedDate.timeIntervalSince1970;

	return event;
}

@end

@interface IRCv3ReadMarkerTracker ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *serverTimestamps;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *lastSentTimestamps;
@end

@implementation IRCv3ReadMarkerTracker

- (instancetype)init
{
	if ((self = [super init])) {
		self.serverTimestamps = [NSMutableDictionary dictionary];
		self.lastSentTimestamps = [NSMutableDictionary dictionary];
	}

	return self;
}

- (void)reset
{
	@synchronized (self) {
		[self.serverTimestamps removeAllObjects];
		[self.lastSentTimestamps removeAllObjects];
	}
}

- (void)clearTarget:(NSString *)targetName
{
	if (targetName.length == 0) {
		return;
	}

	NSString *key = targetName.lowercaseString;

	@synchronized (self) {
		[self.serverTimestamps removeObjectForKey:key];
		[self.lastSentTimestamps removeObjectForKey:key];
	}
}

- (void)recordIncomingEvent:(IRCv3ReadMarkerEvent *)event
{
	NSParameterAssert(event != nil);

	if (event.hasTimestamp == NO || event.target.length == 0) {
		return;
	}

	NSString *key = event.target.lowercaseString;

	@synchronized (self) {
		NSTimeInterval existingServer = self.serverTimestamps[key].doubleValue;

		if (event.timestamp > existingServer) {
			self.serverTimestamps[key] = @(event.timestamp);
		}

		NSTimeInterval existingSent = self.lastSentTimestamps[key].doubleValue;

		if (event.timestamp > existingSent) {
			self.lastSentTimestamps[key] = @(event.timestamp);
		}
	}
}

- (NSTimeInterval)serverTimestampForTarget:(NSString *)targetName
{
	if (targetName.length == 0) {
		return 0.0;
	}

	@synchronized (self) {
		return self.serverTimestamps[targetName.lowercaseString].doubleValue;
	}
}

- (BOOL)isMessageTimestampRead:(NSTimeInterval)messageTimestamp forTarget:(NSString *)targetName
{
	if (messageTimestamp <= 0.0 || targetName.length == 0) {
		return NO;
	}

	NSTimeInterval serverTs = [self serverTimestampForTarget:targetName];

	return (serverTs > 0.0 && messageTimestamp <= (serverTs + IRCv3ReadMarkerTimestampEpsilon));
}

- (BOOL)shouldClearLocalUnreadForTarget:(NSString *)targetName latestLocalMessageTimestamp:(NSTimeInterval)latestLocalTimestamp
{
	if (targetName.length == 0) {
		return NO;
	}

	NSTimeInterval serverTs = [self serverTimestampForTarget:targetName];

	if (serverTs <= 0.0) {
		return NO;
	}

	return (latestLocalTimestamp <= 0.0 || latestLocalTimestamp <= (serverTs + IRCv3ReadMarkerTimestampEpsilon));
}

- (nullable NSString *)markReadTimestampParameterIfAdvancingForTarget:(NSString *)targetName date:(nullable NSDate *)date
{
	if (targetName.length == 0 || date == nil) {
		return nil;
	}

	NSTimeInterval candidate = date.timeIntervalSince1970;

	if (isfinite(candidate) == NO || candidate <= 0.0) {
		return nil;
	}

	NSString *iso = IRCv3FormatISOTimestamp(date);

	if (iso == nil) {
		return nil;
	}

	NSString *key = targetName.lowercaseString;

	@synchronized (self) {
		NSTimeInterval watermark = MAX(self.serverTimestamps[key].doubleValue,
									   self.lastSentTimestamps[key].doubleValue);

		if (candidate <= (watermark + IRCv3ReadMarkerTimestampEpsilon)) {
			return nil;
		}

		self.lastSentTimestamps[key] = @(candidate);
	}

	return [@"timestamp=" stringByAppendingString:iso];
}

@end

#pragma mark - IRCv3 Replies (+reply) & Reactions (+draft/react)

static NSUInteger const IRCv3MaximumMessageIdentifierLength = 256;
static NSUInteger const IRCv3MaximumReactionUTF16Length = 32;
static NSUInteger const IRCv3MaximumReactionUTF8Bytes = 64;
static NSUInteger const IRCv3MaximumReplyPreviewLength = 140;
static NSUInteger const IRCv3MaximumReactionsPerMessage = 32;
static NSUInteger const IRCv3MaximumSendersPerReaction = 100;

NSUInteger const IRCv3ReactionTrackerDefaultCapacityPerTarget = 256;

BOOL IRCv3IsValidMessageIdentifier(NSString * _Nullable messageIdentifier)
{
	if (messageIdentifier.length == 0 || messageIdentifier.length > IRCv3MaximumMessageIdentifierLength) {
		return NO;
	}

	NSUInteger length = messageIdentifier.length;

	for (NSUInteger i = 0; i < length; i++) {
		unichar ch = [messageIdentifier characterAtIndex:i];

		if (ch <= 0x20 || ch == 0x7F || ch == ';') {
			return NO;
		}
	}

	return YES;
}

BOOL IRCv3IsValidReactionValue(NSString * _Nullable reactionValue)
{
	if (reactionValue.length == 0 || reactionValue.length > IRCv3MaximumReactionUTF16Length) {
		return NO;
	}

	if ([reactionValue lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > IRCv3MaximumReactionUTF8Bytes) {
		return NO;
	}

	if ([reactionValue rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound) {
		return NO;
	}

	NSUInteger length = reactionValue.length;

	for (NSUInteger i = 0; i < length; i++) {
		unichar ch = [reactionValue characterAtIndex:i];

		/* Reject C0/C1 control chars, ASCII space, tag delimiter ';', HTML angle
		 brackets, Unicode line/paragraph separators, and bidi override chars,
		 while permitting Unicode format joiners like U+200D (ZWJ) used by emojis. */
		if (ch <= 0x20 ||
			(ch >= 0x7F && ch <= 0x9F) ||
			ch == ';' ||
			ch == '<' ||
			ch == '>' ||
			ch == 0x2028 ||
			ch == 0x2029 ||
			(ch >= 0x202A && ch <= 0x202E) ||
			(ch >= 0x2066 && ch <= 0x2069))
		{
			return NO;
		}
	}

	return YES;
}

NSString * _Nullable IRCv3ReplyMessageIdentifierFromTags(NSDictionary<NSString *, NSString *> * _Nullable tags)
{
	if (tags.count == 0) {
		return nil;
	}

	NSString *candidate = tags[@"+reply"];

	if (IRCv3IsValidMessageIdentifier(candidate)) {
		return [candidate copy];
	}

	candidate = tags[@"+draft/reply"];

	if (IRCv3IsValidMessageIdentifier(candidate)) {
		return [candidate copy];
	}

	return nil;
}

NSString * _Nullable IRCv3ReactionValueFromTags(NSDictionary<NSString *, NSString *> * _Nullable tags)
{
	if (tags.count == 0) {
		return nil;
	}

	NSString *candidate = tags[@"+draft/react"];

	if (IRCv3IsValidReactionValue(candidate)) {
		return [candidate copy];
	}

	candidate = tags[@"+react"];

	if (IRCv3IsValidReactionValue(candidate)) {
		return [candidate copy];
	}

	return nil;
}

NSDictionary<NSString *, NSString *> * _Nullable IRCv3ReplyMessageTags(NSString * _Nullable replyToMessageIdentifier)
{
	if (IRCv3IsValidMessageIdentifier(replyToMessageIdentifier) == NO) {
		return nil;
	}

	return @{
		@"+reply" : [replyToMessageIdentifier copy]
	};
}

NSDictionary<NSString *, NSString *> * _Nullable IRCv3ReactionMessageTags(NSString * _Nullable reactionValue,
																		  NSString * _Nullable replyToMessageIdentifier)
{
	if (IRCv3IsValidReactionValue(reactionValue) == NO ||
		IRCv3IsValidMessageIdentifier(replyToMessageIdentifier) == NO)
	{
		return nil;
	}

	return @{
		@"+draft/react" : [reactionValue copy],
		@"+reply" : [replyToMessageIdentifier copy]
	};
}

BOOL IRCv3ParseReplySlashCommandArguments(NSString * _Nullable arguments,
										  NSString * _Nullable * _Nullable outMessageIdentifier,
										  NSString * _Nullable * _Nullable outMessageText)
{
	if (outMessageIdentifier != NULL) {
		*outMessageIdentifier = nil;
	}

	if (outMessageText != NULL) {
		*outMessageText = nil;
	}

	if (arguments.length == 0) {
		return NO;
	}

	NSString *trimmed = [arguments stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

	if (trimmed.length == 0) {
		return NO;
	}

	NSRange sepRange = [trimmed rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]];

	if (sepRange.location == NSNotFound) {
		return NO;
	}

	NSString *msgid = [trimmed substringToIndex:sepRange.location];
	NSString *body = [[trimmed substringFromIndex:NSMaxRange(sepRange)]
		stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

	if (IRCv3IsValidMessageIdentifier(msgid) == NO || body.length == 0) {
		return NO;
	}

	if (outMessageIdentifier != NULL) {
		*outMessageIdentifier = msgid;
	}

	if (outMessageText != NULL) {
		*outMessageText = body;
	}

	return YES;
}

BOOL IRCv3ParseReactSlashCommandArguments(NSString * _Nullable arguments,
										  NSString * _Nullable * _Nullable outMessageIdentifier,
										  NSString * _Nullable * _Nullable outReactionValue)
{
	if (outMessageIdentifier != NULL) {
		*outMessageIdentifier = nil;
	}

	if (outReactionValue != NULL) {
		*outReactionValue = nil;
	}

	if (arguments.length == 0) {
		return NO;
	}

	NSString *trimmed = [arguments stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

	if (trimmed.length == 0) {
		return NO;
	}

	NSArray<NSString *> *rawParts = [trimmed componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	NSMutableArray<NSString *> *tokens = [NSMutableArray arrayWithCapacity:2];

	for (NSString *part in rawParts) {
		if (part.length > 0) {
			[tokens addObject:part];
		}
	}

	if (tokens.count != 2) {
		return NO;
	}

	NSString *msgid = tokens[0];
	NSString *reaction = tokens[1];

	if (IRCv3IsValidMessageIdentifier(msgid) == NO || IRCv3IsValidReactionValue(reaction) == NO) {
		return NO;
	}

	if (outMessageIdentifier != NULL) {
		*outMessageIdentifier = msgid;
	}

	if (outReactionValue != NULL) {
		*outReactionValue = reaction;
	}

	return YES;
}

static NSString * _Nullable IRCv3SanitizeSingleLineSnippet(NSString * _Nullable rawText, NSUInteger maxLength)
{
	if (rawText.length == 0) {
		return nil;
	}

	NSArray<NSString *> *parts = [rawText componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	NSMutableArray<NSString *> *nonEmpty = [NSMutableArray arrayWithCapacity:parts.count];

	for (NSString *part in parts) {
		if (part.length > 0) {
			[nonEmpty addObject:part];
		}
	}

	if (nonEmpty.count == 0) {
		return nil;
	}

	NSString *collapsed = [nonEmpty componentsJoinedByString:@" "];

	if (maxLength > 1 && collapsed.length > maxLength) {
		NSRange safeRange = [collapsed rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, maxLength - 1)];
		NSUInteger cutEnd = NSMaxRange(safeRange);

		if (cutEnd >= collapsed.length) {
			return collapsed;
		}

		NSString *prefix = [[collapsed substringToIndex:cutEnd]
			stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

		return [prefix stringByAppendingString:@"\u2026"];
	}

	return collapsed;
}

@implementation IRCv3ReplyDraft

+ (nullable instancetype)draftWithMessageIdentifier:(NSString *)messageIdentifier
									 senderNickname:(nullable NSString *)senderNickname
									 messagePreview:(nullable NSString *)messagePreview
{
	return [self draftWithMessageIdentifier:messageIdentifier
							 senderNickname:senderNickname
							 messagePreview:messagePreview
						   messageTimestamp:0.0];
}

+ (nullable instancetype)draftWithMessageIdentifier:(NSString *)messageIdentifier
									 senderNickname:(nullable NSString *)senderNickname
									 messagePreview:(nullable NSString *)messagePreview
								   messageTimestamp:(NSTimeInterval)messageTimestamp
{
	if (IRCv3IsValidMessageIdentifier(messageIdentifier) == NO) {
		return nil;
	}

	IRCv3ReplyDraft *draft = [IRCv3ReplyDraft new];
	draft->_messageIdentifier = [messageIdentifier copy];
	draft->_senderNickname = IRCv3SanitizeSingleLineSnippet(senderNickname, 64);
	draft->_messagePreview = IRCv3SanitizeSingleLineSnippet(messagePreview, IRCv3MaximumReplyPreviewLength);
	draft->_messageTimestamp = (isfinite(messageTimestamp) && messageTimestamp > 0.0) ? messageTimestamp : 0.0;

	return draft;
}

@end

NSString * _Nullable IRCv3FormatRelativeMessageAge(NSTimeInterval messageTimestamp,
												   NSTimeInterval nowTimestamp,
												   BOOL * _Nullable outIsStale)
{
	if (outIsStale != NULL) {
		*outIsStale = NO;
	}

	if (!isfinite(messageTimestamp) || !isfinite(nowTimestamp) || messageTimestamp <= 0.0 || nowTimestamp <= 0.0) {
		return nil;
	}

	double ageSeconds = nowTimestamp - messageTimestamp;

	if (ageSeconds < 60.0) {
		return nil;
	}

	if (ageSeconds >= 3600.0 && outIsStale != NULL) {
		*outIsStale = YES;
	}

	if (ageSeconds < 3600.0) {
		NSUInteger minutes = (NSUInteger)(ageSeconds / 60.0);

		return [NSString stringWithFormat:@"%lum ago", (unsigned long)minutes];
	}

	if (ageSeconds < 86400.0) {
		NSUInteger hours = (NSUInteger)(ageSeconds / 3600.0);

		return [NSString stringWithFormat:@"%luh ago", (unsigned long)hours];
	}

	NSUInteger days = (NSUInteger)(ageSeconds / 86400.0);

	return [NSString stringWithFormat:@"%lud ago", (unsigned long)days];
}

NSUInteger const IRCv3OwnMessageTrackerDefaultCapacityPerTarget = 256;

@interface IRCv3OwnMessageTracker ()
@property (nonatomic, assign, readwrite) NSUInteger capacityPerTarget;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableOrderedSet<NSString *> *> *targets;
@end

@implementation IRCv3OwnMessageTracker

- (instancetype)init
{
	return [self initWithCapacityPerTarget:IRCv3OwnMessageTrackerDefaultCapacityPerTarget];
}

- (instancetype)initWithCapacityPerTarget:(NSUInteger)capacityPerTarget
{
	if ((self = [super init])) {
		_capacityPerTarget = (capacityPerTarget > 0) ? capacityPerTarget : IRCv3OwnMessageTrackerDefaultCapacityPerTarget;
		_targets = [NSMutableDictionary dictionary];
	}

	return self;
}

- (void)recordOwnMessageIdentifier:(nullable NSString *)messageIdentifier
						 forTarget:(nullable NSString *)targetName
{
	if (IRCv3IsValidMessageIdentifier(messageIdentifier) == NO || targetName.length == 0) {
		return;
	}

	NSString *targetKey = targetName.lowercaseString;

	@synchronized (self) {
		NSMutableOrderedSet<NSString *> *set = self.targets[targetKey];

		if (set == nil) {
			set = [NSMutableOrderedSet orderedSetWithCapacity:16];
			self.targets[targetKey] = set;
		}

		if ([set containsObject:messageIdentifier]) {
			[set removeObject:messageIdentifier];
		}

		[set addObject:[messageIdentifier copy]];

		while (set.count > self.capacityPerTarget) {
			[set removeObjectAtIndex:0];
		}
	}
}

- (BOOL)isOwnMessageIdentifier:(nullable NSString *)messageIdentifier
					 forTarget:(nullable NSString *)targetName
{
	if (IRCv3IsValidMessageIdentifier(messageIdentifier) == NO || targetName.length == 0) {
		return NO;
	}

	NSString *targetKey = targetName.lowercaseString;

	@synchronized (self) {
		NSMutableOrderedSet<NSString *> *set = self.targets[targetKey];

		return (set != nil && [set containsObject:messageIdentifier]);
	}
}

- (void)clearTarget:(nullable NSString *)targetName
{
	if (targetName.length == 0) {
		return;
	}

	NSString *targetKey = targetName.lowercaseString;

	@synchronized (self) {
		[self.targets removeObjectForKey:targetKey];
	}
}

- (void)resetAll
{
	@synchronized (self) {
		[self.targets removeAllObjects];
	}
}

@end

@implementation IRCv3ReactionEvent

+ (nullable instancetype)eventWithTags:(nullable NSDictionary<NSString *, NSString *> *)tags
						senderNickname:(nullable NSString *)senderNickname
{
	if (tags.count == 0 || senderNickname.length == 0) {
		return nil;
	}

	NSString *msgid = IRCv3ReplyMessageIdentifierFromTags(tags);
	NSString *reaction = IRCv3ReactionValueFromTags(tags);

	if (msgid == nil || reaction == nil) {
		return nil;
	}

	IRCv3ReactionEvent *event = [IRCv3ReactionEvent new];
	event->_messageIdentifier = msgid;
	event->_reaction = reaction;
	event->_senderNickname = [senderNickname copy];

	return event;
}

@end

@implementation IRCv3ReactionSummary

- (instancetype)initWithReaction:(NSString *)reaction senders:(NSArray<NSString *> *)senders
{
	if ((self = [super init])) {
		_reaction = [reaction copy];
		_senders = [senders copy];
	}

	return self;
}

- (NSUInteger)count
{
	return self.senders.count;
}

- (BOOL)containsSenderNickname:(nullable NSString *)nickname
{
	if (nickname.length == 0) {
		return NO;
	}

	NSString *needle = nickname.lowercaseString;

	for (NSString *sender in self.senders) {
		if ([sender.lowercaseString isEqualToString:needle]) {
			return YES;
		}
	}

	return NO;
}

- (NSDictionary<NSString *, id> *)dictionaryRepresentationWithLocalNickname:(nullable NSString *)localNickname
{
	return @{
		@"emoji" : self.reaction,
		@"count" : @(self.senders.count),
		@"users" : self.senders,
		@"mine" : @([self containsSenderNickname:localNickname])
	};
}

@end

@interface _IRCv3MessageReactionsBucket : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *reactionOrder;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *sendersByReaction;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *senderKeysByReaction;
@end

@implementation _IRCv3MessageReactionsBucket

- (instancetype)init
{
	if ((self = [super init])) {
		_reactionOrder = [NSMutableArray array];
		_sendersByReaction = [NSMutableDictionary dictionary];
		_senderKeysByReaction = [NSMutableDictionary dictionary];
	}

	return self;
}

@end

@interface _IRCv3TargetReactionsStore : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *messageOrder;
@property (nonatomic, strong) NSMutableDictionary<NSString *, _IRCv3MessageReactionsBucket *> *bucketsByMessageId;
@end

@implementation _IRCv3TargetReactionsStore

- (instancetype)init
{
	if ((self = [super init])) {
		_messageOrder = [NSMutableArray array];
		_bucketsByMessageId = [NSMutableDictionary dictionary];
	}

	return self;
}

@end

@interface IRCv3ReactionTracker ()
@property (nonatomic, assign, readwrite) NSUInteger capacityPerTarget;
@property (nonatomic, strong) NSMutableDictionary<NSString *, _IRCv3TargetReactionsStore *> *storesByTarget;
@end

@implementation IRCv3ReactionTracker

- (instancetype)init
{
	return [self initWithCapacityPerTarget:IRCv3ReactionTrackerDefaultCapacityPerTarget];
}

- (instancetype)initWithCapacityPerTarget:(NSUInteger)capacityPerTarget
{
	if ((self = [super init])) {
		_capacityPerTarget = (capacityPerTarget > 0) ? capacityPerTarget : IRCv3ReactionTrackerDefaultCapacityPerTarget;
		_storesByTarget = [NSMutableDictionary dictionary];
	}

	return self;
}

- (BOOL)recordReaction:(NSString *)reaction
  forMessageIdentifier:(NSString *)messageIdentifier
				sender:(NSString *)senderNickname
			  inTarget:(NSString *)targetName
{
	if (IRCv3IsValidReactionValue(reaction) == NO ||
		IRCv3IsValidMessageIdentifier(messageIdentifier) == NO ||
		senderNickname.length == 0 ||
		targetName.length == 0)
	{
		return NO;
	}

	NSString *targetKey = targetName.lowercaseString;
	NSString *senderKey = senderNickname.lowercaseString;

	@synchronized (self) {
		_IRCv3TargetReactionsStore *store = self.storesByTarget[targetKey];

		if (store == nil) {
			store = [_IRCv3TargetReactionsStore new];
			self.storesByTarget[targetKey] = store;
		}

		_IRCv3MessageReactionsBucket *bucket = store.bucketsByMessageId[messageIdentifier];

		if (bucket == nil) {
			while (store.messageOrder.count >= self.capacityPerTarget) {
				NSString *oldestId = store.messageOrder.firstObject;

				[store.messageOrder removeObjectAtIndex:0];

				if (oldestId != nil) {
					[store.bucketsByMessageId removeObjectForKey:oldestId];
				}
			}

			bucket = [_IRCv3MessageReactionsBucket new];
			store.bucketsByMessageId[messageIdentifier] = bucket;
			[store.messageOrder addObject:messageIdentifier];
		}

		NSMutableArray<NSString *> *senders = bucket.sendersByReaction[reaction];
		NSMutableSet<NSString *> *senderKeys = bucket.senderKeysByReaction[reaction];

		if (senders == nil) {
			if (bucket.reactionOrder.count >= IRCv3MaximumReactionsPerMessage) {
				return NO;
			}

			senders = [NSMutableArray array];
			senderKeys = [NSMutableSet set];

			[bucket.reactionOrder addObject:reaction];
			bucket.sendersByReaction[reaction] = senders;
			bucket.senderKeysByReaction[reaction] = senderKeys;
		}

		if ([senderKeys containsObject:senderKey]) {
			return NO;
		}

		if (senders.count >= IRCv3MaximumSendersPerReaction) {
			return NO;
		}

		[senderKeys addObject:senderKey];
		[senders addObject:[senderNickname copy]];

		return YES;
	}
}

- (NSArray<IRCv3ReactionSummary *> *)reactionsForMessageIdentifier:(NSString *)messageIdentifier
														  inTarget:(NSString *)targetName
{
	if (messageIdentifier.length == 0 || targetName.length == 0) {
		return @[];
	}

	NSString *targetKey = targetName.lowercaseString;

	@synchronized (self) {
		_IRCv3TargetReactionsStore *store = self.storesByTarget[targetKey];
		_IRCv3MessageReactionsBucket *bucket = store.bucketsByMessageId[messageIdentifier];

		if (bucket == nil || bucket.reactionOrder.count == 0) {
			return @[];
		}

		NSMutableArray<IRCv3ReactionSummary *> *results = [NSMutableArray arrayWithCapacity:bucket.reactionOrder.count];

		for (NSString *reaction in bucket.reactionOrder) {
			NSArray<NSString *> *senders = bucket.sendersByReaction[reaction];

			if (senders.count > 0) {
				IRCv3ReactionSummary *summary = [[IRCv3ReactionSummary alloc] initWithReaction:reaction senders:senders];
				[results addObject:summary];
			}
		}

		return [results copy];
	}
}

- (NSArray<NSDictionary<NSString *, id> *> *)serializedReactionsForMessageIdentifier:(NSString *)messageIdentifier
																			inTarget:(NSString *)targetName
																	   localNickname:(nullable NSString *)localNickname
{
	NSArray<IRCv3ReactionSummary *> *summaries = [self reactionsForMessageIdentifier:messageIdentifier inTarget:targetName];

	if (summaries.count == 0) {
		return @[];
	}

	NSMutableArray<NSDictionary<NSString *, id> *> *payload = [NSMutableArray arrayWithCapacity:summaries.count];

	for (IRCv3ReactionSummary *summary in summaries) {
		[payload addObject:[summary dictionaryRepresentationWithLocalNickname:localNickname]];
	}

	return [payload copy];
}

- (NSArray<NSString *> *)trackedMessageIdentifiersInTarget:(NSString *)targetName
{
	if (targetName.length == 0) {
		return @[];
	}

	@synchronized (self) {
		_IRCv3TargetReactionsStore *store = self.storesByTarget[targetName.lowercaseString];

		return (store != nil) ? [store.messageOrder copy] : @[];
	}
}

- (void)clearTarget:(NSString *)targetName
{
	if (targetName.length == 0) {
		return;
	}

	@synchronized (self) {
		[self.storesByTarget removeObjectForKey:targetName.lowercaseString];
	}
}

- (void)resetAll
{
	@synchronized (self) {
		[self.storesByTarget removeAllObjects];
	}
}

@end

#pragma mark - IRCv3 SASL Framing & SCRAM-SHA-256 (RFC 7677)

static NSUInteger const IRCv3SASLChunkSize = 400;
static NSUInteger const IRCv3SASLMaxEncodedPayloadLength = 16384;
static NSUInteger const IRCv3SCRAMMinimumIterations = 4096;
static NSUInteger const IRCv3SCRAMMaximumIterations = 1000000;
enum { IRCv3SCRAMRandomNonceByteCount = 24 };

static BOOL IRCv3ConstantTimeEqualBytes(const uint8_t *a, const uint8_t *b, size_t len)
{
	uint8_t diff = 0;

	for (size_t i = 0; i < len; i++) {
		diff |= (uint8_t)(a[i] ^ b[i]);
	}

	return (diff == 0);
}

static void IRCv3SecureZeroMemory(void *ptr, size_t len)
{
	volatile uint8_t *p = (volatile uint8_t *)ptr;

	while (len > 0) {
		*p++ = 0;
		len--;
	}
}

static BOOL IRCv3IsValidSCRAMNonce(NSString * _Nullable nonce)
{
	if (nonce.length == 0 || nonce.length > 256) {
		return NO;
	}

	NSUInteger length = nonce.length;

	for (NSUInteger i = 0; i < length; i++) {
		unichar ch = [nonce characterAtIndex:i];

		/* RFC 5802 printable ASCII excluding ',' (0x2C). */
		if (ch < 0x21 || ch > 0x7E || ch == ',') {
			return NO;
		}
	}

	return YES;
}

static BOOL IRCv3ParseStrictUInt64Token(NSString * _Nullable token, uint64_t *outValue)
{
	if (token.length == 0 || token.length > 20) {
		return NO;
	}

	uint64_t value = 0;
	NSUInteger length = token.length;

	for (NSUInteger i = 0; i < length; i++) {
		unichar ch = [token characterAtIndex:i];

		if (ch < '0' || ch > '9') {
			return NO;
		}

		uint64_t digit = (uint64_t)(ch - '0');

		if (value > (UINT64_MAX - digit) / 10ULL) {
			return NO;
		}

		value = (value * 10ULL) + digit;
	}

	if (outValue != NULL) {
		*outValue = value;
	}

	return YES;
}

NSArray<NSString *> *IRCv3EncodeSASLPayloadChunks(NSData * _Nullable payloadData)
{
	if (payloadData.length == 0) {
		return @[@"+"];
	}

	NSString *encoded = [payloadData base64EncodedStringWithOptions:0];

	if (encoded.length == 0) {
		return @[@"+"];
	}

	NSMutableArray<NSString *> *chunks = [NSMutableArray array];
	NSUInteger offset = 0;
	NSUInteger totalLength = encoded.length;

	while (offset < totalLength) {
		NSUInteger chunkLength = MIN(IRCv3SASLChunkSize, totalLength - offset);
		[chunks addObject:[encoded substringWithRange:NSMakeRange(offset, chunkLength)]];
		offset += chunkLength;
	}

	if ((totalLength % IRCv3SASLChunkSize) == 0) {
		[chunks addObject:@"+"];
	}

	return [chunks copy];
}

NSString * _Nullable IRCv3EscapeSASLUsername(NSString * _Nullable username)
{
	if (username.length == 0) {
		return nil;
	}

	NSUInteger length = username.length;
	NSMutableString *escaped = [NSMutableString stringWithCapacity:length];

	for (NSUInteger i = 0; i < length; i++) {
		unichar ch = [username characterAtIndex:i];

		if (ch < 0x20 || ch == 0x7F) {
			return nil;
		}

		if (ch == '=') {
			[escaped appendString:@"=3D"];
		} else if (ch == ',') {
			[escaped appendString:@"=2C"];
		} else {
			[escaped appendFormat:@"%C", ch];
		}
	}

	return [escaped copy];
}

@interface IRCv3SASLChunkBuffer ()
@property (nonatomic, strong) NSMutableString *accumulatedBase64;
@end

@implementation IRCv3SASLChunkBuffer

- (instancetype)init
{
	if ((self = [super init])) {
		_accumulatedBase64 = [NSMutableString string];
	}

	return self;
}

- (void)reset
{
	[self.accumulatedBase64 setString:@""];
}

- (BOOL)appendEncodedChunk:(NSString *)chunk
	   completePayloadData:(NSData * _Nullable * _Nullable)outPayloadData
					 error:(BOOL * _Nullable)outError
{
	if (outPayloadData != NULL) {
		*outPayloadData = nil;
	}

	if (outError != NULL) {
		*outError = NO;
	}

	if (chunk.length == 0 || chunk.length > IRCv3SASLChunkSize) {
		[self reset];

		if (outError != NULL) {
			*outError = YES;
		}

		return YES;
	}

	BOOL isFinal = NO;

	if ([chunk isEqualToString:@"+"]) {
		isFinal = YES;
	} else {
		if (self.accumulatedBase64.length + chunk.length > IRCv3SASLMaxEncodedPayloadLength) {
			[self reset];

			if (outError != NULL) {
				*outError = YES;
			}

			return YES;
		}

		[self.accumulatedBase64 appendString:chunk];
		isFinal = (chunk.length < IRCv3SASLChunkSize);
	}

	if (isFinal == NO) {
		return NO;
	}

	NSString *encoded = [self.accumulatedBase64 copy];
	[self reset];

	if (encoded.length == 0) {
		if (outPayloadData != NULL) {
			*outPayloadData = [NSData data];
		}

		return YES;
	}

	NSData *decoded = [[NSData alloc] initWithBase64EncodedString:encoded options:0];

	if (decoded == nil) {
		if (outError != NULL) {
			*outError = YES;
		}

		return YES;
	}

	if (outPayloadData != NULL) {
		*outPayloadData = decoded;
	}

	return YES;
}

@end

@interface IRCv3SCRAMSHA256Session ()
@property (nonatomic, assign, readwrite) IRCv3SCRAMState state;
@property (nonatomic, copy) NSString *escapedUsername;
@property (nonatomic, copy) NSString *password;
@property (nonatomic, copy, readwrite) NSString *clientNonce;
@property (nonatomic, copy, nullable) NSString *clientFirstMessageBare;
@property (nonatomic, strong, nullable) NSMutableData *expectedServerSignature;
@end

@implementation IRCv3SCRAMSHA256Session

- (instancetype)init
{
	return [self initWithUsername:@"" password:@"" clientNonce:nil];
}

- (nullable instancetype)initWithUsername:(NSString *)username password:(NSString *)password
{
	return [self initWithUsername:username password:password clientNonce:nil];
}

- (nullable instancetype)initWithUsername:(NSString *)username
								 password:(NSString *)password
							  clientNonce:(nullable NSString *)clientNonce
{
	NSString *escaped = IRCv3EscapeSASLUsername(username);

	if (escaped.length == 0 || password.length == 0) {
		return nil;
	}

	NSString *nonce = clientNonce;

	if (nonce == nil) {
		uint8_t randomBytes[IRCv3SCRAMRandomNonceByteCount];
		arc4random_buf(randomBytes, sizeof(randomBytes));
		NSData *nonceData = [NSData dataWithBytes:randomBytes length:sizeof(randomBytes)];
		IRCv3SecureZeroMemory(randomBytes, sizeof(randomBytes));
		nonce = [nonceData base64EncodedStringWithOptions:0];
	}

	if (IRCv3IsValidSCRAMNonce(nonce) == NO) {
		return nil;
	}

	if ((self = [super init])) {
		_state = IRCv3SCRAMStateInitial;
		_escapedUsername = escaped;
		_password = [password copy];
		_clientNonce = [nonce copy];
	}

	return self;
}

- (void)dealloc
{
	if (_expectedServerSignature != nil) {
		IRCv3SecureZeroMemory(_expectedServerSignature.mutableBytes, _expectedServerSignature.length);
	}
}

- (nullable NSString *)clientFirstMessage
{
	if (self.state != IRCv3SCRAMStateInitial) {
		return nil;
	}

	self.clientFirstMessageBare = [NSString stringWithFormat:@"n=%@,r=%@", self.escapedUsername, self.clientNonce];
	self.state = IRCv3SCRAMStateAwaitingServerFirst;

	return [@"n,," stringByAppendingString:self.clientFirstMessageBare];
}

- (nullable NSString *)processServerFirstMessage:(NSString *)serverFirstMessage
{
	if (self.state != IRCv3SCRAMStateAwaitingServerFirst ||
		self.clientFirstMessageBare.length == 0 ||
		serverFirstMessage.length == 0)
	{
		self.state = IRCv3SCRAMStateFailed;

		return nil;
	}

	NSArray<NSString *> *attributes = [serverFirstMessage componentsSeparatedByString:@","];
	NSString *fullNonce = nil;
	NSString *saltBase64 = nil;
	NSString *iterationString = nil;

	for (NSString *attribute in attributes) {
		if (attribute.length < 2 || [attribute characterAtIndex:1] != '=') {
			self.state = IRCv3SCRAMStateFailed;

			return nil;
		}

		unichar key = [attribute characterAtIndex:0];
		NSString *value = [attribute substringFromIndex:2];

		if (key == 'm') {
			/* RFC 5802 §5.1: mandatory extensions are unsupported and must fail. */
			self.state = IRCv3SCRAMStateFailed;

			return nil;
		} else if (key == 'r') {
			if (fullNonce != nil) {
				self.state = IRCv3SCRAMStateFailed;

				return nil;
			}

			fullNonce = value;
		} else if (key == 's') {
			if (saltBase64 != nil) {
				self.state = IRCv3SCRAMStateFailed;

				return nil;
			}

			saltBase64 = value;
		} else if (key == 'i') {
			if (iterationString != nil) {
				self.state = IRCv3SCRAMStateFailed;

				return nil;
			}

			iterationString = value;
		}
	}

	if (IRCv3IsValidSCRAMNonce(fullNonce) == NO ||
		[fullNonce hasPrefix:self.clientNonce] == NO ||
		fullNonce.length <= self.clientNonce.length)
	{
		self.state = IRCv3SCRAMStateFailed;

		return nil;
	}

	NSData *saltData = (saltBase64.length > 0)
		? [[NSData alloc] initWithBase64EncodedString:saltBase64 options:0]
		: nil;

	if (saltData.length == 0) {
		self.state = IRCv3SCRAMStateFailed;

		return nil;
	}

	uint64_t parsedIterations = 0;

	if (IRCv3ParseStrictUInt64Token(iterationString, &parsedIterations) == NO ||
		parsedIterations < IRCv3SCRAMMinimumIterations ||
		parsedIterations > IRCv3SCRAMMaximumIterations)
	{
		self.state = IRCv3SCRAMStateFailed;

		return nil;
	}

	/* Normalize password UTF-8 bytes and derive SaltedPassword via PBKDF2-HMAC-SHA256. */
	NSData *passwordData = [self.password dataUsingEncoding:NSUTF8StringEncoding];

	if (passwordData.length == 0) {
		self.state = IRCv3SCRAMStateFailed;

		return nil;
	}

	uint8_t saltedPassword[CC_SHA256_DIGEST_LENGTH];
	int pbkdfStatus = CCKeyDerivationPBKDF(kCCPBKDF2,
										   (const char *)passwordData.bytes,
										   passwordData.length,
										   (const uint8_t *)saltData.bytes,
										   saltData.length,
										   kCCPRFHmacAlgSHA256,
										   (uint)parsedIterations,
										   saltedPassword,
										   sizeof(saltedPassword));

	if (pbkdfStatus != kCCSuccess) {
		IRCv3SecureZeroMemory(saltedPassword, sizeof(saltedPassword));
		self.state = IRCv3SCRAMStateFailed;

		return nil;
	}

	/* ClientKey = HMAC(SaltedPassword, "Client Key") */
	static const char clientKeyLabel[] = "Client Key";
	uint8_t clientKey[CC_SHA256_DIGEST_LENGTH];
	CCHmac(kCCHmacAlgSHA256,
		   saltedPassword, sizeof(saltedPassword),
		   clientKeyLabel, sizeof(clientKeyLabel) - 1,
		   clientKey);

	/* StoredKey = SHA256(ClientKey) */
	uint8_t storedKey[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(clientKey, (CC_LONG)sizeof(clientKey), storedKey);

	/* ServerKey = HMAC(SaltedPassword, "Server Key") */
	static const char serverKeyLabel[] = "Server Key";
	uint8_t serverKey[CC_SHA256_DIGEST_LENGTH];
	CCHmac(kCCHmacAlgSHA256,
		   saltedPassword, sizeof(saltedPassword),
		   serverKeyLabel, sizeof(serverKeyLabel) - 1,
		   serverKey);

	IRCv3SecureZeroMemory(saltedPassword, sizeof(saltedPassword));

	/* client-final-message-without-proof = "c=biws,r=" + fullNonce ("biws" == base64("n,,")) */
	NSString *clientFinalWithoutProof = [@"c=biws,r=" stringByAppendingString:fullNonce];
	NSString *authMessage = [NSString stringWithFormat:@"%@,%@,%@",
		self.clientFirstMessageBare, serverFirstMessage, clientFinalWithoutProof];
	NSData *authMessageData = [authMessage dataUsingEncoding:NSUTF8StringEncoding];

	if (authMessageData.length == 0) {
		IRCv3SecureZeroMemory(clientKey, sizeof(clientKey));
		IRCv3SecureZeroMemory(storedKey, sizeof(storedKey));
		IRCv3SecureZeroMemory(serverKey, sizeof(serverKey));
		self.state = IRCv3SCRAMStateFailed;

		return nil;
	}

	/* ClientSignature = HMAC(StoredKey, AuthMessage) */
	uint8_t clientSignature[CC_SHA256_DIGEST_LENGTH];
	CCHmac(kCCHmacAlgSHA256,
		   storedKey, sizeof(storedKey),
		   authMessageData.bytes, authMessageData.length,
		   clientSignature);

	/* ClientProof = ClientKey XOR ClientSignature */
	uint8_t clientProof[CC_SHA256_DIGEST_LENGTH];
	for (size_t i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
		clientProof[i] = (uint8_t)(clientKey[i] ^ clientSignature[i]);
	}

	/* ExpectedServerSignature = HMAC(ServerKey, AuthMessage) */
	NSMutableData *serverSignature = [NSMutableData dataWithLength:CC_SHA256_DIGEST_LENGTH];
	CCHmac(kCCHmacAlgSHA256,
		   serverKey, sizeof(serverKey),
		   authMessageData.bytes, authMessageData.length,
		   serverSignature.mutableBytes);

	NSString *proofBase64 = [[NSData dataWithBytes:clientProof length:sizeof(clientProof)] base64EncodedStringWithOptions:0];

	IRCv3SecureZeroMemory(clientKey, sizeof(clientKey));
	IRCv3SecureZeroMemory(storedKey, sizeof(storedKey));
	IRCv3SecureZeroMemory(serverKey, sizeof(serverKey));
	IRCv3SecureZeroMemory(clientSignature, sizeof(clientSignature));
	IRCv3SecureZeroMemory(clientProof, sizeof(clientProof));

	self.expectedServerSignature = serverSignature;
	self.password = @"";
	self.state = IRCv3SCRAMStateAwaitingServerFinal;

	return [NSString stringWithFormat:@"%@,p=%@", clientFinalWithoutProof, proofBase64];
}

- (BOOL)verifyServerFinalMessage:(NSString *)serverFinalMessage
{
	if (self.state != IRCv3SCRAMStateAwaitingServerFinal ||
		self.expectedServerSignature.length != CC_SHA256_DIGEST_LENGTH ||
		serverFinalMessage.length == 0)
	{
		self.state = IRCv3SCRAMStateFailed;

		return NO;
	}

	NSArray<NSString *> *attributes = [serverFinalMessage componentsSeparatedByString:@","];
	NSString *verifierBase64 = nil;

	for (NSString *attribute in attributes) {
		if (attribute.length < 2 || [attribute characterAtIndex:1] != '=') {
			self.state = IRCv3SCRAMStateFailed;

			return NO;
		}

		unichar key = [attribute characterAtIndex:0];
		NSString *value = [attribute substringFromIndex:2];

		if (key == 'e') {
			self.state = IRCv3SCRAMStateFailed;

			return NO;
		} else if (key == 'v') {
			if (verifierBase64 != nil) {
				self.state = IRCv3SCRAMStateFailed;

				return NO;
			}

			verifierBase64 = value;
		}
	}

	NSData *serverVerifier = (verifierBase64.length > 0)
		? [[NSData alloc] initWithBase64EncodedString:verifierBase64 options:0]
		: nil;

	BOOL matches = (serverVerifier.length == CC_SHA256_DIGEST_LENGTH &&
					IRCv3ConstantTimeEqualBytes((const uint8_t *)serverVerifier.bytes,
												(const uint8_t *)self.expectedServerSignature.bytes,
												CC_SHA256_DIGEST_LENGTH));

	IRCv3SecureZeroMemory(self.expectedServerSignature.mutableBytes, self.expectedServerSignature.length);
	self.expectedServerSignature = nil;

	self.state = matches ? IRCv3SCRAMStateAuthenticated : IRCv3SCRAMStateFailed;

	return matches;
}

@end

#pragma mark - IRCv3 Strict Transport Security (sts)

NSString * const IRCv3STSPolicyStoreUserDefaultsKey = @"IRCv3 -> STS Policy Cache";

static uint64_t const IRCv3STSMaxDurationSeconds = 315360000ULL; /* 10 years */
static NSUInteger const IRCv3STSMaxCachedHosts = 512;

@implementation IRCv3STSPolicy

+ (nullable instancetype)policyWithCapabilityValue:(nullable NSString *)capabilityValue
{
	if (capabilityValue.length == 0) {
		return nil;
	}

	NSArray<NSString *> *pairs = [capabilityValue componentsSeparatedByString:@","];
	uint16_t port = 0;
	BOOL hasDuration = NO;
	uint64_t duration = 0;
	BOOL isPreload = NO;

	for (NSString *rawPair in pairs) {
		if (rawPair.length == 0) {
			continue;
		}

		NSRange eqRange = [rawPair rangeOfString:@"="];
		NSString *key = nil;
		NSString *value = nil;

		if (eqRange.location == NSNotFound) {
			key = rawPair.lowercaseString;
		} else {
			key = [rawPair substringToIndex:eqRange.location].lowercaseString;
			value = [rawPair substringFromIndex:NSMaxRange(eqRange)];
		}

		if ([key isEqualToString:@"port"]) {
			uint64_t parsedPort = 0;

			if (IRCv3ParseStrictUInt64Token(value, &parsedPort) &&
				parsedPort >= 1ULL &&
				parsedPort <= 65535ULL)
			{
				port = (uint16_t)parsedPort;
			}
		} else if ([key isEqualToString:@"duration"]) {
			uint64_t parsedDuration = 0;

			if (IRCv3ParseStrictUInt64Token(value, &parsedDuration)) {
				hasDuration = YES;
				duration = MIN(parsedDuration, IRCv3STSMaxDurationSeconds);
			}
		} else if ([key isEqualToString:@"preload"]) {
			isPreload = YES;
		}
	}

	if (port == 0 && hasDuration == NO) {
		return nil;
	}

	IRCv3STSPolicy *policy = [IRCv3STSPolicy new];
	policy->_port = port;
	policy->_hasDuration = hasDuration;
	policy->_duration = duration;
	policy->_isPreload = isPreload;

	return policy;
}

@end

@implementation IRCv3STSCachedPolicy

- (instancetype)initWithHostname:(NSString *)hostname
							port:(uint16_t)port
						duration:(uint64_t)duration
					   expiresAt:(NSTimeInterval)expiresAt
{
	if ((self = [super init])) {
		_hostname = [hostname copy];
		_port = port;
		_duration = duration;
		_expiresAt = expiresAt;
	}

	return self;
}

- (BOOL)isExpiredAtTimestamp:(NSTimeInterval)timestamp
{
	return (timestamp >= self.expiresAt);
}

@end

@interface IRCv3STSPolicyStore ()
@property (nonatomic, strong, nullable) NSUserDefaults *userDefaults;
@property (nonatomic, copy, nullable) NSString *storageKey;
@property (nonatomic, strong) NSMutableDictionary<NSString *, IRCv3STSCachedPolicy *> *policiesByHost;
@end

@implementation IRCv3STSPolicyStore

+ (instancetype)sharedStore
{
	static IRCv3STSPolicyStore *shared = nil;
	static dispatch_once_t onceToken;

	dispatch_once(&onceToken, ^{
		shared = [[IRCv3STSPolicyStore alloc] initWithUserDefaults:[NSUserDefaults standardUserDefaults]
														storageKey:IRCv3STSPolicyStoreUserDefaultsKey];
	});

	return shared;
}

- (instancetype)init
{
	return [self initWithUserDefaults:nil storageKey:nil];
}

- (instancetype)initWithUserDefaults:(nullable NSUserDefaults *)userDefaults
						  storageKey:(nullable NSString *)storageKey
{
	if ((self = [super init])) {
		_userDefaults = userDefaults;
		_storageKey = [storageKey copy];
		_policiesByHost = [NSMutableDictionary dictionary];

		[self _loadFromDefaultsLocked];
	}

	return self;
}

+ (nullable NSString *)_normalizedHostname:(NSString *)hostname
{
	NSString *trimmed = [[hostname stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];

	return (trimmed.length > 0) ? trimmed : nil;
}

- (void)_loadFromDefaultsLocked
{
	if (self.userDefaults == nil || self.storageKey.length == 0) {
		return;
	}

	id stored = [self.userDefaults objectForKey:self.storageKey];

	if ([stored isKindOfClass:[NSDictionary class]] == NO) {
		return;
	}

	NSDictionary *dict = (NSDictionary *)stored;

	[dict enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
		(void)stop;

		if ([key isKindOfClass:[NSString class]] == NO || [obj isKindOfClass:[NSDictionary class]] == NO) {
			return;
		}

		NSString *host = [self.class _normalizedHostname:(NSString *)key];
		NSDictionary *entry = (NSDictionary *)obj;
		NSNumber *portNum = entry[@"port"];
		NSNumber *durationNum = entry[@"duration"];
		NSNumber *expiresNum = entry[@"expiresAt"];

		if (host == nil ||
			[portNum isKindOfClass:[NSNumber class]] == NO ||
			[durationNum isKindOfClass:[NSNumber class]] == NO ||
			[expiresNum isKindOfClass:[NSNumber class]] == NO)
		{
			return;
		}

		NSInteger rawPort = portNum.integerValue;

		if (rawPort < 1 || rawPort > 65535) {
			return;
		}

		IRCv3STSCachedPolicy *cached =
		[[IRCv3STSCachedPolicy alloc] initWithHostname:host
												  port:(uint16_t)rawPort
											  duration:durationNum.unsignedLongLongValue
											 expiresAt:expiresNum.doubleValue];

		self.policiesByHost[host] = cached;
	}];
}

- (void)_persistToDefaultsLocked
{
	if (self.userDefaults == nil || self.storageKey.length == 0) {
		return;
	}

	NSMutableDictionary<NSString *, NSDictionary<NSString *, NSNumber *> *> *serialized =
		[NSMutableDictionary dictionaryWithCapacity:self.policiesByHost.count];

	[self.policiesByHost enumerateKeysAndObjectsUsingBlock:^(NSString *host, IRCv3STSCachedPolicy *policy, BOOL *stop) {
		(void)stop;

		serialized[host] = @{
			@"port" : @(policy.port),
			@"duration" : @(policy.duration),
			@"expiresAt" : @(policy.expiresAt)
		};
	}];

	[self.userDefaults setObject:serialized forKey:self.storageKey];
}

- (nullable IRCv3STSCachedPolicy *)activePolicyForHostname:(NSString *)hostname
											   atTimestamp:(NSTimeInterval)timestamp
{
	NSString *host = [self.class _normalizedHostname:hostname];

	if (host == nil) {
		return nil;
	}

	@synchronized (self) {
		IRCv3STSCachedPolicy *cached = self.policiesByHost[host];

		if (cached == nil) {
			return nil;
		}

		if ([cached isExpiredAtTimestamp:timestamp]) {
			[self.policiesByHost removeObjectForKey:host];
			[self _persistToDefaultsLocked];

			return nil;
		}

		return cached;
	}
}

- (void)applyPolicy:(IRCv3STSPolicy *)policy
  forSecureHostname:(NSString *)hostname
	  connectedPort:(uint16_t)connectedPort
		atTimestamp:(NSTimeInterval)timestamp
{
	if (policy == nil || policy.hasDuration == NO) {
		return;
	}

	NSString *host = [self.class _normalizedHostname:hostname];

	if (host == nil) {
		return;
	}

	@synchronized (self) {
		if (policy.duration == 0) {
			if (self.policiesByHost[host] != nil) {
				[self.policiesByHost removeObjectForKey:host];
				[self _persistToDefaultsLocked];
			}

			return;
		}

		if (connectedPort == 0) {
			return;
		}

		if (self.policiesByHost[host] == nil && self.policiesByHost.count >= IRCv3STSMaxCachedHosts) {
			/* Evict the earliest-expiring entry when at capacity. */
			NSString *evictKey = nil;
			NSTimeInterval earliestExpiry = DBL_MAX;

			for (NSString *existingHost in self.policiesByHost) {
				NSTimeInterval exp = self.policiesByHost[existingHost].expiresAt;

				if (exp < earliestExpiry) {
					earliestExpiry = exp;
					evictKey = existingHost;
				}
			}

			if (evictKey != nil) {
				[self.policiesByHost removeObjectForKey:evictKey];
			}
		}

		uint64_t clampedDuration = MIN(policy.duration, IRCv3STSMaxDurationSeconds);
		NSTimeInterval expiresAt = timestamp + (NSTimeInterval)clampedDuration;

		self.policiesByHost[host] = [[IRCv3STSCachedPolicy alloc] initWithHostname:host
																			  port:connectedPort
																		  duration:clampedDuration
																		 expiresAt:expiresAt];

		[self _persistToDefaultsLocked];
	}
}

- (void)removePolicyForHostname:(NSString *)hostname
{
	NSString *host = [self.class _normalizedHostname:hostname];

	if (host == nil) {
		return;
	}

	@synchronized (self) {
		if (self.policiesByHost[host] != nil) {
			[self.policiesByHost removeObjectForKey:host];
			[self _persistToDefaultsLocked];
		}
	}
}

- (void)resetAll
{
	@synchronized (self) {
		[self.policiesByHost removeAllObjects];

		if (self.userDefaults != nil && self.storageKey.length > 0) {
			[self.userDefaults removeObjectForKey:self.storageKey];
		}
	}
}

@end

#pragma mark - IRCv3 Multiline (draft/multiline)

static NSUInteger const IRCv3MultilineMaxBytesCeiling = 65536;
static NSUInteger const IRCv3MultilineDefaultMaxLinesSafetyCap = 100;
static NSUInteger const IRCv3MultilineDefaultSingleLineByteBudget = 400;

@implementation IRCv3MultilineLimits

+ (nullable instancetype)limitsWithCapabilityValue:(nullable NSString *)capabilityValue
{
	if (capabilityValue.length == 0) {
		return nil;
	}

	NSArray<NSString *> *pairs = [capabilityValue componentsSeparatedByString:@","];
	uint64_t parsedMaxBytes = 0;
	uint64_t parsedMaxLines = 0;

	for (NSString *rawPair in pairs) {
		if (rawPair.length == 0) {
			continue;
		}

		NSRange eqRange = [rawPair rangeOfString:@"="];

		if (eqRange.location == NSNotFound) {
			continue;
		}

		NSString *key = [rawPair substringToIndex:eqRange.location].lowercaseString;
		NSString *value = [rawPair substringFromIndex:NSMaxRange(eqRange)];

		if ([key isEqualToString:@"max-bytes"]) {
			uint64_t val = 0;

			if (IRCv3ParseStrictUInt64Token(value, &val) && val > 0ULL) {
				parsedMaxBytes = MIN(val, (uint64_t)IRCv3MultilineMaxBytesCeiling);
			}
		} else if ([key isEqualToString:@"max-lines"]) {
			uint64_t val = 0;

			if (IRCv3ParseStrictUInt64Token(value, &val) && val > 0ULL) {
				parsedMaxLines = MIN(val, (uint64_t)IRCv3MultilineDefaultMaxLinesSafetyCap);
			}
		}
	}

	/* Per IRCv3 draft/multiline spec, max-bytes MUST be present and positive. */
	if (parsedMaxBytes == 0ULL) {
		return nil;
	}

	IRCv3MultilineLimits *limits = [IRCv3MultilineLimits new];
	limits->_maxBytes = (NSUInteger)parsedMaxBytes;
	limits->_maxLines = (NSUInteger)parsedMaxLines;

	return limits;
}

@end

@implementation IRCv3MultilineBatchLine

+ (instancetype)lineWithText:(NSString *)text isConcatenation:(BOOL)isConcatenation
{
	IRCv3MultilineBatchLine *line = [IRCv3MultilineBatchLine new];
	line->_text = [text copy] ?: @"";
	line->_isConcatenation = isConcatenation;

	return line;
}

@end

NSString *IRCv3AssembleIncomingMultilineText(NSArray<IRCv3MultilineBatchLine *> *lines)
{
	if (lines.count == 0) {
		return @"";
	}

	NSMutableString *assembled = [NSMutableString string];

	for (NSUInteger i = 0; i < lines.count; i++) {
		IRCv3MultilineBatchLine *line = lines[i];

		if (i > 0 && line.isConcatenation == NO) {
			[assembled appendString:@"\n"];
		}

		if (line.text.length > 0) {
			[assembled appendString:line.text];
		}
	}

	return [assembled copy];
}

static NSArray<NSString *> *IRCv3SplitStringByUTF8ByteBudget(NSString *line, NSUInteger byteBudget)
{
	if (line.length == 0 || [line lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= byteBudget) {
		return @[line];
	}

	NSMutableArray<NSString *> *chunks = [NSMutableArray array];
	NSUInteger totalLength = line.length;
	NSUInteger cursor = 0;

	while (cursor < totalLength) {
		NSUInteger chunkStart = cursor;
		NSUInteger chunkEnd = cursor;
		NSUInteger chunkBytes = 0;

		while (chunkEnd < totalLength) {
			NSRange graphemeRange = [line rangeOfComposedCharacterSequenceAtIndex:chunkEnd];
			NSString *grapheme = [line substringWithRange:graphemeRange];
			NSUInteger graphemeBytes = [grapheme lengthOfBytesUsingEncoding:NSUTF8StringEncoding];

			if (chunkEnd > chunkStart && (chunkBytes + graphemeBytes) > byteBudget) {
				break;
			}

			chunkEnd = NSMaxRange(graphemeRange);
			chunkBytes += graphemeBytes;

			if (chunkBytes >= byteBudget) {
				break;
			}
		}

		[chunks addObject:[line substringWithRange:NSMakeRange(chunkStart, chunkEnd - chunkStart)]];
		cursor = chunkEnd;
	}

	return [chunks copy];
}

NSArray<IRCv3MultilineBatchLine *> * _Nullable IRCv3BuildOutgoingMultilineLines(NSString *text,
																				 NSUInteger maxBytes,
																				 NSUInteger maxLines,
																				 NSUInteger singleLineByteBudget)
{
	if (text.length == 0 || maxBytes == 0) {
		return nil;
	}

	NSUInteger budget = (singleLineByteBudget > 0) ? singleLineByteBudget : IRCv3MultilineDefaultSingleLineByteBudget;

	/* Normalize CRLF and lone CR to LF. */
	NSString *normalized = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
	normalized = [normalized stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];

	BOOL hasNewline = ([normalized rangeOfString:@"\n"].location != NSNotFound);
	NSUInteger totalUTF8Bytes = [normalized lengthOfBytesUsingEncoding:NSUTF8StringEncoding];

	/* Fits in a single ordinary IRC line with no line breaks -> no batch overhead needed. */
	if (hasNewline == NO && totalUTF8Bytes <= budget) {
		return nil;
	}

	/* Exceeds server's advertised max-bytes limit -> fall back to legacy splitting. */
	if (totalUTF8Bytes > maxBytes) {
		return nil;
	}

	NSUInteger effectiveMaxLines = (maxLines > 0)
		? MIN(maxLines, IRCv3MultilineDefaultMaxLinesSafetyCap)
		: IRCv3MultilineDefaultMaxLinesSafetyCap;

	NSArray<NSString *> *rawLines = [normalized componentsSeparatedByString:@"\n"];
	NSMutableArray<IRCv3MultilineBatchLine *> *result = [NSMutableArray arrayWithCapacity:rawLines.count];

	for (NSString *rawLine in rawLines) {
		if (rawLine.length == 0) {
			[result addObject:[IRCv3MultilineBatchLine lineWithText:@"" isConcatenation:NO]];
		} else {
			NSArray<NSString *> *pieces = IRCv3SplitStringByUTF8ByteBudget(rawLine, budget);

			for (NSUInteger i = 0; i < pieces.count; i++) {
				[result addObject:[IRCv3MultilineBatchLine lineWithText:pieces[i] isConcatenation:(i > 0)]];
			}
		}

		if (result.count > effectiveMaxLines) {
			return nil;
		}
	}

	if (result.count < 2) {
		return nil;
	}

	return [result copy];
}

NSArray<NSString *> * _Nullable IRCv3MultilineBatchWireLines(NSString *batchReference,
															  NSString *batchType,
															  NSString *command,
															  NSString *target,
															  NSArray<IRCv3MultilineBatchLine *> *lines,
															  NSDictionary<NSString *, NSString *> * _Nullable batchTags,
															  NSString *concatTagKey)
{
	if (batchReference.length == 0 ||
		batchType.length == 0 ||
		command.length == 0 ||
		target.length == 0 ||
		lines.count == 0 ||
		concatTagKey.length == 0)
	{
		return nil;
	}

	if ([batchReference rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound ||
		[target rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound)
	{
		return nil;
	}

	NSMutableArray<NSString *> *wireLines = [NSMutableArray arrayWithCapacity:(lines.count + 2)];

	NSString *openBody = [NSString stringWithFormat:@"BATCH +%@ %@ %@", batchReference, batchType, target];
	NSString *openLine = IRCv3PrependMessageTagsToLine(batchTags, openBody);

	if (openLine == nil) {
		return nil;
	}

	[wireLines addObject:openLine];

	for (IRCv3MultilineBatchLine *line in lines) {
		NSMutableDictionary<NSString *, NSString *> *childTags = [NSMutableDictionary dictionaryWithCapacity:2];
		childTags[@"batch"] = batchReference;

		if (line.isConcatenation) {
			childTags[concatTagKey] = @"";
		}

		NSString *childBody = [NSString stringWithFormat:@"%@ %@ :%@", command, target, line.text];
		NSString *childWire = IRCv3PrependMessageTagsToLine(childTags, childBody);

		if (childWire == nil) {
			return nil;
		}

		[wireLines addObject:childWire];
	}

	[wireLines addObject:[NSString stringWithFormat:@"BATCH -%@", batchReference]];

	return [wireLines copy];
}

#pragma mark - Per-Server Disabled Capabilities

static NSString *IRCv3StripDraftCapabilityPrefix(NSString *normalizedCapability)
{
	if ([normalizedCapability hasPrefix:@"draft/"] && normalizedCapability.length > 6) {
		return [normalizedCapability substringFromIndex:6];
	}

	return normalizedCapability;
}

NSString * _Nullable IRCv3NormalizeCapabilityName(NSString * _Nullable capabilityName)
{
	if (capabilityName.length == 0) {
		return nil;
	}

	NSString *trimmed = [capabilityName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

	if (trimmed.length == 0) {
		return nil;
	}

	while (trimmed.length > 0) {
		unichar first = [trimmed characterAtIndex:0];

		if (first == '-' || first == '~' || first == '=') {
			trimmed = [trimmed substringFromIndex:1];
		} else {
			break;
		}
	}

	NSRange eqRange = [trimmed rangeOfString:@"="];

	if (eqRange.location != NSNotFound) {
		trimmed = [trimmed substringToIndex:eqRange.location];
	}

	if (trimmed.length == 0) {
		return nil;
	}

	if ([trimmed rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound) {
		return nil;
	}

	return trimmed.lowercaseString;
}

NSArray<NSString *> *IRCv3NormalizedDisabledCapabilities(NSArray<NSString *> * _Nullable rawCapabilities)
{
	if (rawCapabilities.count == 0) {
		return @[];
	}

	NSMutableArray<NSString *> *result = [NSMutableArray arrayWithCapacity:rawCapabilities.count];
	NSMutableSet<NSString *> *seen = [NSMutableSet setWithCapacity:rawCapabilities.count];

	for (id item in rawCapabilities) {
		if ([item isKindOfClass:[NSString class]] == NO) {
			continue;
		}

		NSString *normalized = IRCv3NormalizeCapabilityName((NSString *)item);

		if (normalized.length > 0 && [seen containsObject:normalized] == NO) {
			[seen addObject:normalized];
			[result addObject:normalized];
		}
	}

	return [result copy];
}

BOOL IRCv3IsCapabilityDisabled(NSString * _Nullable capabilityName,
							   NSArray<NSString *> * _Nullable disabledCapabilities)
{
	if (disabledCapabilities.count == 0) {
		return NO;
	}

	NSString *normalized = IRCv3NormalizeCapabilityName(capabilityName);

	if (normalized.length == 0) {
		return NO;
	}

	NSString *canonical = IRCv3StripDraftCapabilityPrefix(normalized);

	for (id entry in disabledCapabilities) {
		if ([entry isKindOfClass:[NSString class]] == NO) {
			continue;
		}

		NSString *entryNormalized = IRCv3NormalizeCapabilityName((NSString *)entry);

		if (entryNormalized.length == 0) {
			continue;
		}

		if ([normalized isEqualToString:entryNormalized] ||
			[canonical isEqualToString:IRCv3StripDraftCapabilityPrefix(entryNormalized)])
		{
			return YES;
		}
	}

	return NO;
}

#pragma mark - Wake-Aware Exponential Reconnect Policy

NSTimeInterval const IRCv3ReconnectInitialInterval = 20.0;
NSTimeInterval const IRCv3ReconnectMaximumInterval = 300.0;
NSTimeInterval const IRCv3ReconnectPostWakeDelay = 8.0;

BOOL IRCv3IsFatalAuthOrBanNumeric(NSUInteger numeric,
								  NSString * _Nullable * _Nullable outReason)
{
	if (outReason != NULL) {
		*outReason = nil;
	}

	switch (numeric) {
		case 464: /* ERR_PASSWDMISMATCH */
		{
			if (outReason != NULL) {
				*outReason = @"server password rejected (464)";
			}

			return YES;
		}
		case 465: /* ERR_YOUREBANNEDCREEP */
		{
			if (outReason != NULL) {
				*outReason = @"banned from server (465)";
			}

			return YES;
		}
		case 902: /* ERR_NICKLOCKED */
		{
			if (outReason != NULL) {
				*outReason = @"SASL account locked (902)";
			}

			return YES;
		}
		default:
			return NO;
	}
}

BOOL IRCv3IsFatalDisconnectErrorMessage(NSString * _Nullable errorMessage,
										NSString * _Nullable * _Nullable outReason)
{
	if (outReason != NULL) {
		*outReason = nil;
	}

	if (errorMessage.length == 0) {
		return NO;
	}

	NSString *lower = errorMessage.lowercaseString;

	if ([lower containsString:@"(excess flood)"]) {
		if (outReason != NULL) {
			*outReason = @"excess flood";
		}

		return YES;
	}

	if ([lower containsString:@"(max sendq exceeded)"]) {
		if (outReason != NULL) {
			*outReason = @"max SendQ exceeded";
		}

		return YES;
	}

	NSArray<NSString *> *banMarkers = @[
		@"k-lined",
		@"k-line",
		@"g-lined",
		@"g-line",
		@"z-lined",
		@"z-line",
		@"d-lined",
		@"d-line",
		@"akill",
		@"autokill",
		@"you are banned",
		@"banned from",
		@"blacklisted",
		@"bad password",
		@"invalid password",
		@"access denied",
		@"unauthorized connection"
	];

	for (NSString *marker in banMarkers) {
		if ([lower containsString:marker]) {
			if (outReason != NULL) {
				*outReason = marker;
			}

			return YES;
		}
	}

	return NO;
}

@interface IRCv3ReconnectPolicy ()
@property (nonatomic, assign, readwrite) NSUInteger attemptCount;
@property (nonatomic, assign, readwrite) NSTimeInterval currentInterval;
@property (nonatomic, assign, readwrite) BOOL hasPendingReconnectAfterWake;
@property (nonatomic, assign, readwrite) BOOL suppressedDueToFatalError;
@property (nonatomic, copy, readwrite, nullable) NSString *fatalErrorReason;
@end

@implementation IRCv3ReconnectPolicy

- (instancetype)init
{
	if ((self = [super init])) {
		_currentInterval = IRCv3ReconnectInitialInterval;
	}

	return self;
}

- (NSTimeInterval)nextDelayForReconnectAttempt
{
	if (self.suppressedDueToFatalError) {
		return 0.0;
	}

	NSTimeInterval delay = IRCv3ReconnectInitialInterval;

	if (self.attemptCount > 0) {
		NSUInteger shift = MIN(self.attemptCount, 6);
		delay = IRCv3ReconnectInitialInterval * (double)(1UL << shift);

		if (delay > IRCv3ReconnectMaximumInterval) {
			delay = IRCv3ReconnectMaximumInterval;
		}
	}

	self.attemptCount += 1;
	self.currentInterval = delay;

	return delay;
}

- (void)markReconnectDeferredForSleep
{
	if (self.suppressedDueToFatalError) {
		return;
	}

	self.hasPendingReconnectAfterWake = YES;
}

- (NSTimeInterval)consumeWakeDelayIfPending
{
	if (self.suppressedDueToFatalError || self.hasPendingReconnectAfterWake == NO) {
		self.hasPendingReconnectAfterWake = NO;

		return 0.0;
	}

	self.hasPendingReconnectAfterWake = NO;

	return IRCv3ReconnectPostWakeDelay;
}

- (void)markFatalErrorWithReason:(NSString *)reason
{
	self.suppressedDueToFatalError = YES;
	self.hasPendingReconnectAfterWake = NO;
	self.fatalErrorReason = (reason.length > 0) ? [reason copy] : @"fatal server error";
}

- (void)resetForSuccessfulConnection
{
	self.attemptCount = 0;
	self.currentInterval = IRCv3ReconnectInitialInterval;
	self.hasPendingReconnectAfterWake = NO;
	self.suppressedDueToFatalError = NO;
	self.fatalErrorReason = nil;
}

- (void)resetForManualConnect
{
	[self resetForSuccessfulConnection];
}

@end

#pragma mark - Offline Unsent Message Store

NSUInteger const IRCv3UnsentMessageStoreDefaultCapacity = 64;

@interface IRCv3UnsentMessageRecord ()
@property (nonatomic, copy, readwrite) NSString *token;
@property (nonatomic, copy, readwrite) NSString *targetName;
@property (nonatomic, copy, readwrite) NSString *text;
@property (nonatomic, assign, readwrite) NSUInteger commandTag;
@property (nonatomic, copy, readwrite, nullable) NSString *replyToMessageIdentifier;
@property (nonatomic, assign, readwrite) NSTimeInterval createdAt;
@end

@implementation IRCv3UnsentMessageRecord
@end

@interface IRCv3UnsentMessageStore ()
@property (nonatomic, assign, readwrite) NSUInteger capacity;
@property (nonatomic, assign) NSUInteger sequenceCounter;
@property (nonatomic, strong) NSMutableOrderedSet<NSString *> *orderedTokens;
@property (nonatomic, strong) NSMutableDictionary<NSString *, IRCv3UnsentMessageRecord *> *recordsByToken;
@end

@implementation IRCv3UnsentMessageStore

- (instancetype)init
{
	return [self initWithCapacity:IRCv3UnsentMessageStoreDefaultCapacity];
}

- (instancetype)initWithCapacity:(NSUInteger)capacity
{
	if ((self = [super init])) {
		_capacity = (capacity > 0) ? capacity : IRCv3UnsentMessageStoreDefaultCapacity;
		_orderedTokens = [NSMutableOrderedSet orderedSetWithCapacity:16];
		_recordsByToken = [NSMutableDictionary dictionaryWithCapacity:16];
	}

	return self;
}

- (nullable NSString *)storeMessageText:(NSString *)text
							 targetName:(NSString *)targetName
							 commandTag:(NSUInteger)commandTag
			   replyToMessageIdentifier:(nullable NSString *)replyToMessageIdentifier
{
	if (text.length == 0 || targetName.length == 0) {
		return nil;
	}

	@synchronized (self) {
		self.sequenceCounter += 1;

		NSString *token = [NSString stringWithFormat:@"unsent-%lu", (unsigned long)self.sequenceCounter];

		IRCv3UnsentMessageRecord *record = [IRCv3UnsentMessageRecord new];
		record.token = token;
		record.targetName = targetName;
		record.text = text;
		record.commandTag = commandTag;
		record.replyToMessageIdentifier = IRCv3IsValidMessageIdentifier(replyToMessageIdentifier)
			? [replyToMessageIdentifier copy]
			: nil;
		record.createdAt = [NSDate timeIntervalSinceReferenceDate];

		[self.orderedTokens addObject:token];
		self.recordsByToken[token] = record;

		while (self.orderedTokens.count > self.capacity) {
			NSString *evicted = self.orderedTokens.firstObject;
			[self.orderedTokens removeObjectAtIndex:0];

			if (evicted != nil) {
				[self.recordsByToken removeObjectForKey:evicted];
			}
		}

		return token;
	}
}

- (nullable IRCv3UnsentMessageRecord *)recordForToken:(nullable NSString *)token
{
	if (token.length == 0) {
		return nil;
	}

	@synchronized (self) {
		return self.recordsByToken[token];
	}
}

- (nullable IRCv3UnsentMessageRecord *)consumeRecordForToken:(nullable NSString *)token
{
	if (token.length == 0) {
		return nil;
	}

	@synchronized (self) {
		IRCv3UnsentMessageRecord *record = self.recordsByToken[token];

		if (record != nil) {
			[self.recordsByToken removeObjectForKey:token];
			[self.orderedTokens removeObject:token];
		}

		return record;
	}
}

- (void)removeRecordsForTarget:(nullable NSString *)targetName
{
	if (targetName.length == 0) {
		return;
	}

	NSString *lowerTarget = targetName.lowercaseString;

	@synchronized (self) {
		NSMutableArray<NSString *> *toRemove = [NSMutableArray array];

		for (NSString *token in self.orderedTokens) {
			IRCv3UnsentMessageRecord *record = self.recordsByToken[token];

			if (record != nil && [record.targetName.lowercaseString isEqualToString:lowerTarget]) {
				[toRemove addObject:token];
			}
		}

		for (NSString *token in toRemove) {
			[self.recordsByToken removeObjectForKey:token];
			[self.orderedTokens removeObject:token];
		}
	}
}

- (void)resetAll
{
	@synchronized (self) {
		[self.recordsByToken removeAllObjects];
		[self.orderedTokens removeAllObjects];
	}
}

@end


#pragma mark - Shared Block 7 helpers

static BOOL _IRCv3StringHasForbiddenCharacters(NSString *string)
{
	static NSCharacterSet *forbidden = nil;
	static dispatch_once_t onceToken;

	dispatch_once(&onceToken, ^{
		NSMutableCharacterSet *set = [[NSCharacterSet controlCharacterSet] mutableCopy];
		[set addCharactersInRange:NSMakeRange(0x2028, 2)]; // line/paragraph separators
		forbidden = [set copy];
	});

	return ([string rangeOfCharacterFromSet:forbidden].location != NSNotFound);
}

static BOOL _IRCv3IsPlainToken(NSString * _Nullable string)
{
	if (string.length == 0 || [string hasPrefix:@":"]) {
		return NO;
	}

	if ([string rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound) {
		return NO;
	}

	return (_IRCv3StringHasForbiddenCharacters(string) == NO);
}

static NSString * _Nullable _IRCv3TrimmedNonEmpty(NSString * _Nullable string)
{
	if ([string isKindOfClass:[NSString class]] == NO) {
		return nil;
	}

	NSString *trimmed = [string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

	return (trimmed.length > 0 ? trimmed : nil);
}

static NSString * _Nullable _IRCv3TrailingText(NSString * _Nullable string)
{
	if (string.length == 0 || _IRCv3StringHasForbiddenCharacters(string)) {
		return nil;
	}

	return string;
}

#pragma mark - IRCv3 Metadata (draft/metadata-2)

NSString * const IRCv3MetadataKeyAvatar = @"avatar";
NSString * const IRCv3MetadataKeyDisplayName = @"display-name";
NSString * const IRCv3MetadataKeyColor = @"color";
NSString * const IRCv3MetadataKeyStatus = @"status";
NSString * const IRCv3MetadataKeyHomepage = @"homepage";

NSUInteger const IRCv3MetadataMaximumURLLength = 512;
NSUInteger const IRCv3MetadataMaximumDisplayNameLength = 64;
NSUInteger const IRCv3MetadataMaximumStatusLength = 300;

NSArray<NSString *> *IRCv3MetadataProfileKeys(void)
{
	return @[IRCv3MetadataKeyAvatar,
			 IRCv3MetadataKeyDisplayName,
			 IRCv3MetadataKeyColor,
			 IRCv3MetadataKeyStatus,
			 IRCv3MetadataKeyHomepage];
}

static BOOL _IRCv3IsValidWebURLString(NSString * _Nullable urlString, BOOL requireHTTPS)
{
	if (urlString.length == 0 || urlString.length > IRCv3MetadataMaximumURLLength) {
		return NO;
	}

	if (_IRCv3IsPlainToken(urlString) == NO) {
		return NO;
	}

	NSURLComponents *components = [NSURLComponents componentsWithString:urlString];

	if (components == nil || components.host.length == 0) {
		return NO;
	}

	NSString *scheme = components.scheme.lowercaseString;

	if ([scheme isEqualToString:@"https"]) {
		return YES;
	}

	return (requireHTTPS == NO && [scheme isEqualToString:@"http"]);
}

BOOL IRCv3IsValidAvatarURLString(NSString * _Nullable urlString)
{
	return _IRCv3IsValidWebURLString(urlString, YES);
}

NSString * _Nullable IRCv3NormalizedMetadataColor(NSString * _Nullable colorString)
{
	NSString *trimmed = _IRCv3TrimmedNonEmpty(colorString);

	if (trimmed == nil || [trimmed hasPrefix:@"#"] == NO) {
		return nil;
	}

	NSString *hex = [trimmed substringFromIndex:1].lowercaseString;

	if (hex.length != 3 && hex.length != 6) {
		return nil;
	}

	NSCharacterSet *nonHex = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet];

	if ([hex rangeOfCharacterFromSet:nonHex].location != NSNotFound) {
		return nil;
	}

	if (hex.length == 3) {
		unichar c0 = [hex characterAtIndex:0];
		unichar c1 = [hex characterAtIndex:1];
		unichar c2 = [hex characterAtIndex:2];

		hex = [NSString stringWithFormat:@"%C%C%C%C%C%C", c0, c0, c1, c1, c2, c2];
	}

	return [@"#" stringByAppendingString:hex];
}

NSString * _Nullable IRCv3SanitizedMetadataValue(NSString *key, NSString * _Nullable value)
{
	NSCParameterAssert(key != nil);

	NSString *trimmed = _IRCv3TrimmedNonEmpty(value);

	if (trimmed == nil) {
		return nil;
	}

	NSString *keyLowercase = key.lowercaseString;

	if ([keyLowercase isEqualToString:IRCv3MetadataKeyAvatar]) {
		return (IRCv3IsValidAvatarURLString(trimmed) ? trimmed : nil);
	}

	if ([keyLowercase isEqualToString:IRCv3MetadataKeyHomepage]) {
		return (_IRCv3IsValidWebURLString(trimmed, NO) ? trimmed : nil);
	}

	if ([keyLowercase isEqualToString:IRCv3MetadataKeyColor]) {
		return IRCv3NormalizedMetadataColor(trimmed);
	}

	if (_IRCv3StringHasForbiddenCharacters(trimmed)) {
		return nil;
	}

	NSUInteger maximumLength = IRCv3MetadataMaximumStatusLength;

	if ([keyLowercase isEqualToString:IRCv3MetadataKeyDisplayName]) {
		maximumLength = IRCv3MetadataMaximumDisplayNameLength;
	}

	if (trimmed.length > maximumLength) {
		return nil;
	}

	return trimmed;
}

static BOOL _IRCv3IsValidMetadataKey(NSString * _Nullable key)
{
	if (key.length == 0 || key.length > 64) {
		return NO;
	}

	/* metadata-2 keys: a-z 0-9 _ . / - */
	NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789_./-"] invertedSet];

	return ([key.lowercaseString rangeOfCharacterFromSet:invalid].location == NSNotFound);
}

NSDictionary<NSString *, NSString *> *IRCv3SanitizedMetadataProfile(NSDictionary * _Nullable profile)
{
	if ([profile isKindOfClass:[NSDictionary class]] == NO || profile.count == 0) {
		return @{};
	}

	NSMutableDictionary<NSString *, NSString *> *sanitized = [NSMutableDictionary dictionary];

	for (NSString *key in IRCv3MetadataProfileKeys()) {
		id rawValue = profile[key];

		if ([rawValue isKindOfClass:[NSString class]] == NO) {
			continue;
		}

		NSString *value = IRCv3SanitizedMetadataValue(key, rawValue);

		if (value != nil) {
			sanitized[key] = value;
		}
	}

	return [sanitized copy];
}

NSArray<NSString *> *IRCv3MetadataSetCommandLines(NSDictionary<NSString *, NSString *> * _Nullable profile,
												  NSDictionary<NSString *, NSString *> * _Nullable published)
{
	NSDictionary<NSString *, NSString *> *desired = IRCv3SanitizedMetadataProfile(profile);
	NSDictionary<NSString *, NSString *> *current = IRCv3SanitizedMetadataProfile(published);

	NSMutableArray<NSString *> *lines = [NSMutableArray array];

	for (NSString *key in IRCv3MetadataProfileKeys()) {
		NSString *desiredValue = desired[key];
		NSString *currentValue = current[key];

		if (desiredValue != nil) {
			if (currentValue == nil || [currentValue isEqualToString:desiredValue] == NO) {
				[lines addObject:[NSString stringWithFormat:@"METADATA * SET %@ :%@", key, desiredValue]];
			}
		} else if (currentValue != nil) {
			[lines addObject:[NSString stringWithFormat:@"METADATA * SET %@", key]];
		}
	}

	return [lines copy];
}

NSString * _Nullable IRCv3MetadataSubscribeCommandLine(NSArray<NSString *> * _Nullable keys)
{
	NSMutableArray<NSString *> *validKeys = [NSMutableArray array];

	for (NSString *key in keys) {
		if ([key isKindOfClass:[NSString class]] && _IRCv3IsValidMetadataKey(key)) {
			[validKeys addObject:key.lowercaseString];
		}
	}

	if (validKeys.count == 0) {
		return nil;
	}

	return [@"METADATA * SUB " stringByAppendingString:[validKeys componentsJoinedByString:@" "]];
}

@interface IRCv3MetadataCapability ()
@property (readwrite) BOOL beforeConnect;
@property (readwrite) NSUInteger maximumSubscriptions;
@property (readwrite) NSUInteger maximumKeys;
@property (readwrite) NSUInteger maximumValueBytes;
@end

@implementation IRCv3MetadataCapability

+ (instancetype)capabilityWithValue:(nullable NSString *)value
{
	IRCv3MetadataCapability *capability = [IRCv3MetadataCapability new];

	for (NSString *option in [value componentsSeparatedByString:@","]) {
		NSString *trimmed = [option stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		NSRange equals = [trimmed rangeOfString:@"="];
		NSString *name = (equals.location == NSNotFound) ? trimmed : [trimmed substringToIndex:equals.location];
		NSString *optionValue = (equals.location == NSNotFound) ? nil : [trimmed substringFromIndex:(equals.location + 1)];
		NSInteger number = optionValue.integerValue;
		NSUInteger unsignedNumber = (number > 0 ? (NSUInteger)number : 0);

		if ([name isEqualToString:@"before-connect"]) {
			capability.beforeConnect = YES;
		} else if ([name isEqualToString:@"max-subs"]) {
			capability.maximumSubscriptions = unsignedNumber;
		} else if ([name isEqualToString:@"max-keys"]) {
			capability.maximumKeys = unsignedNumber;
		} else if ([name isEqualToString:@"max-value-bytes"]) {
			capability.maximumValueBytes = unsignedNumber;
		}
	}

	return capability;
}

@end

@interface IRCv3MetadataEvent ()
@property (readwrite, copy) NSString *target;
@property (readwrite, copy) NSString *key;
@property (readwrite, copy) NSString *visibility;
@property (readwrite, copy, nullable) NSString *value;
@end

@implementation IRCv3MetadataEvent

+ (nullable instancetype)_eventWithTarget:(nullable NSString *)target
									  key:(nullable NSString *)key
							   visibility:(nullable NSString *)visibility
									value:(nullable NSString *)value
{
	if (_IRCv3IsPlainToken(target) == NO || _IRCv3IsValidMetadataKey(key) == NO) {
		return nil;
	}

	IRCv3MetadataEvent *event = [IRCv3MetadataEvent new];

	event.target = target;
	event.key = key.lowercaseString;
	event.visibility = (_IRCv3IsPlainToken(visibility) ? visibility : @"*");
	event.value = (value.length > 0 ? value : nil);

	return event;
}

+ (nullable instancetype)eventWithMetadataParameters:(NSArray<NSString *> *)parameters
{
	NSParameterAssert(parameters != nil);

	if (parameters.count < 3) {
		return nil;
	}

	NSString *value = (parameters.count > 3 ? parameters[3] : nil);

	return [self _eventWithTarget:parameters[0] key:parameters[1] visibility:parameters[2] value:value];
}

+ (nullable instancetype)eventWithKeyValueNumericParameters:(NSArray<NSString *> *)parameters
{
	NSParameterAssert(parameters != nil);

	if (parameters.count < 4) {
		return nil;
	}

	NSString *value = (parameters.count > 4 ? parameters[4] : nil);

	return [self _eventWithTarget:parameters[1] key:parameters[2] visibility:parameters[3] value:value];
}

+ (nullable instancetype)eventWithKeyNotSetNumericParameters:(NSArray<NSString *> *)parameters
{
	NSParameterAssert(parameters != nil);

	if (parameters.count < 3) {
		return nil;
	}

	return [self _eventWithTarget:parameters[1] key:parameters[2] visibility:@"*" value:nil];
}

@end

#pragma mark - IRCv3 Avatars

NSUInteger const IRCv3AvatarMaximumByteCount = (1024 * 1024);

BOOL IRCv3ShouldDisplayAvatar(IRCv3AvatarDisplayPolicy policy, BOOL isPrivateConversation, BOOL isLocalUser)
{
	if (isLocalUser) {
		return YES;
	}

	switch (policy) {
		case IRCv3AvatarDisplayPolicyEveryone:
			return YES;
		case IRCv3AvatarDisplayPolicyPrivateConversations:
			return isPrivateConversation;
		case IRCv3AvatarDisplayPolicyNever:
			return NO;
	}

	return NO;
}

NSString * _Nullable IRCv3SniffedAvatarMIMEType(NSData * _Nullable data)
{
	if (data.length < 12) {
		return nil;
	}

	const unsigned char *bytes = data.bytes;

	if (bytes[0] == 0x89 && bytes[1] == 'P' && bytes[2] == 'N' && bytes[3] == 'G' &&
		bytes[4] == 0x0D && bytes[5] == 0x0A && bytes[6] == 0x1A && bytes[7] == 0x0A)
	{
		return @"image/png";
	}

	if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
		return @"image/jpeg";
	}

	if (bytes[0] == 'G' && bytes[1] == 'I' && bytes[2] == 'F' && bytes[3] == '8' &&
		(bytes[4] == '7' || bytes[4] == '9') && bytes[5] == 'a')
	{
		return @"image/gif";
	}

	if (bytes[0] == 'R' && bytes[1] == 'I' && bytes[2] == 'F' && bytes[3] == 'F' &&
		bytes[8] == 'W' && bytes[9] == 'E' && bytes[10] == 'B' && bytes[11] == 'P')
	{
		return @"image/webp";
	}

	return nil;
}

NSString * _Nullable IRCv3AvatarDataURIForData(NSData * _Nullable data)
{
	if (data.length == 0 || data.length > IRCv3AvatarMaximumByteCount) {
		return nil;
	}

	NSString *mimeType = IRCv3SniffedAvatarMIMEType(data);

	if (mimeType == nil) {
		return nil;
	}

	return [NSString stringWithFormat:@"data:%@;base64,%@", mimeType, [data base64EncodedStringWithOptions:0]];
}

#define _IRCv3AvatarCacheMaximumEntries		128

@interface IRCv3AvatarCache () <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *dataURIsByURL;
@property (nonatomic, strong) NSMutableArray<NSString *> *insertionOrder;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<IRCv3AvatarCacheCompletionBlock> *> *pendingCompletions;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSMutableData *> *receivedDataByTask;
@property (nonatomic, strong) NSMutableSet<NSString *> *failedURLs;
@end

@implementation IRCv3AvatarCache

+ (instancetype)sharedCache
{
	static IRCv3AvatarCache *sharedCache = nil;
	static dispatch_once_t onceToken;

	dispatch_once(&onceToken, ^{
		sharedCache = [IRCv3AvatarCache new];
	});

	return sharedCache;
}

- (instancetype)init
{
	if ((self = [super init])) {
		NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];

		configuration.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
		configuration.HTTPShouldSetCookies = NO;
		configuration.URLCredentialStorage = nil;
		configuration.URLCache = nil;
		configuration.timeoutIntervalForRequest = 15.0;
		configuration.timeoutIntervalForResource = 30.0;
		configuration.HTTPMaximumConnectionsPerHost = 2;

		NSOperationQueue *delegateQueue = [NSOperationQueue new];
		delegateQueue.maxConcurrentOperationCount = 1;

		self.session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:delegateQueue];

		self.dataURIsByURL = [NSMutableDictionary dictionary];
		self.insertionOrder = [NSMutableArray array];
		self.pendingCompletions = [NSMutableDictionary dictionary];
		self.receivedDataByTask = [NSMutableDictionary dictionary];
		self.failedURLs = [NSMutableSet set];
	}

	return self;
}

- (NSUInteger)count
{
	@synchronized (self) {
		return self.dataURIsByURL.count;
	}
}

- (NSUInteger)byteCount
{
	@synchronized (self) {
		NSUInteger total = 0;

		for (NSString *dataURI in self.dataURIsByURL.allValues) {
			total += dataURI.length;
		}

		return total;
	}
}

- (nullable NSString *)cachedDataURIForURLString:(nullable NSString *)urlString
{
	if (urlString.length == 0) {
		return nil;
	}

	@synchronized (self) {
		return self.dataURIsByURL[urlString];
	}
}

- (void)removeAll
{
	@synchronized (self) {
		[self.dataURIsByURL removeAllObjects];
		[self.insertionOrder removeAllObjects];
		[self.failedURLs removeAllObjects];
	}
}

- (void)_finishURLString:(NSString *)urlString withDataURI:(nullable NSString *)dataURI
{
	NSArray<IRCv3AvatarCacheCompletionBlock> *completions = nil;

	@synchronized (self) {
		if (dataURI != nil) {
			if (self.dataURIsByURL[urlString] == nil) {
				[self.insertionOrder addObject:urlString];
			}

			self.dataURIsByURL[urlString] = dataURI;

			while (self.insertionOrder.count > _IRCv3AvatarCacheMaximumEntries) {
				NSString *oldest = self.insertionOrder.firstObject;

				[self.insertionOrder removeObjectAtIndex:0];
				[self.dataURIsByURL removeObjectForKey:oldest];
			}
		} else {
			[self.failedURLs addObject:urlString];
		}

		completions = [self.pendingCompletions[urlString] copy];

		[self.pendingCompletions removeObjectForKey:urlString];
	}

	dispatch_async(dispatch_get_main_queue(), ^{
		for (IRCv3AvatarCacheCompletionBlock completion in completions) {
			completion(dataURI);
		}
	});
}

- (void)fetchDataURIForURLString:(NSString *)urlString completion:(IRCv3AvatarCacheCompletionBlock)completion
{
	NSParameterAssert(urlString != nil);
	NSParameterAssert(completion != nil);

	if (IRCv3IsValidAvatarURLString(urlString) == NO) {
		dispatch_async(dispatch_get_main_queue(), ^{
			completion(nil);
		});

		return;
	}

	NSString *cached = nil;
	BOOL previouslyFailed = NO;
	BOOL alreadyPending = NO;

	@synchronized (self) {
		cached = self.dataURIsByURL[urlString];
		previouslyFailed = [self.failedURLs containsObject:urlString];

		if (cached == nil && previouslyFailed == NO) {
			NSMutableArray *completions = self.pendingCompletions[urlString];

			alreadyPending = (completions != nil);

			if (completions == nil) {
				completions = [NSMutableArray array];

				self.pendingCompletions[urlString] = completions;
			}

			[completions addObject:[completion copy]];
		}
	}

	if (cached != nil || previouslyFailed) {
		dispatch_async(dispatch_get_main_queue(), ^{
			completion(cached);
		});

		return;
	}

	if (alreadyPending) {
		return;
	}

	NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];

	request.HTTPShouldHandleCookies = NO;
	[request setValue:@"image/png, image/jpeg, image/gif, image/webp" forHTTPHeaderField:@"Accept"];

	NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request];

	task.taskDescription = urlString;

	[task resume];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler
{
#pragma unused(session, task, response)
	if ([request.URL.scheme.lowercaseString isEqualToString:@"https"]) {
		completionHandler(request);
	} else {
		completionHandler(nil);
	}
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler
{
#pragma unused(session)
	NSInteger statusCode = 200;

	if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
		statusCode = ((NSHTTPURLResponse *)response).statusCode;
	}

	if (statusCode < 200 || statusCode >= 300 ||
		(response.expectedContentLength > 0 && (unsigned long long)response.expectedContentLength > IRCv3AvatarMaximumByteCount))
	{
		completionHandler(NSURLSessionResponseCancel);

		return;
	}

	@synchronized (self) {
		self.receivedDataByTask[@(dataTask.taskIdentifier)] = [NSMutableData data];
	}

	completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data
{
#pragma unused(session)
	BOOL exceeded = NO;

	@synchronized (self) {
		NSMutableData *buffer = self.receivedDataByTask[@(dataTask.taskIdentifier)];

		if (buffer == nil) {
			return;
		}

		if (buffer.length + data.length > IRCv3AvatarMaximumByteCount) {
			exceeded = YES;

			[self.receivedDataByTask removeObjectForKey:@(dataTask.taskIdentifier)];
		} else {
			[buffer appendData:data];
		}
	}

	if (exceeded) {
		[dataTask cancel];
	}
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(nullable NSError *)error
{
#pragma unused(session)
	NSString *urlString = task.taskDescription;

	if (urlString.length == 0) {
		return;
	}

	NSData *payload = nil;

	@synchronized (self) {
		payload = [self.receivedDataByTask[@(task.taskIdentifier)] copy];

		[self.receivedDataByTask removeObjectForKey:@(task.taskIdentifier)];
	}

	NSString *dataURI = (error == nil ? IRCv3AvatarDataURIForData(payload) : nil);

	[self _finishURLString:urlString withDataURI:dataURI];
}

@end

#pragma mark - IRCv3 Message Redaction (draft/message-redaction)

@interface IRCv3RedactEvent ()
@property (readwrite, copy) NSString *target;
@property (readwrite, copy) NSString *messageIdentifier;
@property (readwrite, copy, nullable) NSString *reason;
@end

@implementation IRCv3RedactEvent

+ (nullable instancetype)eventWithParameters:(NSArray<NSString *> *)parameters
{
	NSParameterAssert(parameters != nil);

	if (parameters.count < 2) {
		return nil;
	}

	NSString *target = parameters[0];
	NSString *messageIdentifier = parameters[1];

	if (_IRCv3IsPlainToken(target) == NO || _IRCv3IsPlainToken(messageIdentifier) == NO) {
		return nil;
	}

	IRCv3RedactEvent *event = [IRCv3RedactEvent new];

	event.target = target;
	event.messageIdentifier = messageIdentifier;

	if (parameters.count > 2) {
		event.reason = _IRCv3TrimmedNonEmpty(_IRCv3TrailingText(parameters[2]));
	}

	return event;
}

@end

NSString *IRCv3RedactFailureDescription(NSString *code, NSString * _Nullable serverDescription)
{
	NSString *upperCode = code.uppercaseString;

	if ([upperCode isEqualToString:@"REDACT_FORBIDDEN"]) {
		return @"The message was not deleted: the server does not allow you to delete it. Servers usually let you delete your own messages only while logged in to your account, and operators delete others' messages.";
	} else if ([upperCode isEqualToString:@"REDACT_WINDOW_EXPIRED"]) {
		return @"The message was not deleted: it is too old for this server to allow deleting it.";
	} else if ([upperCode isEqualToString:@"UNKNOWN_MSGID"]) {
		return @"The message was not deleted: the server no longer knows that message.";
	} else if ([upperCode isEqualToString:@"INVALID_TARGET"]) {
		return @"The message was not deleted: messages cannot be deleted in this conversation.";
	}

	NSString *trimmed = [serverDescription stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

	if (trimmed.length > 0) {
		return [@"The message was not deleted: " stringByAppendingString:trimmed];
	}

	return @"The message was not deleted.";
}

NSString * _Nullable IRCv3RedactCommandLine(NSString *target, NSString *messageIdentifier, NSString * _Nullable reason)
{
	NSCParameterAssert(target != nil);
	NSCParameterAssert(messageIdentifier != nil);

	if (_IRCv3IsPlainToken(target) == NO || _IRCv3IsPlainToken(messageIdentifier) == NO) {
		return nil;
	}

	NSString *trimmedReason = _IRCv3TrimmedNonEmpty(reason);

	if (trimmedReason != nil && _IRCv3StringHasForbiddenCharacters(trimmedReason)) {
		return nil;
	}

	if (trimmedReason == nil) {
		return [NSString stringWithFormat:@"REDACT %@ %@", target, messageIdentifier];
	}

	return [NSString stringWithFormat:@"REDACT %@ %@ :%@", target, messageIdentifier, trimmedReason];
}

NSString *IRCv3RedactionPlaceholderText(NSString * _Nullable redactedBy, NSString * _Nullable originalSender, NSString * _Nullable reason)
{
	NSString *redactor = _IRCv3TrimmedNonEmpty(redactedBy);
	NSString *author = _IRCv3TrimmedNonEmpty(originalSender);
	NSString *trimmedReason = _IRCv3TrimmedNonEmpty(reason);

	NSString *text = nil;

	if (redactor == nil) {
		text = @"Message deleted";
	} else if (author == nil || [author caseInsensitiveCompare:redactor] == NSOrderedSame) {
		text = [NSString stringWithFormat:@"Message deleted by %@", redactor];
	} else {
		text = [NSString stringWithFormat:@"Message removed by %@", redactor];
	}

	if (trimmedReason != nil) {
		text = [text stringByAppendingFormat:@". Reason: %@", trimmedReason];
	}

	return text;
}

NSUInteger const IRCv3RedactionTrackerDefaultCapacityPerTarget = 500;

@interface IRCv3RedactionTracker ()
@property (nonatomic, assign) NSUInteger capacity;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *> *placeholdersByTarget;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *orderByTarget;
@end

@implementation IRCv3RedactionTracker

- (instancetype)init
{
	return [self initWithCapacityPerTarget:IRCv3RedactionTrackerDefaultCapacityPerTarget];
}

- (instancetype)initWithCapacityPerTarget:(NSUInteger)capacity
{
	if ((self = [super init])) {
		self.capacity = MAX(capacity, (NSUInteger)1);
		self.placeholdersByTarget = [NSMutableDictionary dictionary];
		self.orderByTarget = [NSMutableDictionary dictionary];
	}

	return self;
}

- (BOOL)recordRedactionOfMessageIdentifier:(NSString *)messageIdentifier
								  inTarget:(NSString *)targetName
								redactedBy:(nullable NSString *)redactedBy
									reason:(nullable NSString *)reason
{
	NSParameterAssert(messageIdentifier != nil);
	NSParameterAssert(targetName != nil);

	if (messageIdentifier.length == 0 || targetName.length == 0) {
		return NO;
	}

	NSString *targetKey = targetName.lowercaseString;

	NSMutableDictionary<NSString *, NSString *> *entry = [NSMutableDictionary dictionary];

	entry[@"msgid"] = messageIdentifier;

	if (redactedBy.length > 0) {
		entry[@"by"] = redactedBy;
	}

	if (reason.length > 0) {
		entry[@"reason"] = reason;
	}

	@synchronized (self) {
		NSMutableDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *placeholders = self.placeholdersByTarget[targetKey];
		NSMutableArray<NSString *> *order = self.orderByTarget[targetKey];

		if (placeholders == nil) {
			placeholders = [NSMutableDictionary dictionary];
			order = [NSMutableArray array];

			self.placeholdersByTarget[targetKey] = placeholders;
			self.orderByTarget[targetKey] = order;
		}

		if (placeholders[messageIdentifier] != nil) {
			return NO;
		}

		placeholders[messageIdentifier] = [entry copy];

		[order addObject:messageIdentifier];

		while (order.count > self.capacity) {
			[placeholders removeObjectForKey:order.firstObject];
			[order removeObjectAtIndex:0];
		}
	}

	return YES;
}

- (BOOL)hasRedactionForMessageIdentifier:(NSString *)messageIdentifier inTarget:(NSString *)targetName
{
	NSParameterAssert(messageIdentifier != nil);
	NSParameterAssert(targetName != nil);

	@synchronized (self) {
		return (self.placeholdersByTarget[targetName.lowercaseString][messageIdentifier] != nil);
	}
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)redactionsInTarget:(NSString *)targetName
{
	NSParameterAssert(targetName != nil);

	NSString *targetKey = targetName.lowercaseString;

	@synchronized (self) {
		NSDictionary *placeholders = self.placeholdersByTarget[targetKey];
		NSArray<NSString *> *order = self.orderByTarget[targetKey];

		NSMutableArray *redactions = [NSMutableArray arrayWithCapacity:order.count];

		for (NSString *messageIdentifier in order) {
			NSDictionary *entry = placeholders[messageIdentifier];

			if (entry != nil) {
				[redactions addObject:entry];
			}
		}

		return [redactions copy];
	}
}

- (void)renameTarget:(NSString *)oldTargetName to:(NSString *)newTargetName
{
	NSParameterAssert(oldTargetName != nil);
	NSParameterAssert(newTargetName != nil);

	NSString *oldKey = oldTargetName.lowercaseString;
	NSString *newKey = newTargetName.lowercaseString;

	if ([oldKey isEqualToString:newKey]) {
		return;
	}

	@synchronized (self) {
		NSMutableDictionary *placeholders = self.placeholdersByTarget[oldKey];
		NSMutableArray *order = self.orderByTarget[oldKey];

		[self.placeholdersByTarget removeObjectForKey:oldKey];
		[self.orderByTarget removeObjectForKey:oldKey];

		if (placeholders != nil) {
			self.placeholdersByTarget[newKey] = placeholders;
			self.orderByTarget[newKey] = order;
		}
	}
}

- (void)clearTarget:(NSString *)targetName
{
	NSParameterAssert(targetName != nil);

	@synchronized (self) {
		[self.placeholdersByTarget removeObjectForKey:targetName.lowercaseString];
		[self.orderByTarget removeObjectForKey:targetName.lowercaseString];
	}
}

- (void)resetAll
{
	@synchronized (self) {
		[self.placeholdersByTarget removeAllObjects];
		[self.orderByTarget removeAllObjects];
	}
}

@end

#pragma mark - IRCv3 Channel Rename (draft/channel-rename)

@interface IRCv3RenameEvent ()
@property (readwrite, copy) NSString *oldChannelName;
@property (readwrite, copy) NSString *channelName;
@property (readwrite, copy, nullable) NSString *reason;
@end

@implementation IRCv3RenameEvent

+ (nullable instancetype)eventWithParameters:(NSArray<NSString *> *)parameters
{
	NSParameterAssert(parameters != nil);

	if (parameters.count < 2) {
		return nil;
	}

	NSString *oldName = parameters[0];
	NSString *newName = parameters[1];

	if (_IRCv3IsPlainToken(oldName) == NO || _IRCv3IsPlainToken(newName) == NO) {
		return nil;
	}

	IRCv3RenameEvent *event = [IRCv3RenameEvent new];

	event.oldChannelName = oldName;
	event.channelName = newName;

	if (parameters.count > 2) {
		event.reason = _IRCv3TrimmedNonEmpty(_IRCv3TrailingText(parameters[2]));
	}

	return event;
}

@end

#pragma mark - IRCv3 Account Registration (draft/account-registration)

@interface IRCv3AccountRegistrationCapability ()
@property (readwrite) BOOL beforeConnect;
@property (readwrite) BOOL emailRequired;
@property (readwrite) BOOL customAccountName;
@end

@implementation IRCv3AccountRegistrationCapability

+ (instancetype)capabilityWithValue:(nullable NSString *)value
{
	IRCv3AccountRegistrationCapability *capability = [IRCv3AccountRegistrationCapability new];

	for (NSString *option in [value componentsSeparatedByString:@","]) {
		NSString *name = [option stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].lowercaseString;

		if ([name isEqualToString:@"before-connect"]) {
			capability.beforeConnect = YES;
		} else if ([name isEqualToString:@"email-required"]) {
			capability.emailRequired = YES;
		} else if ([name isEqualToString:@"custom-account-name"]) {
			capability.customAccountName = YES;
		}
	}

	return capability;
}

@end

@interface IRCv3AccountRegistrationReply ()
@property (readwrite) IRCv3AccountRegistrationReplyKind kind;
@property (readwrite, copy) NSString *accountName;
@property (readwrite, copy, nullable) NSString *message;
@end

@implementation IRCv3AccountRegistrationReply

+ (nullable instancetype)replyWithCommand:(NSString *)command parameters:(NSArray<NSString *> *)parameters
{
	NSParameterAssert(command != nil);
	NSParameterAssert(parameters != nil);

	if (parameters.count < 2) {
		return nil;
	}

	NSString *status = parameters[0].uppercaseString;
	NSString *commandUppercase = command.uppercaseString;

	IRCv3AccountRegistrationReplyKind kind = IRCv3AccountRegistrationReplyKindUnknown;

	if ([commandUppercase isEqualToString:@"REGISTER"]) {
		if ([status isEqualToString:@"SUCCESS"]) {
			kind = IRCv3AccountRegistrationReplyKindRegistered;
		} else if ([status isEqualToString:@"VERIFICATION_REQUIRED"]) {
			kind = IRCv3AccountRegistrationReplyKindVerificationRequired;
		}
	} else if ([commandUppercase isEqualToString:@"VERIFY"]) {
		if ([status isEqualToString:@"SUCCESS"]) {
			kind = IRCv3AccountRegistrationReplyKindVerified;
		}
	}

	if (kind == IRCv3AccountRegistrationReplyKindUnknown || _IRCv3IsPlainToken(parameters[1]) == NO) {
		return nil;
	}

	IRCv3AccountRegistrationReply *reply = [IRCv3AccountRegistrationReply new];

	reply.kind = kind;
	reply.accountName = parameters[1];

	if (parameters.count > 2) {
		reply.message = _IRCv3TrimmedNonEmpty(_IRCv3TrailingText(parameters[2]));
	}

	return reply;
}

@end

NSString * _Nullable IRCv3RegisterCommandLine(NSString *accountName, NSString * _Nullable email, NSString *password)
{
	NSCParameterAssert(accountName != nil);
	NSCParameterAssert(password != nil);

	if (_IRCv3IsPlainToken(accountName) == NO) {
		return nil;
	}

	NSString *emailToken = _IRCv3TrimmedNonEmpty(email);

	if (emailToken == nil) {
		emailToken = @"*";
	} else if (_IRCv3IsPlainToken(emailToken) == NO || [emailToken containsString:@"@"] == NO) {
		return nil;
	}

	if (password.length == 0 || _IRCv3StringHasForbiddenCharacters(password)) {
		return nil;
	}

	return [NSString stringWithFormat:@"REGISTER %@ %@ :%@", accountName, emailToken, password];
}

NSString * _Nullable IRCv3VerifyCommandLine(NSString *accountName, NSString *code)
{
	NSCParameterAssert(accountName != nil);
	NSCParameterAssert(code != nil);

	NSString *trimmedCode = _IRCv3TrimmedNonEmpty(code);

	if (_IRCv3IsPlainToken(accountName) == NO || _IRCv3IsPlainToken(trimmedCode) == NO) {
		return nil;
	}

	return [NSString stringWithFormat:@"VERIFY %@ %@", accountName, trimmedCode];
}

#pragma mark - IRCv3 Channel Context (+draft/channel-context)

NSString * const IRCv3ChannelContextTagName = @"+draft/channel-context";

NSString * _Nullable IRCv3ChannelContextFromTags(NSDictionary<NSString *, NSString *> * _Nullable tags, NSArray<NSString *> * _Nullable channelPrefixes)
{
	id rawValue = tags[IRCv3ChannelContextTagName];

	if ([rawValue isKindOfClass:[NSString class]] == NO) {
		return nil;
	}

	NSString *channelName = rawValue;

	if (_IRCv3IsPlainToken(channelName) == NO || channelName.length < 2) {
		return nil;
	}

	NSArray<NSString *> *prefixes = (channelPrefixes.count > 0 ? channelPrefixes : @[@"#", @"&"]);

	for (NSString *prefix in prefixes) {
		if (prefix.length > 0 && [channelName hasPrefix:prefix]) {
			return channelName;
		}
	}

	return nil;
}

#pragma mark - IRCv3 Pre-Away (draft/pre-away)

NSString * _Nullable IRCv3AwayMessageToRestoreOnReconnect(BOOL stayAwayEnabled, BOOL wasAway, NSString * _Nullable lastAwayMessage)
{
	if (stayAwayEnabled == NO || wasAway == NO || [lastAwayMessage isKindOfClass:[NSString class]] == NO) {
		return nil;
	}

	if (_IRCv3StringHasForbiddenCharacters(lastAwayMessage)) {
		return nil;
	}

	return _IRCv3TrimmedNonEmpty(lastAwayMessage);
}

NSString * _Nullable IRCv3NextAwayCommentToRestoreOnDisconnect(BOOL stayAwayEnabled,
																   BOOL wasLoggedIn,
																   BOOL wasAway,
																   NSString * _Nullable lastAwayMessage,
																   NSString * _Nullable pendingAwayComment)
{
	if (stayAwayEnabled == NO) {
		return nil;
	}

	if (wasLoggedIn || wasAway) {
		return IRCv3AwayMessageToRestoreOnReconnect(YES, wasAway, lastAwayMessage);
	}

	return IRCv3AwayMessageToRestoreOnReconnect(YES, YES, pendingAwayComment);
}

#pragma mark - Membership event visibility (join, part, quit, nick)

NSTimeInterval const IRCMembershipEventDefaultActivityWindow = 3600.0;

BOOL IRCShouldShowMembershipEvent(IRCMembershipEventVisibility visibility,
								  NSTimeInterval lastSpokeAt,
								  NSTimeInterval now,
								  NSTimeInterval activityWindow,
								  BOOL hasOpenPrivateConversation)
{
	switch (visibility) {
		case IRCMembershipEventVisibilityAll:
			return YES;
		case IRCMembershipEventVisibilityNone:
			return NO;
		case IRCMembershipEventVisibilityActivePeople:
			break;
	}

	if (hasOpenPrivateConversation) {
		return YES;
	}

	if (lastSpokeAt <= 0.0) {
		return NO;
	}

	NSTimeInterval window = (activityWindow > 0.0 ? activityWindow : IRCMembershipEventDefaultActivityWindow);

	return ((now - lastSpokeAt) <= window);
}

NSUInteger const IRCSpeakerActivityTrackerDefaultCapacityPerTarget = 512;

@interface IRCSpeakerActivityTracker ()
@property (nonatomic, assign) NSUInteger capacity;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSNumber *> *> *activityByTarget;
@end

@implementation IRCSpeakerActivityTracker

- (instancetype)init
{
	return [self initWithCapacityPerTarget:IRCSpeakerActivityTrackerDefaultCapacityPerTarget];
}

- (instancetype)initWithCapacityPerTarget:(NSUInteger)capacity
{
	if ((self = [super init])) {
		self.capacity = MAX(capacity, (NSUInteger)1);
		self.activityByTarget = [NSMutableDictionary dictionary];
	}

	return self;
}

- (void)recordActivityForNickname:(NSString *)nickname inTarget:(NSString *)targetName atTime:(NSTimeInterval)time
{
	NSParameterAssert(nickname != nil);
	NSParameterAssert(targetName != nil);

	if (nickname.length == 0 || targetName.length == 0) {
		return;
	}

	NSString *targetKey = targetName.lowercaseString;
	NSString *nicknameKey = nickname.lowercaseString;

	@synchronized (self) {
		NSMutableDictionary<NSString *, NSNumber *> *activity = self.activityByTarget[targetKey];

		if (activity == nil) {
			activity = [NSMutableDictionary dictionary];

			self.activityByTarget[targetKey] = activity;
		}

		activity[nicknameKey] = @(time);

		/* Drop the least recently active people beyond capacity. */
		if (activity.count > self.capacity) {
			NSArray<NSString *> *byAge = [activity keysSortedByValueUsingSelector:@selector(compare:)];
			NSUInteger excess = (activity.count - self.capacity);

			[activity removeObjectsForKeys:[byAge subarrayWithRange:NSMakeRange(0, excess)]];
		}
	}
}

- (NSTimeInterval)lastActivityForNickname:(NSString *)nickname inTarget:(NSString *)targetName
{
	NSParameterAssert(nickname != nil);
	NSParameterAssert(targetName != nil);

	@synchronized (self) {
		return [self.activityByTarget[targetName.lowercaseString][nickname.lowercaseString] doubleValue];
	}
}

- (void)renameNickname:(NSString *)oldNickname to:(NSString *)newNickname
{
	NSParameterAssert(oldNickname != nil);
	NSParameterAssert(newNickname != nil);

	NSString *oldKey = oldNickname.lowercaseString;
	NSString *newKey = newNickname.lowercaseString;

	if ([oldKey isEqualToString:newKey]) {
		return;
	}

	@synchronized (self) {
		for (NSMutableDictionary<NSString *, NSNumber *> *activity in self.activityByTarget.allValues) {
			NSNumber *time = activity[oldKey];

			if (time == nil) {
				continue;
			}

			[activity removeObjectForKey:oldKey];

			if ([activity[newKey] doubleValue] < time.doubleValue) {
				activity[newKey] = time;
			}
		}
	}
}

- (void)renameTarget:(NSString *)oldTargetName to:(NSString *)newTargetName
{
	NSParameterAssert(oldTargetName != nil);
	NSParameterAssert(newTargetName != nil);

	NSString *oldKey = oldTargetName.lowercaseString;
	NSString *newKey = newTargetName.lowercaseString;

	if ([oldKey isEqualToString:newKey]) {
		return;
	}

	@synchronized (self) {
		NSMutableDictionary *activity = self.activityByTarget[oldKey];

		[self.activityByTarget removeObjectForKey:oldKey];

		if (activity != nil) {
			self.activityByTarget[newKey] = activity;
		}
	}
}

- (void)clearTarget:(NSString *)targetName
{
	NSParameterAssert(targetName != nil);

	@synchronized (self) {
		[self.activityByTarget removeObjectForKey:targetName.lowercaseString];
	}
}

- (void)resetAll
{
	@synchronized (self) {
		[self.activityByTarget removeAllObjects];
	}
}

@end

#pragma mark - Connection indicator (server list)

IRCConnectionIndicatorState IRCConnectionIndicatorStateMake(BOOL isLoggedIn,
															BOOL isConnectingOrConnected,
															BOOL isReconnecting,
															BOOL stoppedByFatalError)
{
	if (isLoggedIn) {
		return IRCConnectionIndicatorStateConnected;
	}

	if (isConnectingOrConnected) {
		return IRCConnectionIndicatorStateConnecting;
	}

	if (isReconnecting) {
		return IRCConnectionIndicatorStateReconnecting;
	}

	if (stoppedByFatalError) {
		return IRCConnectionIndicatorStateFailed;
	}

	return IRCConnectionIndicatorStateDisconnected;
}

NSString *IRCConnectionIndicatorSymbolName(IRCConnectionIndicatorState state)
{
	switch (state) {
		case IRCConnectionIndicatorStateConnected:
			return @"circle.fill";
		case IRCConnectionIndicatorStateConnecting:
			return @"circle.dashed";
		case IRCConnectionIndicatorStateReconnecting:
			return @"circle.circle";
		case IRCConnectionIndicatorStateFailed:
			return @"exclamationmark.circle.fill";
		case IRCConnectionIndicatorStateDisconnected:
			return @"circle";
	}

	return @"circle";
}

NSString *IRCConnectionIndicatorDescription(IRCConnectionIndicatorState state, BOOL isSecured, NSString * _Nullable failureReason)
{
	switch (state) {
		case IRCConnectionIndicatorStateConnected:
			return (isSecured ? @"Connected \u00B7 TLS" : @"Connected \u00B7 Not encrypted");
		case IRCConnectionIndicatorStateConnecting:
			return @"Connecting\u2026";
		case IRCConnectionIndicatorStateReconnecting:
			return @"Reconnecting\u2026";
		case IRCConnectionIndicatorStateFailed:
		{
			NSString *reason = _IRCv3TrimmedNonEmpty(failureReason);

			return (reason ? [@"Not reconnecting: " stringByAppendingString:reason] : @"Not reconnecting");
		}
		case IRCConnectionIndicatorStateDisconnected:
			return @"Disconnected";
	}

	return @"Disconnected";
}

#pragma mark - Mentions (all servers)

NSNotificationName const IRCMentionStoreDidChangeNotification = @"IRCMentionStoreDidChangeNotification";
NSUInteger const IRCMentionStoreDefaultCapacity = 500;

@interface IRCMentionRecord ()
@property (readwrite, copy) NSString *identifier;
@property (readwrite, copy) NSString *clientIdentifier;
@property (readwrite, copy) NSString *serverLabel;
@property (readwrite, copy) NSString *targetName;
@property (readwrite) BOOL isPrivateConversation;
@property (readwrite, copy) NSString *senderNickname;
@property (readwrite, copy) NSString *text;
@property (readwrite, copy) NSDate *date;
@property (readwrite) BOOL isRead;
@end

@implementation IRCMentionRecord
@end

@interface IRCMentionStore ()
@property (nonatomic, assign) NSUInteger capacity;
@property (nonatomic, strong) NSMutableArray<IRCMentionRecord *> *records; // newest first
@end

@implementation IRCMentionStore

+ (instancetype)sharedStore
{
	static IRCMentionStore *sharedStore = nil;
	static dispatch_once_t onceToken;

	dispatch_once(&onceToken, ^{
		sharedStore = [IRCMentionStore new];
	});

	return sharedStore;
}

- (instancetype)init
{
	return [self initWithCapacity:IRCMentionStoreDefaultCapacity];
}

- (instancetype)initWithCapacity:(NSUInteger)capacity
{
	if ((self = [super init])) {
		self.capacity = MAX(capacity, (NSUInteger)1);
		self.records = [NSMutableArray array];
	}

	return self;
}

- (void)_postDidChange
{
	[[NSNotificationCenter defaultCenter] postNotificationName:IRCMentionStoreDidChangeNotification object:self];
}

- (NSUInteger)unreadCount
{
	@synchronized (self) {
		NSUInteger count = 0;

		for (IRCMentionRecord *record in self.records) {
			if (record.isRead == NO) {
				count += 1;
			}
		}

		return count;
	}
}

- (nullable IRCMentionRecord *)recordMentionFromSender:(NSString *)senderNickname
									  clientIdentifier:(NSString *)clientIdentifier
										   serverLabel:(NSString *)serverLabel
											targetName:(NSString *)targetName
								 isPrivateConversation:(BOOL)isPrivateConversation
												  text:(NSString *)text
												  date:(NSDate *)date
{
	NSParameterAssert(senderNickname != nil);
	NSParameterAssert(clientIdentifier != nil);
	NSParameterAssert(serverLabel != nil);
	NSParameterAssert(targetName != nil);
	NSParameterAssert(text != nil);
	NSParameterAssert(date != nil);

	if (clientIdentifier.length == 0 || targetName.length == 0 || text.length == 0) {
		return nil;
	}

	IRCMentionRecord *record = [IRCMentionRecord new];

	record.identifier = [NSUUID UUID].UUIDString;
	record.clientIdentifier = clientIdentifier;
	record.serverLabel = serverLabel;
	record.targetName = targetName;
	record.isPrivateConversation = isPrivateConversation;
	record.senderNickname = senderNickname;
	record.text = text;
	record.date = date;

	@synchronized (self) {
		[self.records insertObject:record atIndex:0];

		while (self.records.count > self.capacity) {
			[self.records removeLastObject];
		}
	}

	[self _postDidChange];

	return record;
}

- (NSArray<IRCMentionRecord *> *)mentionsMatchingFilter:(nullable NSString *)filter unreadOnly:(BOOL)unreadOnly
{
	NSString *needle = [filter stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

	NSArray<IRCMentionRecord *> *snapshot = nil;

	@synchronized (self) {
		snapshot = [self.records copy];
	}

	NSMutableArray<IRCMentionRecord *> *matches = [NSMutableArray arrayWithCapacity:snapshot.count];

	for (IRCMentionRecord *record in snapshot) {
		if (unreadOnly && record.isRead) {
			continue;
		}

		if (needle.length > 0) {
			NSString *haystack = [NSString stringWithFormat:@"%@\n%@\n%@\n%@", record.serverLabel, record.targetName, record.senderNickname, record.text];

			if ([haystack rangeOfString:needle options:(NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch)].location == NSNotFound) {
				continue;
			}
		}

		[matches addObject:record];
	}

	return [matches copy];
}

- (void)markReadForClientIdentifier:(NSString *)clientIdentifier targetName:(NSString *)targetName
{
	NSParameterAssert(clientIdentifier != nil);
	NSParameterAssert(targetName != nil);

	BOOL changed = NO;

	@synchronized (self) {
		for (IRCMentionRecord *record in self.records) {
			if (record.isRead == NO &&
				[record.clientIdentifier isEqualToString:clientIdentifier] &&
				[record.targetName caseInsensitiveCompare:targetName] == NSOrderedSame)
			{
				record.isRead = YES;

				changed = YES;
			}
		}
	}

	if (changed) {
		[self _postDidChange];
	}
}

- (void)markAllRead
{
	BOOL changed = NO;

	@synchronized (self) {
		for (IRCMentionRecord *record in self.records) {
			if (record.isRead == NO) {
				record.isRead = YES;

				changed = YES;
			}
		}
	}

	if (changed) {
		[self _postDidChange];
	}
}

- (void)removeAll
{
	@synchronized (self) {
		[self.records removeAllObjects];
	}

	[self _postDidChange];
}

@end

NS_ASSUME_NONNULL_END
