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
	if (IRCv3IsValidMessageIdentifier(messageIdentifier) == NO) {
		return nil;
	}

	IRCv3ReplyDraft *draft = [IRCv3ReplyDraft new];
	draft->_messageIdentifier = [messageIdentifier copy];
	draft->_senderNickname = IRCv3SanitizeSingleLineSnippet(senderNickname, 64);
	draft->_messagePreview = IRCv3SanitizeSingleLineSnippet(messagePreview, IRCv3MaximumReplyPreviewLength);

	return draft;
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

NS_ASSUME_NONNULL_END
