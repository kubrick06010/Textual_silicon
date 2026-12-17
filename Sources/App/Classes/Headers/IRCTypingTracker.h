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

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, IRCTypingState) {
	IRCTypingStateNone = 0,
	IRCTypingStateActive,
	IRCTypingStatePaused,
	IRCTypingStateDone,
};

FOUNDATION_EXPORT NSTimeInterval const IRCTypingActiveExpiryInterval;   // 6.0s (IRCv3 spec)
FOUNDATION_EXPORT NSTimeInterval const IRCTypingPausedExpiryInterval;   // 30.0s (IRCv3 spec)
FOUNDATION_EXPORT NSTimeInterval const IRCTypingActiveThrottleInterval; // 3.0s (IRCv3 spec)
FOUNDATION_EXPORT NSTimeInterval const IRCTypingPausedThrottleInterval; // 30.0s (IRCv3 spec)

@interface IRCTypingTracker : NSObject

+ (IRCTypingState)typingStateFromTagValue:(nullable NSString *)tagValue;
+ (nullable NSString *)tagValueForTypingState:(IRCTypingState)state;
+ (nullable NSString *)formattedTagMessageCommandForState:(IRCTypingState)state target:(NSString *)target;
+ (BOOL)inputTextEligibleForTypingIndicator:(nullable NSString *)inputText;

/* Coerce a user-input value (which may be an NSAttributedString coming from the
 input field, an NSString, or nil) into a plain NSString safe to run NSString
 methods on. Never returns nil. Used so the /typing slash-command check never
 messages an NSAttributedString with an NSString-only selector. */
+ (NSString *)plainInputStringForSlashCommand:(nullable id)input;

/* A channel either uses the global Preferences setting ("Use default") or
 turns it off for itself ("Never", the channel override); it can never turn
 on what Preferences turns off. Returns the text shown under the channel's
 pop-up button and in the /typing summary: "Inherited: On",
 "Inherited: Off" or "Off in this channel". */
+ (NSString *)channelSettingSummaryWithGlobalEnabled:(BOOL)globalEnabled channelOverride:(BOOL)channelOverride;

/* Incoming state (ephemeral, per target) */
- (BOOL)recordIncomingState:(IRCTypingState)state
				 fromSender:(NSString *)senderNickname
				  forTarget:(NSString *)targetName
			  localNickname:(nullable NSString *)localNickname
			channelDisabled:(BOOL)channelDisabled
					 atTime:(NSTimeInterval)timestamp;

- (BOOL)clearSender:(NSString *)senderNickname forTarget:(NSString *)targetName;
- (BOOL)clearSenderEverywhere:(NSString *)senderNickname;
- (BOOL)clearTarget:(NSString *)targetName;
- (BOOL)pruneExpiredAtTime:(NSTimeInterval)timestamp;
- (void)resetAll;

- (NSArray<NSString *> *)activeSendersForTarget:(NSString *)targetName
										 atTime:(NSTimeInterval)timestamp;

- (nullable NSString *)formattedIndicatorForTarget:(NSString *)targetName
											atTime:(NSTimeInterval)timestamp;

/* Outgoing consent + throttle policy */
- (IRCTypingState)outgoingStateForInputText:(nullable NSString *)inputText
									 target:(nullable NSString *)targetName
							  globalConsent:(BOOL)globalConsent
							channelDisabled:(BOOL)channelDisabled
						 messageTagsEnabled:(BOOL)messageTagsEnabled
								isConnected:(BOOL)isConnected
									 atTime:(NSTimeInterval)timestamp;

- (IRCTypingState)outgoingStateOnClearOrSendForTarget:(nullable NSString *)targetName
										globalConsent:(BOOL)globalConsent
									  channelDisabled:(BOOL)channelDisabled
								   messageTagsEnabled:(BOOL)messageTagsEnabled
										  isConnected:(BOOL)isConnected;

- (void)resetOutgoingState;

@end

NS_ASSUME_NONNULL_END
