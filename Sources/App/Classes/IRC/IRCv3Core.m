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

NS_ASSUME_NONNULL_BEGIN

NSTimeInterval const IRCv3LabeledResponseDefaultTimeoutInterval = 30.0;
NSUInteger const IRCv3MessageDeduplicatorDefaultCapacityPerTarget = 1000;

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

NS_ASSUME_NONNULL_END
