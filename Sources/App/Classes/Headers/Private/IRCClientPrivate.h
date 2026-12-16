/* *********************************************************************
 *                  _____         _               _
 *                 |_   _|____  _| |_ _   _  __ _| |
 *                   | |/ _ \ \/ / __| | | |/ _` | |
 *                   | |  __/>  <| |_| |_| | (_| | |
 *                   |_|\___/_/\_\\__|\__,_|\__,_|_|
 *
 * Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
 *       Please see Acknowledgements.pdf for additional information.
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
 *  * Neither the name of Textual, "Codeux Software, LLC", nor the
 *    names of its contributors may be used to endorse or promote products
 *    derived from this software without specific prior written permission.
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

#import "TLONotificationController.h"
#import "IRCClient.h"
#import "IRCv3Core.h"

#import "IRCFishKeyStore.h"

NS_ASSUME_NONNULL_BEGIN

@class TLOSpokenNotification;
@class IRCAddressBookUserTrackingContainer, IRCTimedCommand, IRCUserMutable;

enum : NSUInteger {
	ClientIRCv3SupportedCapabilitySASLGeneric			= 1UL << 22,
	ClientIRCv3SupportedCapabilitySASLPlainText			= 1UL << 23, // YES if SASL=plain CAP is supported
	ClientIRCv3SupportedCapabilitySASLExternal			= 1UL << 24, // YES if SASL=external CAP is supported
	ClientIRCv3SupportedCapabilityZNCServerTime			= 1UL << 25, // YES if the ZNC vendor specific CAP supported
	ClientIRCv3SupportedCapabilityZNCServerTimeISO		= 1UL << 26, // YES if the ZNC vendor specific CAP supported
	ClientIRCv3SupportedCapabilityZNCPlaybackModule		= 1UL << 27, // YES if the ZNC vendor specific CAP supported
	ClientIRCv3SupportedCapabilityPlanioPlayback		= 1UL << 28, // YES if the plan.io vendor specific CAP supported.
	ClientIRCv3SupportedCapabilitySASLScramSHA256		= 1UL << 36  // YES if SASL=SCRAM-SHA-256 CAP is supported
};

@interface IRCClient ()
@property (nonatomic, copy, nullable) dispatch_block_t disconnectCallback;
@property (nonatomic, assign, readwrite) IRCClientConnectMode connectType;
@property (nonatomic, assign, readwrite) IRCClientDisconnectMode disconnectType;
@property (nonatomic, copy, nullable, readwrite) NSString *lastConnectionErrorSummary;
@property (nonatomic, assign) BOOL sidebarItemIsExpanded;
@property (nonatomic, copy, readwrite) NSArray<IRCChannel *> *channelList;
@property (nonatomic, weak, readwrite) IRCChannel *lastSelectedChannel;

- (instancetype)initWithConfig:(IRCClientConfig *)config NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithConfigDictionary:(NSDictionary<NSString *, id> *)dic;

- (void)updateConfig:(IRCClientConfig *)config;
- (void)updateConfig:(IRCClientConfig *)config updateSelection:(BOOL)updateSelection;

- (NSDictionary<NSString *, id> *)configurationDictionary;

- (void)addChannel:(IRCChannel *)channel;
- (void)addChannel:(IRCChannel *)channel atPosition:(NSUInteger)position;

- (void)removeChannel:(IRCChannel *)channel; // This only removes the channel from channel array. Use world controller to properly destroy a channel.

- (NSUInteger)indexOfChannel:(IRCChannel *)channel;

- (void)selectFirstChannelInChannelList;

- (void)reloadServerListItems;

/* FiSH encryption (see IRCFishCipher.h). Keys are per server and conversation. */
- (nullable IRCFishKeyEntry *)fishKeyEntryForChannel:(IRCChannel *)channel;
- (BOOL)setFishKey:(NSString *)key mode:(IRCFishMode)mode storeInKeychain:(BOOL)storeInKeychain forChannel:(IRCChannel *)channel;
- (void)removeFishKeyForChannel:(IRCChannel *)channel;
- (BOOL)startFishKeyExchangeWithNickname:(NSString *)nickname; // DH1080; private conversations only

- (void)updateStoredChannelList;

- (void)cacheHighlightInChannel:(IRCChannel *)channel withLogLine:(TVCLogLine *)logLine;

- (void)inputText:(id)string destination:(IRCTreeItem *)destination;

- (void)inputText:(id)string asCommand:(IRCRemoteCommand)command;
- (void)inputText:(id)string asCommand:(IRCRemoteCommand)command destination:(IRCTreeItem *)destination;

- (void)enableCapability:(ClientIRCv3SupportedCapability)capability;
- (void)disableCapability:(ClientIRCv3SupportedCapability)capability;

- (void)noteReachabilityChanged:(BOOL)reachable;

- (void)autoConnectWithDelay:(NSUInteger)delay afterWakeUp:(BOOL)afterWakeUp;
- (BOOL)hasPendingReconnectAfterWake;
- (void)resumePendingReconnectAfterWakeWithDelay:(NSTimeInterval)delay;

- (void)postEventToViewController:(NSString *)eventToken;
- (void)postEventToViewController:(NSString *)eventToken forChannel:(IRCChannel *)channel;

- (void)sendFile:(NSString *)nickname port:(uint16_t)port filename:(NSString *)filename filesize:(uint64_t)totalFilesize token:(nullable NSString *)transferToken;
- (void)sendFileResume:(NSString *)nickname port:(uint16_t)port filename:(NSString *)filename filesize:(uint64_t)totalFilesize token:(nullable NSString *)transferToken;
- (void)sendFileResumeAccept:(NSString *)nickname port:(uint16_t)port filename:(NSString *)filename filesize:(uint64_t)totalFilesize token:(nullable NSString *)transferToken;

- (void)notifyFileTransfer:(TXNotificationType)type nickname:(NSString *)nickname filename:(NSString *)filename filesize:(uint64_t)totalFilesize requestIdentifier:(NSString *)identifier;

- (IRCAddressBookUserTrackingContainer *)trackedUsers;

- (IRCUserMutable *)mutableCopyOfUserWithNickname:(NSString *)nickname;

- (void)modifyUser:(IRCUser *)user withBlock:(void (NS_NOESCAPE ^)(IRCUserMutable *userMutable))block;
- (void)modifyUserUserWithNickname:(NSString *)nickname withBlock:(void (NS_NOESCAPE ^)(IRCUserMutable *userMutable))block;

- (void)reopenLogFileIfNeeded;
- (void)closeLogFile;

- (nullable IRCChannel *)findChannelOrCreate:(NSString *)withName isUtility:(BOOL)isUtility;

- (nullable NSString *)formatNotificationToSpeak:(TLOSpokenNotification *)notification;

- (id)queuedBatchMessageWithToken:(NSString *)batchToken;

- (void)print:(NSString *)messageBody by:(nullable NSString *)nickname inChannel:(nullable IRCChannel *)channel asType:(TVCLogLineType)lineType command:(NSString *)command escapeMessage:(BOOL)escapeMessage;

- (void)onTimedCommand:(IRCTimedCommand *)timedCommand;

- (void)logFileRecordSessionChanged:(BOOL)toNewSession inChannel:(nullable IRCChannel *)channel;

/* Manual, developer-facing notification smoke test. */
- (void)runNotificationDiagnostic;

/* IRCv3 labeled-response sending helpers.
 * Returns the generated @label value if sent with labeled-response enabled,
 * or nil if disconnected or labeled-response is not negotiated. */
- (nullable NSString *)sendLineWithLabel:(NSString *)line
								 timeout:(NSTimeInterval)timeout
							  completion:(nullable IRCv3LabeledResponseHandler)completion;

- (nullable NSString *)sendCommandWithLabel:(NSString *)command
								  arguments:(nullable NSArray<NSString *> *)arguments
									timeout:(NSTimeInterval)timeout
								 completion:(nullable IRCv3LabeledResponseHandler)completion;

/* IRCv3 chathistory & read-marker helpers */
- (BOOL)requestChatHistory:(IRCv3ChatHistoryRequest *)request
				completion:(nullable IRCv3LabeledResponseHandler)completion;

- (BOOL)requestChatHistoryLatestForTarget:(NSString *)target
								sinceDate:(nullable NSDate *)sinceDate
									limit:(NSUInteger)limit
							   completion:(nullable IRCv3LabeledResponseHandler)completion;

- (BOOL)requestChatHistoryBeforeForTarget:(NSString *)target
					   referenceMessageId:(nullable NSString *)messageIdentifier
							referenceDate:(nullable NSDate *)date
									limit:(NSUInteger)limit
							   completion:(nullable IRCv3LabeledResponseHandler)completion;

/* Channel › Load Earlier Messages: CHATHISTORY BEFORE the oldest line in the
 view, inserted above it. NO if chathistory is not available, the conversation
 is not a channel or private conversation, or a request is already running. */
- (BOOL)canLoadEarlierMessagesInChannel:(IRCChannel *)channel;
- (BOOL)loadEarlierMessagesInChannel:(IRCChannel *)channel;

- (void)queryReadMarkerForTarget:(NSString *)target;
- (void)markChannelAsRead:(IRCChannel *)channel;

/* IRCv3 replies (+reply) & reactions (+draft/react) helpers */
- (BOOL)supportsIRCv3RepliesAndReactionsForChannel:(nullable IRCChannel *)channel;

- (nullable IRCv3ReplyDraft *)pendingReplyDraftForChannel:(IRCChannel *)channel;
- (void)setPendingReplyDraft:(nullable IRCv3ReplyDraft *)draft forChannel:(IRCChannel *)channel;
- (void)clearPendingReplyDraftForChannel:(IRCChannel *)channel;

- (void)sendText:(NSAttributedString *)string
	   asCommand:(IRCRemoteCommand)command
	   toChannel:(IRCChannel *)channel
  withEncryption:(BOOL)encryptText
replyToMessageIdentifier:(nullable NSString *)replyToMessageIdentifier;

- (BOOL)sendReaction:(NSString *)reactionValue
 toMessageIdentifier:(NSString *)messageIdentifier
		   inChannel:(IRCChannel *)channel;

- (NSArray<NSDictionary<NSString *, id> *> *)serializedReactionsForMessageIdentifier:(NSString *)messageIdentifier
																		  inChannel:(IRCChannel *)channel;
- (NSArray<NSString *> *)trackedReactionMessageIdentifiersInChannel:(IRCChannel *)channel;

/* Offline unsent message resend helper */
- (void)resendUnsentMessageWithToken:(NSString *)token inChannel:(IRCChannel *)channel;

/* IRCv3 draft/message-redaction */
- (BOOL)supportsIRCv3MessageRedactionForChannel:(nullable IRCChannel *)channel;
- (BOOL)redactMessageIdentifier:(NSString *)messageIdentifier
					  inChannel:(IRCChannel *)channel
						 reason:(nullable NSString *)reason;

/* IRCv3 draft/metadata-2 presentation: pushes display names, colors and
 avatars (subject to TPCPreferences privacy settings) into a channel view. */
- (void)syncIRCv3ProfilesForChannel:(IRCChannel *)channel;

/* Sanitized draft/metadata-2 profile for a nickname. For the local user this is
 the saved Profile (empty when publishing is off). */
- (NSDictionary<NSString *, NSString *> *)ircv3ProfileMetadataForNickname:(NSString *)nickname;
- (BOOL)ircv3NicknameIsLocalUser:(NSString *)nickname;
- (void)syncIRCv3RedactionsForChannel:(IRCChannel *)channel;

/* Automatic reconnection stopped after a fatal error (login rejected, ban) until a manual connect. */
@property (readonly) BOOL reconnectStoppedByFatalError;
@property (readonly, copy, nullable) NSString *reconnectStoppedReason;

/* IRCv3 draft/account-registration */
@property (readonly) BOOL supportsIRCv3AccountRegistration;
- (void)presentIRCv3AccountRegistrationPrompt;
@end

NS_ASSUME_NONNULL_END
