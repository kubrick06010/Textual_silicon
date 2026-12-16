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


#import <CocoaExtensions/XRKeychain.h>

#import "IRCFishKeyStore.h"

NS_ASSUME_NONNULL_BEGIN

NSNotificationName const IRCFishKeyStoreDidChangeNotification = @"IRCFishKeyStoreDidChangeNotification";

static NSString * const IRCFishKeychainItemName = @"Textual (FiSH Encryption Key)";
static NSString * const IRCFishKeychainItemKind = @"application password";

@interface IRCFishKeyEntry ()
@property (nonatomic, copy, readwrite) NSString *key;
@property (nonatomic, assign, readwrite) IRCFishMode mode;
@property (nonatomic, assign, readwrite) BOOL storedInKeychain;
@end

@implementation IRCFishKeyEntry
@end

@interface IRCFishKeyStore ()
@property (nonatomic, assign) BOOL usesKeychain;
@property (nonatomic, strong) NSMutableDictionary<NSString *, IRCFishKeyEntry *> *entries;
@property (nonatomic, strong) NSMutableSet<NSString *> *lookedUpInKeychain;
@end

@implementation IRCFishKeyStore

+ (IRCFishKeyStore *)sharedStore
{
	static IRCFishKeyStore *sharedStore = nil;

	static dispatch_once_t onceToken;

	dispatch_once(&onceToken, ^{
		sharedStore = [[IRCFishKeyStore alloc] initUsingKeychain:YES];
	});

	return sharedStore;
}

+ (instancetype)sessionOnlyStore
{
	return [[self alloc] initUsingKeychain:NO];
}

- (instancetype)initUsingKeychain:(BOOL)usesKeychain
{
	if ((self = [super init])) {
		self.usesKeychain = usesKeychain;
		self.entries = [NSMutableDictionary dictionary];
		self.lookedUpInKeychain = [NSMutableSet set];
	}

	return self;
}

+ (NSString *)entryIdentifierForClientIdentifier:(NSString *)clientIdentifier target:(NSString *)target
{
	return [NSString stringWithFormat:@"textual.fish.%@.%@", clientIdentifier, target.lowercaseString];
}

+ (NSString *)keyFromText:(NSString *)text mode:(IRCFishMode *)mode defaultMode:(IRCFishMode)defaultMode
{
	NSString *lowercaseText = text.lowercaseString;

	if ([lowercaseText hasPrefix:@"cbc:"]) {
		*mode = IRCFishModeCBC;

		return [text substringFromIndex:4];
	} else if ([lowercaseText hasPrefix:@"ecb:"]) {
		*mode = IRCFishModeECB;

		return [text substringFromIndex:4];
	}

	*mode = defaultMode;

	return text;
}

+ (NSString *)storedTextForKey:(NSString *)key mode:(IRCFishMode)mode
{
	return [((mode == IRCFishModeCBC) ? @"cbc:" : @"ecb:") stringByAppendingString:key];
}

- (nullable IRCFishKeyEntry *)entryForClientIdentifier:(NSString *)clientIdentifier target:(NSString *)target
{
	NSParameterAssert(clientIdentifier != nil);
	NSParameterAssert(target != nil);

	NSString *identifier = [self.class entryIdentifierForClientIdentifier:clientIdentifier target:target];

	@synchronized (self) {
		IRCFishKeyEntry *entry = self.entries[identifier];

		if (entry != nil || self.usesKeychain == NO || [self.lookedUpInKeychain containsObject:identifier]) {
			return entry;
		}

		/* Look in the Keychain once per conversation and session. */
		[self.lookedUpInKeychain addObject:identifier];

		NSString *storedText = [XRKeychain getPasswordFromKeychainItem:IRCFishKeychainItemName
														  withItemKind:IRCFishKeychainItemKind
														   forUsername:nil
														   serviceName:identifier];

		if (storedText.length == 0) {
			return nil;
		}

		IRCFishMode mode = IRCFishModeECB;

		NSString *key = [self.class keyFromText:storedText mode:&mode defaultMode:IRCFishModeECB];

		if (key.length == 0) {
			return nil;
		}

		entry = [IRCFishKeyEntry new];
		entry.key = key;
		entry.mode = mode;
		entry.storedInKeychain = YES;

		self.entries[identifier] = entry;

		return entry;
	}
}

- (BOOL)setKey:(NSString *)key
		  mode:(IRCFishMode)mode
storeInKeychain:(BOOL)storeInKeychain
forClientIdentifier:(NSString *)clientIdentifier
		target:(NSString *)target
{
	NSParameterAssert(key != nil);
	NSParameterAssert(clientIdentifier != nil);
	NSParameterAssert(target != nil);

	if (key.length == 0 || [key rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]].location != NSNotFound) {
		return NO;
	}

	NSString *identifier = [self.class entryIdentifierForClientIdentifier:clientIdentifier target:target];

	IRCFishKeyEntry *entry = [IRCFishKeyEntry new];

	entry.key = key;
	entry.mode = mode;
	entry.storedInKeychain = (storeInKeychain && self.usesKeychain);

	@synchronized (self) {
		self.entries[identifier] = entry;

		[self.lookedUpInKeychain addObject:identifier];

		if (self.usesKeychain) {
			if (entry.storedInKeychain) {
				[XRKeychain modifyOrAddKeychainItem:IRCFishKeychainItemName
									   withItemKind:IRCFishKeychainItemKind
										forUsername:nil
									withNewPassword:[self.class storedTextForKey:key mode:mode]
										serviceName:identifier];
			} else {
				[XRKeychain deleteKeychainItem:IRCFishKeychainItemName
								  withItemKind:IRCFishKeychainItemKind
								   forUsername:nil
								   serviceName:identifier];
			}
		}
	}

	[self postChangeForClientIdentifier:clientIdentifier target:target];

	return YES;
}

- (void)removeKeyForClientIdentifier:(NSString *)clientIdentifier target:(NSString *)target
{
	NSParameterAssert(clientIdentifier != nil);
	NSParameterAssert(target != nil);

	NSString *identifier = [self.class entryIdentifierForClientIdentifier:clientIdentifier target:target];

	@synchronized (self) {
		[self.entries removeObjectForKey:identifier];

		[self.lookedUpInKeychain addObject:identifier];

		if (self.usesKeychain) {
			[XRKeychain deleteKeychainItem:IRCFishKeychainItemName
							  withItemKind:IRCFishKeychainItemKind
							   forUsername:nil
							   serviceName:identifier];
		}
	}

	[self postChangeForClientIdentifier:clientIdentifier target:target];
}

- (void)moveKeyForClientIdentifier:(NSString *)clientIdentifier fromTarget:(NSString *)oldTarget toTarget:(NSString *)newTarget
{
	IRCFishKeyEntry *entry = [self entryForClientIdentifier:clientIdentifier target:oldTarget];

	if (entry == nil || [oldTarget.lowercaseString isEqualToString:newTarget.lowercaseString]) {
		return;
	}

	[self setKey:entry.key mode:entry.mode storeInKeychain:entry.storedInKeychain forClientIdentifier:clientIdentifier target:newTarget];

	[self removeKeyForClientIdentifier:clientIdentifier target:oldTarget];
}

- (void)postChangeForClientIdentifier:(NSString *)clientIdentifier target:(NSString *)target
{
	NSDictionary *userInfo = @{@"clientIdentifier" : clientIdentifier, @"target" : target};

	void (^post)(void) = ^{
		[[NSNotificationCenter defaultCenter] postNotificationName:IRCFishKeyStoreDidChangeNotification object:self userInfo:userInfo];
	};

	if ([NSThread isMainThread]) {
		post();
	} else {
		dispatch_async(dispatch_get_main_queue(), post);
	}
}

@end

NS_ASSUME_NONNULL_END
