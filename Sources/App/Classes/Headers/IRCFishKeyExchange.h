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

/* DH1080: the FiSH key exchange. Diffie-Hellman over a published 1080-bit safe
 prime with generator 2. Written from the published protocol:

 - One side sends a NOTICE "DH1080_INIT <public key>", the other answers
   "DH1080_FINISH <public key>". " CBC" after the key asks for CBC mode.
 - Public keys are the big-endian bytes of g^x mod p in "DH1080 base64":
   standard base64 without "=" padding, with an "A" appended when the
   encoding needed no padding.
 - Both sides take the SHA-256 of the shared secret's big-endian bytes and
   encode it the same way; that text is the FiSH key.

 Nothing authenticates the exchange: whoever can change messages between the
 two people (such as a server operator) can read the conversation. */

typedef NS_ENUM(NSUInteger, IRCFishKeyExchangeMessageType) {
	IRCFishKeyExchangeMessageTypeNone = 0,
	IRCFishKeyExchangeMessageTypeInit,
	IRCFishKeyExchangeMessageTypeFinish,
};

@interface IRCFishKeyExchangeMessage : NSObject
@property (readonly) IRCFishKeyExchangeMessageType type;
@property (readonly, copy) NSString *publicKey;
@property (readonly) BOOL prefersCBC;

/* nil unless text is a DH1080_INIT or DH1080_FINISH message with a public key. */
+ (nullable instancetype)messageWithText:(NSString *)text;

+ (NSString *)textForType:(IRCFishKeyExchangeMessageType)type publicKey:(NSString *)publicKey prefersCBC:(BOOL)prefersCBC;
@end

@interface IRCFishKeyExchange : NSObject
/* Creates a new private key and its public key. nil if no random bytes. */
- (nullable instancetype)init;

/* A fixed private key (big-endian bytes, at most 135). For tests. */
- (nullable instancetype)initWithPrivateKey:(NSData *)privateKey;

@property (readonly, copy) NSString *publicKey;

/* The FiSH key both sides arrive at, or nil if the other public key is not
 valid (not encoded properly, or not strictly between 1 and p - 1). */
- (nullable NSString *)sharedKeyWithPublicKey:(NSString *)otherPublicKey;

/* DH1080 base64, exposed for tests. */
+ (NSString *)encodeData:(NSData *)data;
+ (nullable NSData *)decodeString:(NSString *)string;
@end

NS_ASSUME_NONNULL_END
