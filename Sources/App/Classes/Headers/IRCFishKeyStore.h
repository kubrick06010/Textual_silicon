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


#import "IRCFishCipher.h"

NS_ASSUME_NONNULL_BEGIN

/* Posted when a FiSH key is set or removed. userInfo: clientIdentifier, target. */
FOUNDATION_EXPORT NSNotificationName const IRCFishKeyStoreDidChangeNotification;

@interface IRCFishKeyEntry : NSObject
@property (readonly, copy) NSString *key;
@property (readonly) IRCFishMode mode;
@property (readonly) BOOL storedInKeychain;
@end

/* FiSH keys by server (client identifier) and conversation (channel or nickname,
 compared without regard to case). Keys can be kept in the Keychain or only for
 the session. In the Keychain the secret is written as "cbc:<key>" or "ecb:<key>",
 the convention FiSH 10 uses. */
@interface IRCFishKeyStore : NSObject
@property (class, readonly) IRCFishKeyStore *sharedStore;

/* A store that never touches the Keychain (for tests). */
+ (instancetype)sessionOnlyStore;

- (nullable IRCFishKeyEntry *)entryForClientIdentifier:(NSString *)clientIdentifier target:(NSString *)target;

/* NO if the key is empty or has a line break. */
- (BOOL)setKey:(NSString *)key
		  mode:(IRCFishMode)mode
storeInKeychain:(BOOL)storeInKeychain
forClientIdentifier:(NSString *)clientIdentifier
		target:(NSString *)target;

- (void)removeKeyForClientIdentifier:(NSString *)clientIdentifier target:(NSString *)target;

/* Moves a key when a nickname or channel name changes. */
- (void)moveKeyForClientIdentifier:(NSString *)clientIdentifier fromTarget:(NSString *)oldTarget toTarget:(NSString *)newTarget;

/* "cbc:abc" → CBC, "abc"; "ecb:abc" → ECB, "abc"; no prefix → defaultMode. */
+ (NSString *)keyFromText:(NSString *)text mode:(IRCFishMode *)mode defaultMode:(IRCFishMode)defaultMode;
@end

NS_ASSUME_NONNULL_END
