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

/* FiSH: Blowfish encryption of IRC message text, as used by mIRC FiSH,
 HexChat, irssi, WeeChat and others. Written from the published format:

 - ECB: "+OK " followed by FiSH base64, 12 characters for each 8-byte block.
   Each block is read as two big-endian 32-bit halves (left, right); the right
   half is written first, then the left, 6 characters each, lowest 6 bits first,
   with the alphabet "./0-9a-zA-Z".
 - CBC (mIRC FiSH 10): "+OK *" followed by standard base64 of one random 8-byte
   block and the message, encrypted together in CBC mode with a zero IV; the
   first decrypted block is discarded.
 - The message is padded with zero bytes to a multiple of 8. "mcps " is also
   accepted as a prefix when decrypting.

 FiSH is compatibility encryption: Blowfish has a 64-bit block, nothing protects
 the integrity of messages, and keys are shared out of band. */

typedef NS_ENUM(NSUInteger, IRCFishMode) {
	IRCFishModeECB = 0,
	IRCFishModeCBC = 1,
};

/* Keys longer than this (in UTF-8 bytes) are cut to it, as Blowfish allows. */
FOUNDATION_EXPORT NSUInteger const IRCFishMaximumKeyLength;

@interface IRCFishCipher : NSObject

/* YES if the text starts with "+OK " or "mcps ". */
+ (BOOL)isEncryptedText:(NSString *)text;

/* The mode a received payload uses ("+OK *" is CBC). */
+ (IRCFishMode)modeOfEncryptedText:(NSString *)text;

/* Encrypts the UTF-8 bytes of message. nil if the key is empty or the message
 contains a line break. */
+ (nullable NSString *)encryptMessage:(NSString *)message key:(NSString *)key mode:(IRCFishMode)mode;

/* Decrypts a "+OK " or "mcps " payload. nil if it is not one, it is malformed,
 or the result does not look like text (the usual sign of a wrong key: FiSH has
 no other way to tell). Line breaks and zero bytes are removed. Text that is not
 valid UTF-8 but is printable ISO Latin 1 is read as such. wasTruncated is set
 when an ECB payload was cut by the server (its length is not a multiple of 12). */
+ (nullable NSString *)decryptText:(NSString *)text key:(NSString *)key wasTruncated:(nullable BOOL *)wasTruncated;

/* Splits message into as few pieces as possible so that each encrypted piece
 is at most maximumEncryptedLength characters, cutting only between UTF-8
 characters, and returns the encrypted pieces. nil if one cannot fit. */
+ (nullable NSArray<NSString *> *)encryptMessage:(NSString *)message
											  key:(NSString *)key
											 mode:(IRCFishMode)mode
						   maximumEncryptedLength:(NSUInteger)maximumEncryptedLength;

/* Length of the encrypted text for a message of this many UTF-8 bytes. */
+ (NSUInteger)encryptedLengthForMessageLength:(NSUInteger)messageLength mode:(IRCFishMode)mode;

@end

NS_ASSUME_NONNULL_END
