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

#import "../Headers/IRCTypingTracker.h"

NS_ASSUME_NONNULL_BEGIN

NSTimeInterval const IRCTypingActiveExpiryInterval = 6.0;
NSTimeInterval const IRCTypingPausedExpiryInterval = 30.0;
NSTimeInterval const IRCTypingActiveThrottleInterval = 3.0;
NSTimeInterval const IRCTypingPausedThrottleInterval = 30.0;

@interface IRCTypingEntry : NSObject
@property (nonatomic, copy) NSString *displayNickname;
@property (nonatomic, assign) IRCTypingState state;
@property (nonatomic, assign) NSTimeInterval expiresAt;
@property (nonatomic, assign) NSTimeInterval updatedAt;
@end

@implementation IRCTypingEntry
@end

@interface IRCTypingTracker ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, IRCTypingEntry *> *> *entriesByTarget;
@property (nonatomic, copy, nullable) NSString *lastOutgoingTargetKey;
@property (nonatomic, assign) IRCTypingState lastOutgoingState;
@property (nonatomic, assign) NSTimeInterval lastOutgoingSentAt;
@end

@implementation IRCTypingTracker

- (instancetype)init
{
	if ((self = [super init])) {
		self.entriesByTarget = [NSMutableDictionary dictionary];
		self.lastOutgoingState = IRCTypingStateNone;
		self.lastOutgoingSentAt = -1.0;
	}

	return self;
}

+ (NSString *)_normalizedKey:(NSString *)value
{
	return value.lowercaseString;
}

+ (IRCTypingState)typingStateFromTagValue:(nullable NSString *)tagValue
{
	if (tagValue.length == 0) {
		return IRCTypingStateNone;
	}

	if ([tagValue isEqualToString:@"active"]) {
		return IRCTypingStateActive;
	} else if ([tagValue isEqualToString:@"paused"]) {
		return IRCTypingStatePaused;
	} else if ([tagValue isEqualToString:@"done"]) {
		return IRCTypingStateDone;
	}

	return IRCTypingStateNone;
}

+ (nullable NSString *)tagValueForTypingState:(IRCTypingState)state
{
	switch (state) {
		case IRCTypingStateActive:
			return @"active";
		case IRCTypingStatePaused:
			return @"paused";
		case IRCTypingStateDone:
			return @"done";
		case IRCTypingStateNone:
			return nil;
	}

	return nil;
}

+ (nullable NSString *)formattedTagMessageCommandForState:(IRCTypingState)state target:(NSString *)target
{
	NSString *tagValue = [self tagValueForTypingState:state];

	if (tagValue == nil || target.length == 0) {
		return nil;
	}

	if ([target rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound) {
		return nil;
	}

	return [NSString stringWithFormat:@"@+typing=%@ TAGMSG %@", tagValue, target];
}

+ (NSString *)plainInputStringForSlashCommand:(nullable id)input
{
	if ([input isKindOfClass:[NSAttributedString class]]) {
		return [(NSAttributedString *)input string];
	}

	if ([input isKindOfClass:[NSString class]]) {
		return input;
	}

	return @"";
}

+ (NSString *)channelSettingSummaryWithGlobalEnabled:(BOOL)globalEnabled channelOverride:(BOOL)channelOverride
{
	if (channelOverride) {
		return @"Off in this channel";
	}

	return (globalEnabled ? @"Inherited: On" : @"Inherited: Off");
}

+ (BOOL)inputTextEligibleForTypingIndicator:(nullable NSString *)inputText
{
	if (inputText.length == 0) {
		return NO;
	}

	NSString *trimmed = [inputText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

	if (trimmed.length == 0) {
		return NO;
	}

	/* Never leak typing notifications while composing slash commands such as /msg or /nickserv. */
	if ([trimmed hasPrefix:@"/"]) {
		return NO;
	}

	return YES;
}

#pragma mark - Incoming

- (BOOL)recordIncomingState:(IRCTypingState)state
				 fromSender:(NSString *)senderNickname
				  forTarget:(NSString *)targetName
			  localNickname:(nullable NSString *)localNickname
			channelDisabled:(BOOL)channelDisabled
					 atTime:(NSTimeInterval)timestamp
{
	if (state == IRCTypingStateNone || senderNickname.length == 0 || targetName.length == 0) {
		return NO;
	}

	NSString *senderKey = [self.class _normalizedKey:senderNickname];
	NSString *targetKey = [self.class _normalizedKey:targetName];

	if (localNickname.length > 0 && [[self.class _normalizedKey:localNickname] isEqualToString:senderKey]) {
		return NO;
	}

	if (channelDisabled) {
		return [self clearTarget:targetName];
	}

	if (state == IRCTypingStateDone) {
		return [self clearSender:senderNickname forTarget:targetName];
	}

	NSMutableDictionary<NSString *, IRCTypingEntry *> *targetEntries = self.entriesByTarget[targetKey];

	if (targetEntries == nil) {
		targetEntries = [NSMutableDictionary dictionary];
		self.entriesByTarget[targetKey] = targetEntries;
	}

	NSTimeInterval ttl = (state == IRCTypingStatePaused) ? IRCTypingPausedExpiryInterval : IRCTypingActiveExpiryInterval;

	IRCTypingEntry *entry = targetEntries[senderKey];

	if (entry == nil) {
		entry = [IRCTypingEntry new];
		targetEntries[senderKey] = entry;
	}

	entry.displayNickname = senderNickname;
	entry.state = state;
	entry.updatedAt = timestamp;
	entry.expiresAt = (timestamp + ttl);

	return YES;
}

- (BOOL)clearSender:(NSString *)senderNickname forTarget:(NSString *)targetName
{
	if (senderNickname.length == 0 || targetName.length == 0) {
		return NO;
	}

	NSString *targetKey = [self.class _normalizedKey:targetName];
	NSString *senderKey = [self.class _normalizedKey:senderNickname];

	NSMutableDictionary<NSString *, IRCTypingEntry *> *targetEntries = self.entriesByTarget[targetKey];

	if (targetEntries[senderKey] == nil) {
		return NO;
	}

	[targetEntries removeObjectForKey:senderKey];

	if (targetEntries.count == 0) {
		[self.entriesByTarget removeObjectForKey:targetKey];
	}

	return YES;
}

- (BOOL)clearSenderEverywhere:(NSString *)senderNickname
{
	if (senderNickname.length == 0) {
		return NO;
	}

	NSString *senderKey = [self.class _normalizedKey:senderNickname];
	BOOL removedAny = NO;

	for (NSString *targetKey in [self.entriesByTarget allKeys]) {
		NSMutableDictionary<NSString *, IRCTypingEntry *> *targetEntries = self.entriesByTarget[targetKey];

		if (targetEntries[senderKey] != nil) {
			[targetEntries removeObjectForKey:senderKey];
			removedAny = YES;

			if (targetEntries.count == 0) {
				[self.entriesByTarget removeObjectForKey:targetKey];
			}
		}
	}

	return removedAny;
}

- (BOOL)clearTarget:(NSString *)targetName
{
	if (targetName.length == 0) {
		return NO;
	}

	NSString *targetKey = [self.class _normalizedKey:targetName];

	if (self.entriesByTarget[targetKey] == nil) {
		return NO;
	}

	[self.entriesByTarget removeObjectForKey:targetKey];

	return YES;
}

- (BOOL)pruneExpiredAtTime:(NSTimeInterval)timestamp
{
	BOOL removedAny = NO;

	for (NSString *targetKey in [self.entriesByTarget allKeys]) {
		NSMutableDictionary<NSString *, IRCTypingEntry *> *targetEntries = self.entriesByTarget[targetKey];

		for (NSString *senderKey in [targetEntries allKeys]) {
			IRCTypingEntry *entry = targetEntries[senderKey];

			if (entry.expiresAt <= timestamp) {
				[targetEntries removeObjectForKey:senderKey];
				removedAny = YES;
			}
		}

		if (targetEntries.count == 0) {
			[self.entriesByTarget removeObjectForKey:targetKey];
		}
	}

	return removedAny;
}

- (void)resetAll
{
	[self.entriesByTarget removeAllObjects];
	[self resetOutgoingState];
}

- (NSArray<NSString *> *)activeSendersForTarget:(NSString *)targetName
										 atTime:(NSTimeInterval)timestamp
{
	if (targetName.length == 0) {
		return @[];
	}

	[self pruneExpiredAtTime:timestamp];

	NSString *targetKey = [self.class _normalizedKey:targetName];
	NSDictionary<NSString *, IRCTypingEntry *> *targetEntries = self.entriesByTarget[targetKey];

	if (targetEntries.count == 0) {
		return @[];
	}

	NSArray<IRCTypingEntry *> *sortedEntries =
	[targetEntries.allValues sortedArrayUsingComparator:^NSComparisonResult(IRCTypingEntry *a, IRCTypingEntry *b) {
		return [a.displayNickname localizedCaseInsensitiveCompare:b.displayNickname];
	}];

	NSMutableArray<NSString *> *nicknames = [NSMutableArray arrayWithCapacity:sortedEntries.count];

	for (IRCTypingEntry *entry in sortedEntries) {
		[nicknames addObject:entry.displayNickname];
	}

	return [nicknames copy];
}

- (nullable NSString *)formattedIndicatorForTarget:(NSString *)targetName
											atTime:(NSTimeInterval)timestamp
{
	NSArray<NSString *> *senders = [self activeSendersForTarget:targetName atTime:timestamp];

	if (senders.count == 0) {
		return nil;
	} else if (senders.count == 1) {
		return [NSString stringWithFormat:@"%@ is typing…", senders[0]];
	} else if (senders.count == 2) {
		return [NSString stringWithFormat:@"%@ and %@ are typing…", senders[0], senders[1]];
	} else {
		NSUInteger remaining = (senders.count - 2);

		if (remaining == 1) {
			return [NSString stringWithFormat:@"%@, %@, and 1 other are typing…", senders[0], senders[1]];
		}

		return [NSString stringWithFormat:@"%@, %@, and %lu others are typing…", senders[0], senders[1], (unsigned long)remaining];
	}
}

#pragma mark - Outgoing

- (IRCTypingState)outgoingStateForInputText:(nullable NSString *)inputText
									 target:(nullable NSString *)targetName
							  globalConsent:(BOOL)globalConsent
							channelDisabled:(BOOL)channelDisabled
						 messageTagsEnabled:(BOOL)messageTagsEnabled
								isConnected:(BOOL)isConnected
									 atTime:(NSTimeInterval)timestamp
{
	if (globalConsent == NO || channelDisabled || messageTagsEnabled == NO || isConnected == NO || targetName.length == 0) {
		return IRCTypingStateNone;
	}

	NSString *targetKey = [self.class _normalizedKey:targetName];
	BOOL eligible = [self.class inputTextEligibleForTypingIndicator:inputText];

	if (eligible == NO) {
		if (self.lastOutgoingState == IRCTypingStateActive || self.lastOutgoingState == IRCTypingStatePaused) {
			if ([self.lastOutgoingTargetKey isEqualToString:targetKey]) {
				[self resetOutgoingState];

				return IRCTypingStateDone;
			}
		}

		return IRCTypingStateNone;
	}

	if ([self.lastOutgoingTargetKey isEqualToString:targetKey] &&
		self.lastOutgoingState == IRCTypingStateActive &&
		self.lastOutgoingSentAt >= 0.0 &&
		(timestamp - self.lastOutgoingSentAt) < IRCTypingActiveThrottleInterval)
	{
		return IRCTypingStateNone;
	}

	self.lastOutgoingTargetKey = targetKey;
	self.lastOutgoingState = IRCTypingStateActive;
	self.lastOutgoingSentAt = timestamp;

	return IRCTypingStateActive;
}

- (IRCTypingState)outgoingStateOnClearOrSendForTarget:(nullable NSString *)targetName
										globalConsent:(BOOL)globalConsent
									  channelDisabled:(BOOL)channelDisabled
								   messageTagsEnabled:(BOOL)messageTagsEnabled
										  isConnected:(BOOL)isConnected
{
	if (targetName.length == 0) {
		[self resetOutgoingState];

		return IRCTypingStateNone;
	}

	NSString *targetKey = [self.class _normalizedKey:targetName];

	BOOL wasTypingOnTarget =
	((self.lastOutgoingState == IRCTypingStateActive || self.lastOutgoingState == IRCTypingStatePaused) &&
	 [self.lastOutgoingTargetKey isEqualToString:targetKey]);

	[self resetOutgoingState];

	if (wasTypingOnTarget == NO || globalConsent == NO || channelDisabled || messageTagsEnabled == NO || isConnected == NO) {
		return IRCTypingStateNone;
	}

	return IRCTypingStateDone;
}

- (void)resetOutgoingState
{
	self.lastOutgoingTargetKey = nil;
	self.lastOutgoingState = IRCTypingStateNone;
	self.lastOutgoingSentAt = -1.0;
}

@end

NS_ASSUME_NONNULL_END
