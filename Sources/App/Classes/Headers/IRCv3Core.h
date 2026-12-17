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

/* Reference for the CHATHISTORY LATEST sent after joining a channel. When the channel already
 shows messages from a previous session and the last server time (Unix seconds) is known, only
 what was missed since then is requested ("timestamp=…"); otherwise the latest messages ("*"). */
FOUNDATION_EXPORT NSString *IRCv3ChatHistoryJoinReference(BOOL hasPreviousSessionMessages, NSTimeInterval lastSeenServerTime);

/* Whether missed messages are recovered with a playback module ("play" to *playback) instead of
 CHATHISTORY. A real ZNC keeps using its playback module. A server that offers both, such as Ergo
 (which emulates znc.in/playback), uses CHATHISTORY: its playback emulation returns nothing for
 ordinary sessions and, with echo-message, the "play" request comes back as a private message. */
FOUNDATION_EXPORT BOOL IRCv3UsesPlaybackForMissedMessages(BOOL playbackEnabled, BOOL chatHistoryEnabled, BOOL connectedToZNC);

/* draft/event-playback: membership and channel events replayed inside a chathistory
 batch are only printed, never applied to the member list. Returns the parameters
 for such a print-only message (QUIT and NICK carry no channel, so the batch target
 is put first, which is what the print-only handlers expect), or nil for commands
 that are not replayed events (PRIVMSG, NOTICE, TAGMSG and others). */
FOUNDATION_EXPORT NSArray<NSString *> * _Nullable IRCv3ChatHistoryEventParameters(NSString *command, NSArray<NSString *> *parameters, NSString *batchTarget);

/* Ergo, without draft/event-playback, replays events as PRIVMSG from "HistServ". */
FOUNDATION_EXPORT BOOL IRCv3ChatHistoryIsHistServMessage(NSString * _Nullable senderNickname);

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
@property (readonly) NSTimeInterval messageTimestamp;

+ (nullable instancetype)draftWithMessageIdentifier:(NSString *)messageIdentifier
									 senderNickname:(nullable NSString *)senderNickname
									 messagePreview:(nullable NSString *)messagePreview;

+ (nullable instancetype)draftWithMessageIdentifier:(NSString *)messageIdentifier
									 senderNickname:(nullable NSString *)senderNickname
									 messagePreview:(nullable NSString *)messagePreview
								   messageTimestamp:(NSTimeInterval)messageTimestamp;
@end

/* Formats a compact relative age ("5m ago", "2h ago", "3d ago") for a quoted message.
 * Returns nil for invalid timestamps or messages younger than 60 seconds.
 * Sets *outIsStale to YES when the message is at least 1 hour old. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3FormatRelativeMessageAge(NSTimeInterval messageTimestamp,
																	 NSTimeInterval nowTimestamp,
																	 BOOL * _Nullable outIsStale);

FOUNDATION_EXPORT NSUInteger const IRCv3OwnMessageTrackerDefaultCapacityPerTarget;

@interface IRCv3OwnMessageTracker : NSObject
@property (readonly) NSUInteger capacityPerTarget;

- (instancetype)initWithCapacityPerTarget:(NSUInteger)capacityPerTarget NS_DESIGNATED_INITIALIZER;

- (void)recordOwnMessageIdentifier:(nullable NSString *)messageIdentifier
						 forTarget:(nullable NSString *)targetName;
- (BOOL)isOwnMessageIdentifier:(nullable NSString *)messageIdentifier
					 forTarget:(nullable NSString *)targetName;
- (void)clearTarget:(nullable NSString *)targetName;
- (void)resetAll;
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

#pragma mark - IRCv3 Multiline (draft/multiline)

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

#pragma mark - Per-Server Disabled Capabilities

/* Normalizes a capability token by trimming whitespace, stripping leading CAP modifiers
 * (-, ~, =), stripping any =value suffix, and lowercasing. Returns nil if invalid. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3NormalizeCapabilityName(NSString * _Nullable capabilityName);

/* Returns a deduplicated array of normalized capability names preserving order. */
FOUNDATION_EXPORT NSArray<NSString *> *IRCv3NormalizedDisabledCapabilities(NSArray<NSString *> * _Nullable rawCapabilities);

/* Checks whether capabilityName is excluded by disabledCapabilities (case-insensitive,
 * matching draft/<cap> and <cap> equivalently). */
FOUNDATION_EXPORT BOOL IRCv3IsCapabilityDisabled(NSString * _Nullable capabilityName,
												 NSArray<NSString *> * _Nullable disabledCapabilities);

#pragma mark - Wake-Aware Exponential Reconnect Policy

FOUNDATION_EXPORT NSTimeInterval const IRCv3ReconnectInitialInterval;
FOUNDATION_EXPORT NSTimeInterval const IRCv3ReconnectMaximumInterval;
FOUNDATION_EXPORT NSTimeInterval const IRCv3ReconnectPostWakeDelay;

/* Classifies IRC numerics that indicate permanent auth rejection or server bans. */
FOUNDATION_EXPORT BOOL IRCv3IsFatalAuthOrBanNumeric(NSUInteger numeric,
													 NSString * _Nullable * _Nullable outReason);

/* Classifies IRC ERROR closing-link messages that should halt auto-reconnect. */
FOUNDATION_EXPORT BOOL IRCv3IsFatalDisconnectErrorMessage(NSString * _Nullable errorMessage,
														  NSString * _Nullable * _Nullable outReason);

@interface IRCv3ReconnectPolicy : NSObject
@property (readonly) NSUInteger attemptCount;
@property (readonly) NSTimeInterval currentInterval;
@property (readonly) BOOL hasPendingReconnectAfterWake;
@property (readonly) BOOL suppressedDueToFatalError;
@property (readonly, copy, nullable) NSString *fatalErrorReason;

- (NSTimeInterval)nextDelayForReconnectAttempt;
- (void)markReconnectDeferredForSleep;
- (NSTimeInterval)consumeWakeDelayIfPending;
- (void)markFatalErrorWithReason:(NSString *)reason;
- (void)resetForSuccessfulConnection;
- (void)resetForManualConnect;
@end

#pragma mark - Offline Unsent Message Store

FOUNDATION_EXPORT NSUInteger const IRCv3UnsentMessageStoreDefaultCapacity;

@interface IRCv3UnsentMessageRecord : NSObject
@property (readonly, copy) NSString *token;
@property (readonly, copy) NSString *targetName;
@property (readonly, copy) NSString *text;
@property (readonly) NSUInteger commandTag;
@property (readonly, copy, nullable) NSString *replyToMessageIdentifier;
@property (readonly) NSTimeInterval createdAt;
@end

@interface IRCv3UnsentMessageStore : NSObject
@property (readonly) NSUInteger capacity;

- (instancetype)initWithCapacity:(NSUInteger)capacity NS_DESIGNATED_INITIALIZER;

- (nullable NSString *)storeMessageText:(NSString *)text
							 targetName:(NSString *)targetName
							 commandTag:(NSUInteger)commandTag
			   replyToMessageIdentifier:(nullable NSString *)replyToMessageIdentifier;
- (nullable IRCv3UnsentMessageRecord *)recordForToken:(nullable NSString *)token;
- (nullable IRCv3UnsentMessageRecord *)consumeRecordForToken:(nullable NSString *)token;
- (void)removeRecordsForTarget:(nullable NSString *)targetName;
- (void)resetAll;
@end

#pragma mark - IRCv3 Metadata (draft/metadata-2)

FOUNDATION_EXPORT NSString * const IRCv3MetadataKeyAvatar;		// "avatar"
FOUNDATION_EXPORT NSString * const IRCv3MetadataKeyDisplayName;	// "display-name"
FOUNDATION_EXPORT NSString * const IRCv3MetadataKeyColor;		// "color"
FOUNDATION_EXPORT NSString * const IRCv3MetadataKeyStatus;		// "status"
FOUNDATION_EXPORT NSString * const IRCv3MetadataKeyHomepage;	// "homepage"

FOUNDATION_EXPORT NSUInteger const IRCv3MetadataMaximumURLLength;
FOUNDATION_EXPORT NSUInteger const IRCv3MetadataMaximumDisplayNameLength;
FOUNDATION_EXPORT NSUInteger const IRCv3MetadataMaximumStatusLength;

/* Profile keys Textual Silicon publishes and subscribes to, in a stable order. */
FOUNDATION_EXPORT NSArray<NSString *> *IRCv3MetadataProfileKeys(void);

/* YES for an absolute https:// URL with a host and no whitespace or control characters. */
FOUNDATION_EXPORT BOOL IRCv3IsValidAvatarURLString(NSString * _Nullable urlString);

/* Normalizes #rgb / #rrggbb (case-insensitive) to lowercase #rrggbb, else nil. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3NormalizedMetadataColor(NSString * _Nullable colorString);

/* Returns a trimmed, validated value for a known profile key, or nil when invalid or empty.
 Unknown keys are accepted when they contain no control characters and fit in 300 characters. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3SanitizedMetadataValue(NSString *key, NSString * _Nullable value);

/* Keeps only profile keys with valid values. Keys are lowercased. */
FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> *IRCv3SanitizedMetadataProfile(NSDictionary * _Nullable profile);

/* Raw METADATA * SET lines needed to move from `published` to `profile`.
 A key present in `published` but missing from `profile` is cleared with "METADATA * SET <key>". */
FOUNDATION_EXPORT NSArray<NSString *> *IRCv3MetadataSetCommandLines(NSDictionary<NSString *, NSString *> * _Nullable profile,
																   NSDictionary<NSString *, NSString *> * _Nullable published);

/* "METADATA * SUB key1 key2 …" or nil when keys is empty. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3MetadataSubscribeCommandLine(NSArray<NSString *> * _Nullable keys);

@interface IRCv3MetadataCapability : NSObject
@property (readonly) BOOL beforeConnect;
@property (readonly) NSUInteger maximumSubscriptions;	// 0 = unspecified
@property (readonly) NSUInteger maximumKeys;			// 0 = unspecified
@property (readonly) NSUInteger maximumValueBytes;		// 0 = unspecified

+ (instancetype)capabilityWithValue:(nullable NSString *)value;
@end

@interface IRCv3MetadataEvent : NSObject
@property (readonly, copy) NSString *target;
@property (readonly, copy) NSString *key;				// lowercased
@property (readonly, copy) NSString *visibility;
@property (readonly, copy, nullable) NSString *value;	// nil when the key was removed

/* METADATA <target> <key> <visibility> [:<value>] */
+ (nullable instancetype)eventWithMetadataParameters:(NSArray<NSString *> *)parameters;

/* RPL_KEYVALUE (761): <client> <target> <key> <visibility> [:<value>] */
+ (nullable instancetype)eventWithKeyValueNumericParameters:(NSArray<NSString *> *)parameters;

/* RPL_KEYNOTSET (766): <client> <target> <key> :<message> */
+ (nullable instancetype)eventWithKeyNotSetNumericParameters:(NSArray<NSString *> *)parameters;
@end

#pragma mark - IRCv3 Avatars

typedef NS_ENUM(NSUInteger, IRCv3AvatarDisplayPolicy) {
	IRCv3AvatarDisplayPolicyNever = 0,
	IRCv3AvatarDisplayPolicyPrivateConversations = 1,
	IRCv3AvatarDisplayPolicyEveryone = 2
};

FOUNDATION_EXPORT NSUInteger const IRCv3AvatarMaximumByteCount;

/* The local user's own avatar is always shown; others follow the policy. */
FOUNDATION_EXPORT BOOL IRCv3ShouldDisplayAvatar(IRCv3AvatarDisplayPolicy policy, BOOL isPrivateConversation, BOOL isLocalUser);

/* Detects PNG, JPEG, GIF or WebP from magic bytes. Anything else (SVG, HTML…) returns nil. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3SniffedAvatarMIMEType(NSData * _Nullable data);

/* data:<mime>;base64,… for an acceptable avatar payload, else nil. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3AvatarDataURIForData(NSData * _Nullable data);

typedef void (^IRCv3AvatarCacheCompletionBlock)(NSString * _Nullable dataURI);

/* In-memory avatar cache. Fetches only https URLs over an ephemeral session (no cookies,
 no credentials), refuses non-https redirects, payloads over IRCv3AvatarMaximumByteCount
 and anything that is not a sniffed raster image. Completion runs on the main queue. */
@interface IRCv3AvatarCache : NSObject
@property (readonly) NSUInteger count;
@property (readonly) NSUInteger byteCount;

+ (instancetype)sharedCache;

- (nullable NSString *)cachedDataURIForURLString:(nullable NSString *)urlString;
- (void)fetchDataURIForURLString:(NSString *)urlString completion:(IRCv3AvatarCacheCompletionBlock)completion;
- (void)removeAll;
@end

#pragma mark - IRCv3 Message Redaction (draft/message-redaction)

@interface IRCv3RedactEvent : NSObject
@property (readonly, copy) NSString *target;
@property (readonly, copy) NSString *messageIdentifier;
@property (readonly, copy, nullable) NSString *reason;

/* REDACT <target> <msgid> [:<reason>] */
+ (nullable instancetype)eventWithParameters:(NSArray<NSString *> *)parameters;
@end

/* "REDACT <target> <msgid>[ :<reason>]" or nil for invalid input. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3RedactCommandLine(NSString *target,
															  NSString *messageIdentifier,
															  NSString * _Nullable reason);

/* What to tell the user when the server refuses a REDACT ("FAIL REDACT <code>"),
 instead of the raw reply. Unknown codes fall back to the server's own text. */
FOUNDATION_EXPORT NSString *IRCv3RedactFailureDescription(NSString *code, NSString * _Nullable serverDescription);

/* "Message deleted by bob" when the redactor is the author (or unknown author),
 "Message removed by ana" otherwise, plus ". Reason: …" when a reason is present. */
FOUNDATION_EXPORT NSString *IRCv3RedactionPlaceholderText(NSString * _Nullable redactedBy,
														  NSString * _Nullable originalSender,
														  NSString * _Nullable reason);

FOUNDATION_EXPORT NSUInteger const IRCv3RedactionTrackerDefaultCapacityPerTarget;

@interface IRCv3RedactionTracker : NSObject
- (instancetype)initWithCapacityPerTarget:(NSUInteger)capacity NS_DESIGNATED_INITIALIZER;

/* Returns NO when the message was already recorded as redacted. */
- (BOOL)recordRedactionOfMessageIdentifier:(NSString *)messageIdentifier
								  inTarget:(NSString *)targetName
								redactedBy:(nullable NSString *)redactedBy
									reason:(nullable NSString *)reason;
- (BOOL)hasRedactionForMessageIdentifier:(NSString *)messageIdentifier inTarget:(NSString *)targetName;

/* Oldest first. Each entry has "msgid" and, when known, "by" and "reason". */
- (NSArray<NSDictionary<NSString *, NSString *> *> *)redactionsInTarget:(NSString *)targetName;
- (void)renameTarget:(NSString *)oldTargetName to:(NSString *)newTargetName;
- (void)clearTarget:(NSString *)targetName;
- (void)resetAll;
@end

#pragma mark - IRCv3 Channel Rename (draft/channel-rename)

@interface IRCv3RenameEvent : NSObject
@property (readonly, copy) NSString *oldChannelName;
@property (readonly, copy) NSString *channelName;
@property (readonly, copy, nullable) NSString *reason;

/* RENAME <old> <new> [:<reason>] */
+ (nullable instancetype)eventWithParameters:(NSArray<NSString *> *)parameters;
@end

#pragma mark - IRCv3 Account Registration (draft/account-registration)

@interface IRCv3AccountRegistrationCapability : NSObject
@property (readonly) BOOL beforeConnect;
@property (readonly) BOOL emailRequired;
@property (readonly) BOOL customAccountName;

+ (instancetype)capabilityWithValue:(nullable NSString *)value;
@end

typedef NS_ENUM(NSUInteger, IRCv3AccountRegistrationReplyKind) {
	IRCv3AccountRegistrationReplyKindUnknown = 0,
	IRCv3AccountRegistrationReplyKindRegistered,
	IRCv3AccountRegistrationReplyKindVerificationRequired,
	IRCv3AccountRegistrationReplyKindVerified
};

@interface IRCv3AccountRegistrationReply : NSObject
@property (readonly) IRCv3AccountRegistrationReplyKind kind;
@property (readonly, copy) NSString *accountName;
@property (readonly, copy, nullable) NSString *message;

/* REGISTER SUCCESS|VERIFICATION_REQUIRED <account> :<message>, VERIFY SUCCESS <account> :<message> */
+ (nullable instancetype)replyWithCommand:(NSString *)command parameters:(NSArray<NSString *> *)parameters;
@end

/* "REGISTER <account> <email|*> :<password>" or nil for invalid input. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3RegisterCommandLine(NSString *accountName,
																NSString * _Nullable email,
																NSString *password);

/* "VERIFY <account> <code>" or nil for invalid input. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3VerifyCommandLine(NSString *accountName, NSString *code);

#pragma mark - IRCv3 Channel Context (+draft/channel-context)

FOUNDATION_EXPORT NSString * const IRCv3ChannelContextTagName;

/* Channel named by +draft/channel-context when it starts with one of channelPrefixes
 (defaults to "#" and "&"), else nil. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3ChannelContextFromTags(NSDictionary<NSString *, NSString *> * _Nullable tags,
																   NSArray<NSString *> * _Nullable channelPrefixes);

#pragma mark - Membership event visibility (join, part, quit, nick)

typedef NS_ENUM(NSUInteger, IRCMembershipEventVisibility) {
	IRCMembershipEventVisibilityAll = 0,
	IRCMembershipEventVisibilityActivePeople = 1,
	IRCMembershipEventVisibilityNone = 2
};

FOUNDATION_EXPORT NSTimeInterval const IRCMembershipEventDefaultActivityWindow; // 1 hour

/* lastSpokeAt is 0 when the person has not spoken in this channel. People we have an open
 private conversation with are always shown unless visibility is None. */
FOUNDATION_EXPORT BOOL IRCShouldShowMembershipEvent(IRCMembershipEventVisibility visibility,
													 NSTimeInterval lastSpokeAt,
													 NSTimeInterval now,
													 NSTimeInterval activityWindow,
													 BOOL hasOpenPrivateConversation);

FOUNDATION_EXPORT NSUInteger const IRCSpeakerActivityTrackerDefaultCapacityPerTarget;

/* When each person last spoke in each channel. Case-insensitive, bounded per channel. */
@interface IRCSpeakerActivityTracker : NSObject
- (instancetype)initWithCapacityPerTarget:(NSUInteger)capacity NS_DESIGNATED_INITIALIZER;

- (void)recordActivityForNickname:(NSString *)nickname inTarget:(NSString *)targetName atTime:(NSTimeInterval)time;
- (NSTimeInterval)lastActivityForNickname:(NSString *)nickname inTarget:(NSString *)targetName; // 0 when unknown
- (void)renameNickname:(NSString *)oldNickname to:(NSString *)newNickname;
- (void)renameTarget:(NSString *)oldTargetName to:(NSString *)newTargetName;
- (void)clearTarget:(NSString *)targetName;
- (void)resetAll;
@end

#pragma mark - Connection indicator (server list)

typedef NS_ENUM(NSUInteger, IRCConnectionIndicatorState) {
	IRCConnectionIndicatorStateDisconnected = 0,
	IRCConnectionIndicatorStateConnecting,
	IRCConnectionIndicatorStateConnected,
	IRCConnectionIndicatorStateReconnecting,
	IRCConnectionIndicatorStateFailed
};

/* Logged in wins over connecting, which wins over a pending reconnect, which wins over a
 reconnect stopped by a fatal error (login rejected, ban); otherwise disconnected. */
FOUNDATION_EXPORT IRCConnectionIndicatorState IRCConnectionIndicatorStateMake(BOOL isLoggedIn,
																			   BOOL isConnectingOrConnected,
																			   BOOL isReconnecting,
																			   BOOL stoppedByFatalError);

/* SF Symbol per state; each state has a different shape, not only a different color. */
FOUNDATION_EXPORT NSString *IRCConnectionIndicatorSymbolName(IRCConnectionIndicatorState state);

/* "Connected · TLS", "Connected · Not encrypted", "Connecting…", "Reconnecting…",
 "Not reconnecting: <reason>" or "Disconnected". TLS is only described while connected. */
FOUNDATION_EXPORT NSString *IRCConnectionIndicatorDescription(IRCConnectionIndicatorState state,
															  BOOL isSecured,
															  NSString * _Nullable failureReason);

#pragma mark - Mentions (all servers)

FOUNDATION_EXPORT NSNotificationName const IRCMentionStoreDidChangeNotification;
FOUNDATION_EXPORT NSUInteger const IRCMentionStoreDefaultCapacity; // 500

@interface IRCMentionRecord : NSObject
@property (readonly, copy) NSString *identifier;
@property (readonly, copy) NSString *clientIdentifier;
@property (readonly, copy) NSString *serverLabel;
@property (readonly, copy) NSString *targetName;
@property (readonly) BOOL isPrivateConversation;
@property (readonly, copy) NSString *senderNickname;
@property (readonly, copy) NSString *text;
@property (readonly, copy) NSDate *date;
@property (readonly) BOOL isRead;
@end

/* Highlights and private messages from every server, newest first, bounded. Posts
 IRCMentionStoreDidChangeNotification (object: the store) on the calling thread. */
@interface IRCMentionStore : NSObject
@property (readonly) NSUInteger unreadCount;

+ (instancetype)sharedStore;

- (instancetype)initWithCapacity:(NSUInteger)capacity NS_DESIGNATED_INITIALIZER;

- (nullable IRCMentionRecord *)recordMentionFromSender:(NSString *)senderNickname
									  clientIdentifier:(NSString *)clientIdentifier
										   serverLabel:(NSString *)serverLabel
											targetName:(NSString *)targetName
								 isPrivateConversation:(BOOL)isPrivateConversation
												  text:(NSString *)text
												  date:(NSDate *)date;

/* Case-insensitive filter on server, conversation, sender and text. */
- (NSArray<IRCMentionRecord *> *)mentionsMatchingFilter:(nullable NSString *)filter unreadOnly:(BOOL)unreadOnly;

- (void)markReadForClientIdentifier:(NSString *)clientIdentifier targetName:(NSString *)targetName;
- (void)markAllRead;
- (void)removeAll;
@end

#pragma mark - IRCv3 Pre-Away (draft/pre-away)

/* Away message to restore after a reconnect, or nil when nothing should be restored. */
FOUNDATION_EXPORT NSString * _Nullable IRCv3AwayMessageToRestoreOnReconnect(BOOL stayAwayEnabled,
																			BOOL wasAway,
																			NSString * _Nullable lastAwayMessage);

/* Computes the away comment to carry across a disconnect. Preserves pendingAwayComment when a
 reconnect attempt fails before registration completed (wasLoggedIn == NO). */
FOUNDATION_EXPORT NSString * _Nullable IRCv3NextAwayCommentToRestoreOnDisconnect(BOOL stayAwayEnabled,
																				   BOOL wasLoggedIn,
																				   BOOL wasAway,
																				   NSString * _Nullable lastAwayMessage,
																				   NSString * _Nullable pendingAwayComment);

NS_ASSUME_NONNULL_END
