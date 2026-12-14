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

#pragma mark - IRCv3 Message Tags

/* Spec-compliant single-pass IRCv3 message-tags escaping/unescaping.
 * Ref: https://ircv3.net/specs/extensions/message-tags.html */
FOUNDATION_EXPORT NSString *IRCv3EncodeMessageTagValue(NSString *value);
FOUNDATION_EXPORT NSString *IRCv3DecodeMessageTagValue(NSString *value);
FOUNDATION_EXPORT BOOL IRCv3IsValidMessageTagKey(NSString *key);
FOUNDATION_EXPORT NSString * _Nullable IRCv3FormatMessageTags(NSDictionary<NSString *, NSString *> *tags);
FOUNDATION_EXPORT NSString * _Nullable IRCv3PrependMessageTagsToLine(NSDictionary<NSString *, NSString *> * _Nullable tags, NSString *line);

#pragma mark - IRCv3 CAP 302 Negotiation

typedef NS_ENUM(NSUInteger, IRCv3CapSubcommand) {
	IRCv3CapSubcommandUnknown = 0,
	IRCv3CapSubcommandLS,
	IRCv3CapSubcommandLIST,
	IRCv3CapSubcommandACK,
	IRCv3CapSubcommandNAK,
	IRCv3CapSubcommandNEW,
	IRCv3CapSubcommandDEL,
};

@interface IRCv3CapabilityToken : NSObject
@property (readonly, copy) NSString *rawToken;
@property (readonly, copy) NSString *name;
@property (readonly, copy, nullable) NSString *value;
@property (readonly, copy, nullable) NSArray<NSString *> *commaSeparatedOptions;
@property (readonly) BOOL isDisable;
@property (readonly) BOOL requiresAck;
@property (readonly) BOOL isSticky;

+ (nullable instancetype)tokenFromRawString:(NSString *)rawToken;
@end

@interface IRCv3CapEvent : NSObject
@property (readonly) IRCv3CapSubcommand subcommand;
@property (readonly, copy) NSString *target;
@property (readonly) BOOL isMultilineContinuation;
@property (readonly, copy) NSArray<IRCv3CapabilityToken *> *tokens;

+ (nullable instancetype)eventWithParameters:(NSArray<NSString *> *)parameters;
@end

@interface IRCv3CapabilityNegotiator : NSObject
@property (readonly) BOOL isPaused;
@property (readonly) BOOL isAwaitingLSFinalLine;
@property (readonly) BOOL isRegistrationCompleted;
@property (readonly) NSUInteger pendingRequestCount;
@property (readonly, copy) NSSet<NSString *> *advertisedCapabilities;
@property (readonly, copy) NSDictionary<NSString *, NSString *> *advertisedCapabilityValues;

- (void)reset;

- (void)recordAdvertisedToken:(IRCv3CapabilityToken *)token;
- (void)removeAdvertisedCapabilityNamed:(NSString *)capabilityName;
- (BOOL)isCapabilityAdvertised:(NSString *)capabilityName;
- (nullable NSString *)valueForAdvertisedCapability:(NSString *)capabilityName;

- (void)beginLSResponseMultiline:(BOOL)isMultilineContinuation;
- (void)enqueueRequestForCapabilityNamed:(NSString *)capabilityName;
- (nullable NSString *)dequeueNextCapabilityToRequest;
- (BOOL)shouldSendCapEnd;

- (void)markRegistrationCompleted;
- (void)pause;
- (void)resume;
@end

#pragma mark - IRCv3 Standard Replies (FAIL / WARN / NOTE)

typedef NS_ENUM(NSUInteger, IRCv3StandardReplyType) {
	IRCv3StandardReplyTypeFail = 0,
	IRCv3StandardReplyTypeWarn,
	IRCv3StandardReplyTypeNote,
};

@interface IRCv3StandardReply : NSObject
@property (readonly) IRCv3StandardReplyType type;
@property (readonly, copy) NSString *typeString;
@property (readonly, copy) NSString *command;
@property (readonly, copy) NSString *code;
@property (readonly, copy) NSArray<NSString *> *context;
@property (readonly, copy) NSString *descriptionText;

+ (nullable instancetype)replyWithCommand:(NSString *)replyTypeCommand
							   parameters:(NSArray<NSString *> *)parameters;

- (NSString *)formattedDisplayString;
@end

#pragma mark - IRCv3 Labeled Response

typedef NS_ENUM(NSUInteger, IRCv3LabeledResponseKind) {
	IRCv3LabeledResponseKindSingleMessage = 0,
	IRCv3LabeledResponseKindBatch,
	IRCv3LabeledResponseKindAck,
	IRCv3LabeledResponseKindTimedOut,
	IRCv3LabeledResponseKindCancelled,
};

@interface IRCv3LabeledResponse : NSObject
@property (readonly, copy) NSString *label;
@property (readonly, copy) NSString *command;
@property (readonly) IRCv3LabeledResponseKind kind;
@property (readonly, copy) NSArray *messages;
@end

/* Return YES to consume the response and suppress default client handling;
 * return NO to allow default handling to proceed as usual. */
typedef BOOL (^IRCv3LabeledResponseHandler)(IRCv3LabeledResponse *response);

FOUNDATION_EXPORT NSTimeInterval const IRCv3LabeledResponseDefaultTimeoutInterval;

@interface IRCv3LabeledResponseTracker : NSObject
@property (readonly) NSUInteger pendingRequestCount;

- (NSString *)registerRequestForCommand:(NSString *)command
								timeout:(NSTimeInterval)timeout
								 atTime:(NSTimeInterval)timestamp
							 completion:(nullable IRCv3LabeledResponseHandler)completion;

- (BOOL)hasPendingRequestForLabel:(nullable NSString *)label;
- (void)discardPendingRequestForLabel:(NSString *)label;

/* Returns YES when a registered completion handler consumed the response. */
- (BOOL)completeLabel:(NSString *)label withSingleMessage:(id)message;
- (BOOL)completeLabel:(NSString *)label withBatchMessages:(NSArray *)messages;

/* Returns YES when a pending request matched the label. */
- (BOOL)completeLabelWithAck:(NSString *)label;

- (NSUInteger)expirePendingRequestsAtTime:(NSTimeInterval)timestamp;
- (void)cancelAllPendingRequests;
@end

#pragma mark - IRCv3 Message ID Deduplication

FOUNDATION_EXPORT NSUInteger const IRCv3MessageDeduplicatorDefaultCapacityPerTarget;

@interface IRCv3MessageDeduplicator : NSObject
@property (readonly) NSUInteger capacityPerTarget;

- (instancetype)initWithCapacityPerTarget:(NSUInteger)capacityPerTarget NS_DESIGNATED_INITIALIZER;

/* Returns YES if the message should be accepted (new msgid, or nil/empty msgid).
 * Returns NO if the msgid has already been recorded for this target. */
- (BOOL)recordMessageIdentifier:(nullable NSString *)messageIdentifier forTarget:(NSString *)targetName;
- (BOOL)hasRecordedMessageIdentifier:(nullable NSString *)messageIdentifier forTarget:(NSString *)targetName;

- (void)clearTarget:(NSString *)targetName;
- (void)resetAll;
@end

#pragma mark - IRCv3 User Identity & Metadata Helpers

/* Normalizes an IRCv3 account token (e.g. from ACCOUNT, extended-join, or @account).
 * Returns nil for nil, empty strings, or "*" (logged out / unauthenticated). */
FOUNDATION_EXPORT NSString * _Nullable IRCv3NormalizeAccountName(NSString * _Nullable rawAccount);

/* Checks whether a RPL_WHOREPLY (352) flags string contains the server's BOT=<char> mode symbol. */
FOUNDATION_EXPORT BOOL IRCv3WhoFlagsContainBotMode(NSString * _Nullable flags, NSString * _Nullable botModeSymbol);

/* Formats a human-readable channel line for an IRCv3 invite-notify broadcast targeting another user. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3FormatThirdPartyInviteMessage(NSString *inviterNickname,
																		  NSString *invitedNickname,
																		  NSString *channelName);

@interface IRCv3ExtendedJoinInfo : NSObject
@property (readonly, copy) NSString *channelName;
@property (readonly) BOOL hasExtendedInfo;
@property (readonly, copy, nullable) NSString *accountName;
@property (readonly, copy, nullable) NSString *realName;

+ (nullable instancetype)infoWithJoinParameters:(NSArray<NSString *> *)parameters;
@end

#pragma mark - IRCv3 ISO-8601 UTC Timestamps

/* Formats/parses IRCv3 server-time / chathistory / read-marker UTC ISO-8601 timestamps
 * (YYYY-MM-DDThh:mm:ss.sssZ; parser also accepts YYYY-MM-DDThh:mm:ssZ). */
FOUNDATION_EXPORT NSString * _Nullable IRCv3FormatISOTimestamp(NSDate *date);
FOUNDATION_EXPORT NSDate * _Nullable IRCv3ParseISOTimestamp(NSString * _Nullable timestampString);

#pragma mark - IRCv3 Chat History (draft/chathistory)

FOUNDATION_EXPORT NSUInteger const IRCv3ChatHistoryDefaultLimit;

FOUNDATION_EXPORT NSUInteger IRCv3ClampChatHistoryLimit(NSUInteger requestedLimit, NSUInteger serverMaxLimit);
FOUNDATION_EXPORT NSString *IRCv3ChatHistoryReferenceString(NSString * _Nullable messageIdentifier, NSDate * _Nullable timestamp);

@interface IRCv3ChatHistoryRequest : NSObject
@property (readonly, copy) NSString *subcommand;
@property (readonly, copy, nullable) NSString *target;
@property (readonly, copy) NSArray<NSString *> *arguments;

+ (nullable instancetype)latestRequestForTarget:(NSString *)target
									  reference:(nullable NSString *)reference
										  limit:(NSUInteger)limit
								 serverMaxLimit:(NSUInteger)serverMaxLimit;

+ (nullable instancetype)beforeRequestForTarget:(NSString *)target
									  reference:(NSString *)reference
										  limit:(NSUInteger)limit
								 serverMaxLimit:(NSUInteger)serverMaxLimit;

+ (nullable instancetype)afterRequestForTarget:(NSString *)target
									 reference:(NSString *)reference
										 limit:(NSUInteger)limit
								serverMaxLimit:(NSUInteger)serverMaxLimit;

+ (nullable instancetype)aroundRequestForTarget:(NSString *)target
									  reference:(NSString *)reference
										  limit:(NSUInteger)limit
								 serverMaxLimit:(NSUInteger)serverMaxLimit;

+ (nullable instancetype)betweenRequestForTarget:(NSString *)target
								  startReference:(NSString *)startReference
									endReference:(NSString *)endReference
										   limit:(NSUInteger)limit
								  serverMaxLimit:(NSUInteger)serverMaxLimit;

+ (nullable instancetype)targetsRequestWithStartTimestamp:(NSDate *)startDate
											 endTimestamp:(NSDate *)endDate
													limit:(NSUInteger)limit
										   serverMaxLimit:(NSUInteger)serverMaxLimit;

+ (nullable instancetype)requestFromSlashCommandArguments:(nullable NSString *)arguments
											defaultTarget:(nullable NSString *)defaultTarget
										   serverMaxLimit:(NSUInteger)serverMaxLimit;
@end

#pragma mark - IRCv3 Read Marker (draft/read-marker / MARKREAD)

@interface IRCv3ReadMarkerEvent : NSObject
@property (readonly, copy) NSString *target;
@property (readonly) BOOL hasTimestamp;
@property (readonly) NSTimeInterval timestamp;
@property (readonly, copy, nullable) NSDate *date;

+ (nullable instancetype)eventWithParameters:(NSArray<NSString *> *)parameters;
@end

@interface IRCv3ReadMarkerTracker : NSObject
- (void)reset;
- (void)clearTarget:(NSString *)targetName;

- (void)recordIncomingEvent:(IRCv3ReadMarkerEvent *)event;
- (NSTimeInterval)serverTimestampForTarget:(NSString *)targetName;

- (BOOL)isMessageTimestampRead:(NSTimeInterval)messageTimestamp forTarget:(NSString *)targetName;
- (BOOL)shouldClearLocalUnreadForTarget:(NSString *)targetName latestLocalMessageTimestamp:(NSTimeInterval)latestLocalTimestamp;

	/* Returns "timestamp=<ISO>" only when date strictly advances past both server and last-sent markers. */
- (nullable NSString *)markReadTimestampParameterIfAdvancingForTarget:(NSString *)targetName date:(nullable NSDate *)date;
@end

#pragma mark - IRCv3 Replies (+reply) & Reactions (+draft/react)

FOUNDATION_EXPORT BOOL IRCv3IsValidMessageIdentifier(NSString * _Nullable messageIdentifier);
FOUNDATION_EXPORT BOOL IRCv3IsValidReactionValue(NSString * _Nullable reactionValue);

/* Extracts a validated reply target msgid from @+reply (preferred) or @+draft/reply. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3ReplyMessageIdentifierFromTags(NSDictionary<NSString *, NSString *> * _Nullable tags);

/* Extracts a validated reaction emoji/token from @+draft/react (preferred) or @+react. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3ReactionValueFromTags(NSDictionary<NSString *, NSString *> * _Nullable tags);

/* Builds outgoing client-only tag dictionaries for PRIVMSG/NOTICE replies and TAGMSG reactions. */
FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> * _Nullable IRCv3ReplyMessageTags(NSString * _Nullable replyToMessageIdentifier);
FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> * _Nullable IRCv3ReactionMessageTags(NSString * _Nullable reactionValue,
																							NSString * _Nullable replyToMessageIdentifier);

/* Optional slash-command parsers for power users / scripting (/reply <msgid> <text>, /react <msgid> <emoji>). */
FOUNDATION_EXPORT BOOL IRCv3ParseReplySlashCommandArguments(NSString * _Nullable arguments,
															NSString * _Nullable * _Nullable outMessageIdentifier,
															NSString * _Nullable * _Nullable outMessageText);
FOUNDATION_EXPORT BOOL IRCv3ParseReactSlashCommandArguments(NSString * _Nullable arguments,
															NSString * _Nullable * _Nullable outMessageIdentifier,
															NSString * _Nullable * _Nullable outReactionValue);

@interface IRCv3ReplyDraft : NSObject
@property (readonly, copy) NSString *messageIdentifier;
@property (readonly, copy, nullable) NSString *senderNickname;
@property (readonly, copy, nullable) NSString *messagePreview;

+ (nullable instancetype)draftWithMessageIdentifier:(NSString *)messageIdentifier
									 senderNickname:(nullable NSString *)senderNickname
									 messagePreview:(nullable NSString *)messagePreview;
@end

@interface IRCv3ReactionEvent : NSObject
@property (readonly, copy) NSString *messageIdentifier;
@property (readonly, copy) NSString *reaction;
@property (readonly, copy) NSString *senderNickname;

+ (nullable instancetype)eventWithTags:(nullable NSDictionary<NSString *, NSString *> *)tags
						senderNickname:(nullable NSString *)senderNickname;
@end

@interface IRCv3ReactionSummary : NSObject
@property (readonly, copy) NSString *reaction;
@property (readonly, copy) NSArray<NSString *> *senders;
@property (readonly) NSUInteger count;

- (BOOL)containsSenderNickname:(nullable NSString *)nickname;
- (NSDictionary<NSString *, id> *)dictionaryRepresentationWithLocalNickname:(nullable NSString *)localNickname;
@end

FOUNDATION_EXPORT NSUInteger const IRCv3ReactionTrackerDefaultCapacityPerTarget;

@interface IRCv3ReactionTracker : NSObject
@property (readonly) NSUInteger capacityPerTarget;

- (instancetype)initWithCapacityPerTarget:(NSUInteger)capacityPerTarget NS_DESIGNATED_INITIALIZER;

/* Returns YES when the reaction state changed (new sender+reaction pair). */
- (BOOL)recordReaction:(NSString *)reaction
  forMessageIdentifier:(NSString *)messageIdentifier
				sender:(NSString *)senderNickname
			  inTarget:(NSString *)targetName;

- (NSArray<IRCv3ReactionSummary *> *)reactionsForMessageIdentifier:(NSString *)messageIdentifier
														  inTarget:(NSString *)targetName;

- (NSArray<NSDictionary<NSString *, id> *> *)serializedReactionsForMessageIdentifier:(NSString *)messageIdentifier
																			inTarget:(NSString *)targetName
																	   localNickname:(nullable NSString *)localNickname;

- (NSArray<NSString *> *)trackedMessageIdentifiersInTarget:(NSString *)targetName;

- (void)clearTarget:(NSString *)targetName;
- (void)resetAll;
@end

#pragma mark - IRCv3 SASL Framing & SCRAM-SHA-256 (RFC 7677)

/* Splits raw SASL payload bytes into <= 400-byte Base64 AUTHENTICATE chunks,
 * appending "+" when empty or when the final chunk is exactly 400 bytes. */
FOUNDATION_EXPORT NSArray<NSString *> *IRCv3EncodeSASLPayloadChunks(NSData * _Nullable payloadData);

/* Escapes a SASL username per RFC 5802 ('=' -> "=3D", ',' -> "=2C").
 * Returns nil for empty strings or strings containing ASCII control characters. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3EscapeSASLUsername(NSString * _Nullable username);

@interface IRCv3SASLChunkBuffer : NSObject
/* Appends one AUTHENTICATE parameter chunk.
 * Returns YES when the message is complete (outPayloadData populated, or outError set YES).
 * Returns NO when more 400-byte chunks are expected. */
- (BOOL)appendEncodedChunk:(NSString *)chunk
	   completePayloadData:(NSData * _Nullable * _Nullable)outPayloadData
					 error:(BOOL * _Nullable)outError;
- (void)reset;
@end

typedef NS_ENUM(NSUInteger, IRCv3SCRAMState) {
	IRCv3SCRAMStateInitial = 0,
	IRCv3SCRAMStateAwaitingServerFirst,
	IRCv3SCRAMStateAwaitingServerFinal,
	IRCv3SCRAMStateAuthenticated,
	IRCv3SCRAMStateFailed,
};

@interface IRCv3SCRAMSHA256Session : NSObject
@property (readonly) IRCv3SCRAMState state;
@property (readonly, copy) NSString *clientNonce;

- (nullable instancetype)initWithUsername:(NSString *)username
								 password:(NSString *)password;

- (nullable instancetype)initWithUsername:(NSString *)username
								 password:(NSString *)password
							  clientNonce:(nullable NSString *)clientNonce NS_DESIGNATED_INITIALIZER;

- (nullable NSString *)clientFirstMessage;
- (nullable NSString *)processServerFirstMessage:(NSString *)serverFirstMessage;
- (BOOL)verifyServerFinalMessage:(NSString *)serverFinalMessage;
@end

#pragma mark - IRCv3 Strict Transport Security (sts)

@interface IRCv3STSPolicy : NSObject
@property (readonly) uint16_t port;
@property (readonly) BOOL hasDuration;
@property (readonly) uint64_t duration;
@property (readonly) BOOL isPreload;

+ (nullable instancetype)policyWithCapabilityValue:(nullable NSString *)capabilityValue;
@end

@interface IRCv3STSCachedPolicy : NSObject
@property (readonly, copy) NSString *hostname;
@property (readonly) uint16_t port;
@property (readonly) uint64_t duration;
@property (readonly) NSTimeInterval expiresAt;

- (BOOL)isExpiredAtTimestamp:(NSTimeInterval)timestamp;
@end

FOUNDATION_EXPORT NSString * const IRCv3STSPolicyStoreUserDefaultsKey;

@interface IRCv3STSPolicyStore : NSObject
+ (instancetype)sharedStore;

- (instancetype)initWithUserDefaults:(nullable NSUserDefaults *)userDefaults
						  storageKey:(nullable NSString *)storageKey NS_DESIGNATED_INITIALIZER;

- (nullable IRCv3STSCachedPolicy *)activePolicyForHostname:(NSString *)hostname
											   atTimestamp:(NSTimeInterval)timestamp;

/* Per IRCv3 STS spec, policies are ONLY persisted when received over a secure TLS connection,
 * using the currently connected TLS port (ignoring any port= key). duration=0 removes the policy. */
- (void)applyPolicy:(IRCv3STSPolicy *)policy
  forSecureHostname:(NSString *)hostname
	  connectedPort:(uint16_t)connectedPort
		atTimestamp:(NSTimeInterval)timestamp;

- (void)removePolicyForHostname:(NSString *)hostname;
- (void)resetAll;
@end

#pragma mark - IRCv3 Multiline (draft/multiline) & Reply Mention Fallback

@interface IRCv3MultilineLimits : NSObject
@property (readonly) NSUInteger maxBytes;
@property (readonly) NSUInteger maxLines; /* 0 means no server-advertised line cap. */

+ (nullable instancetype)limitsWithCapabilityValue:(nullable NSString *)capabilityValue;
@end

@interface IRCv3MultilineBatchLine : NSObject
@property (readonly, copy) NSString *text;
@property (readonly) BOOL isConcatenation;

+ (instancetype)lineWithText:(NSString *)text isConcatenation:(BOOL)isConcatenation;
@end

/* Reassembles incoming draft/multiline batch lines into a single \n-separated payload. */
FOUNDATION_EXPORT NSString *IRCv3AssembleIncomingMultilineText(NSArray<IRCv3MultilineBatchLine *> *lines);

/* Splits an outgoing multi-line or long message into draft/multiline batch lines honoring
 * maxBytes, maxLines, and UTF-8 composed-character boundaries (using concat when needed).
 * Returns nil when the text fits a single standard PRIVMSG or exceeds server limits. */
FOUNDATION_EXPORT NSArray<IRCv3MultilineBatchLine *> * _Nullable IRCv3BuildOutgoingMultilineLines(NSString *text,
																								  NSUInteger maxBytes,
																								  NSUInteger maxLines,
																								  NSUInteger singleLineByteBudget);

/* Formats the complete outgoing BATCH +ref ... / child lines / BATCH -ref wire sequence. */
FOUNDATION_EXPORT NSArray<NSString *> * _Nullable IRCv3MultilineBatchWireLines(NSString *batchReference,
																			   NSString *batchType,
																			   NSString *command,
																			   NSString *target,
																			   NSArray<IRCv3MultilineBatchLine *> *lines,
																			   NSDictionary<NSString *, NSString *> * _Nullable batchTags,
																			   NSString *concatTagKey);

/* Legacy-client fallback for +reply in channels: returns "<replyTargetNickname>: " when
 * replying to another user in a channel and messageText does not already begin with their nick. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3ReplyMentionFallbackPrefix(NSString *messageText,
																	   NSString * _Nullable replyTargetNickname,
																	   NSString * _Nullable localNickname,
																	   BOOL isChannel);
FOUNDATION_EXPORT NSString *IRCv3ApplyReplyMentionFallback(NSString *messageText,
														   NSString * _Nullable replyTargetNickname,
														   NSString * _Nullable localNickname,
														   BOOL isChannel);

NS_ASSUME_NONNULL_END
