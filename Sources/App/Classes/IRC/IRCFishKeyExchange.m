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


#import "IRCFishKeyExchange.h"

#import <CommonCrypto/CommonDigest.h>
#import <Security/SecRandom.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark - Arithmetic modulo the DH1080 prime

/* Numbers are 34 little-endian 32-bit limbs (1088 bits); the prime has 1080. */
#define IRCFishLimbs 34
#define IRCFishPrimeBytes 135

typedef struct {
	uint32_t limb[IRCFishLimbs];
} IRCFishNumber;

/* The published DH1080 prime (a 1080-bit safe prime), big-endian hexadecimal. */
static NSString * const IRCFishPrimeHex =
	@"FBE1022E23D213E8ACFA9AE8B9DFADA3EA6B7AC7A7B7E95AB5EB2DF858921FEADE95E6AC7BE7DE6ADBAB8A783E7AF7A7FA6A2B7BEB1E72EAE2B72F9FA2BFB2A2EFBEFAC868BADB3E828FA8BADFADA3E4CC1BE7E8AFE85E9698A783EB68FA07A77AB6AD7BEB618ACF9CA2897EB28A6189EFA07AB99A8A7FA9AE299EFA7BA66DEAFEFBEFBF0B7D8B";

static BOOL IRCFishNumberFromBytes(IRCFishNumber *number, const uint8_t *bytes, NSUInteger length)
{
	if (length > (IRCFishLimbs * 4)) {
		return NO;
	}

	memset(number, 0, sizeof(*number));

	for (NSUInteger i = 0; i < length; i++) {
		NSUInteger bytePosition = (length - 1 - i); // From the least significant byte

		number->limb[bytePosition / 4] |= ((uint32_t)bytes[i] << (8 * (bytePosition % 4)));
	}

	return YES;
}

/* Big-endian bytes without leading zero bytes. */
static NSData *IRCFishNumberToBytes(const IRCFishNumber *number)
{
	NSMutableData *data = [NSMutableData dataWithLength:(IRCFishLimbs * 4)];

	uint8_t *bytes = data.mutableBytes;

	for (NSUInteger i = 0; i < (IRCFishLimbs * 4); i++) {
		bytes[(IRCFishLimbs * 4) - 1 - i] = (uint8_t)(number->limb[i / 4] >> (8 * (i % 4)));
	}

	NSUInteger firstNonZero = 0;

	while (firstNonZero < (data.length - 1) && bytes[firstNonZero] == 0) {
		firstNonZero += 1;
	}

	return [data subdataWithRange:NSMakeRange(firstNonZero, (data.length - firstNonZero))];
}

static int IRCFishNumberCompare(const IRCFishNumber *a, const IRCFishNumber *b)
{
	for (NSInteger i = (IRCFishLimbs - 1); i >= 0; i--) {
		if (a->limb[i] != b->limb[i]) {
			return ((a->limb[i] > b->limb[i]) ? 1 : -1);
		}
	}

	return 0;
}

/* a -= b; returns the borrow. */
static uint32_t IRCFishNumberSubtract(IRCFishNumber *a, const IRCFishNumber *b)
{
	uint64_t borrow = 0;

	for (NSUInteger i = 0; i < IRCFishLimbs; i++) {
		uint64_t difference = ((uint64_t)a->limb[i] - b->limb[i] - borrow);

		a->limb[i] = (uint32_t)difference;

		borrow = ((difference >> 63) & 1);
	}

	return (uint32_t)borrow;
}

static BOOL IRCFishNumberIsSmall(const IRCFishNumber *a, uint32_t value)
{
	for (NSUInteger i = 1; i < IRCFishLimbs; i++) {
		if (a->limb[i] != 0) {
			return NO;
		}
	}

	return (a->limb[0] <= value);
}

typedef struct {
	IRCFishNumber modulus;
	IRCFishNumber rSquared; // R^2 mod p, R = 2^(32 * IRCFishLimbs)
	uint32_t inverse; // -p^-1 mod 2^32
} IRCFishMontgomery;

/* out = a * b / R mod p (Montgomery multiplication). */
static void IRCFishMontgomeryMultiply(const IRCFishMontgomery *context, IRCFishNumber *out, const IRCFishNumber *a, const IRCFishNumber *b)
{
	const uint32_t *m = context->modulus.limb;

	uint32_t t[IRCFishLimbs + 2] = {0};

	for (NSUInteger i = 0; i < IRCFishLimbs; i++) {
		uint64_t carry = 0;

		for (NSUInteger j = 0; j < IRCFishLimbs; j++) {
			uint64_t sum = ((uint64_t)t[j] + ((uint64_t)a->limb[j] * b->limb[i]) + carry);

			t[j] = (uint32_t)sum;

			carry = (sum >> 32);
		}

		uint64_t sum = ((uint64_t)t[IRCFishLimbs] + carry);

		t[IRCFishLimbs] = (uint32_t)sum;
		t[IRCFishLimbs + 1] = (uint32_t)(sum >> 32);

		uint32_t u = (t[0] * context->inverse);

		sum = ((uint64_t)t[0] + ((uint64_t)u * m[0]));

		carry = (sum >> 32);

		for (NSUInteger j = 1; j < IRCFishLimbs; j++) {
			sum = ((uint64_t)t[j] + ((uint64_t)u * m[j]) + carry);

			t[j - 1] = (uint32_t)sum;

			carry = (sum >> 32);
		}

		sum = ((uint64_t)t[IRCFishLimbs] + carry);

		t[IRCFishLimbs - 1] = (uint32_t)sum;
		t[IRCFishLimbs] = (t[IRCFishLimbs + 1] + (uint32_t)(sum >> 32));
		t[IRCFishLimbs + 1] = 0;
	}

	IRCFishNumber result;

	memcpy(result.limb, t, sizeof(result.limb));

	if (t[IRCFishLimbs] != 0 || IRCFishNumberCompare(&result, &context->modulus) >= 0) {
		IRCFishNumberSubtract(&result, &context->modulus);
	}

	*out = result;
}

static void IRCFishMontgomerySetUp(IRCFishMontgomery *context, const IRCFishNumber *modulus)
{
	context->modulus = *modulus;

	/* Newton's iteration for the inverse of the lowest limb modulo 2^32. */
	uint32_t m0 = modulus->limb[0];
	uint32_t inverse = 1;

	for (NSUInteger i = 0; i < 5; i++) {
		inverse *= (2 - (m0 * inverse));
	}

	context->inverse = (0 - inverse);

	/* R^2 mod p by doubling 1 modulo p, 2 * 32 * IRCFishLimbs times. */
	IRCFishNumber value;

	memset(&value, 0, sizeof(value));

	value.limb[0] = 1;

	for (NSUInteger i = 0; i < (2 * 32 * IRCFishLimbs); i++) {
		uint32_t carry = 0;

		for (NSUInteger j = 0; j < IRCFishLimbs; j++) {
			uint32_t next = (value.limb[j] >> 31);

			value.limb[j] = ((value.limb[j] << 1) | carry);

			carry = next;
		}

		if (carry != 0 || IRCFishNumberCompare(&value, modulus) >= 0) {
			IRCFishNumberSubtract(&value, modulus);
		}
	}

	context->rSquared = value;
}

/* base^exponent mod p, for base < p. exponent: big-endian bytes. */
static void IRCFishModularPower(const IRCFishMontgomery *context, IRCFishNumber *out, const IRCFishNumber *base, NSData *exponent)
{
	IRCFishNumber one;

	memset(&one, 0, sizeof(one));

	one.limb[0] = 1;

	IRCFishNumber montgomeryBase;
	IRCFishNumber accumulator;

	IRCFishMontgomeryMultiply(context, &montgomeryBase, base, &context->rSquared);
	IRCFishMontgomeryMultiply(context, &accumulator, &one, &context->rSquared); // 1 in Montgomery form

	const uint8_t *bytes = exponent.bytes;

	for (NSUInteger i = 0; i < exponent.length; i++) {
		for (NSInteger bit = 7; bit >= 0; bit--) {
			IRCFishMontgomeryMultiply(context, &accumulator, &accumulator, &accumulator);

			if ((bytes[i] >> bit) & 1) {
				IRCFishMontgomeryMultiply(context, &accumulator, &accumulator, &montgomeryBase);
			}
		}
	}

	IRCFishMontgomeryMultiply(context, out, &accumulator, &one);
}

static const IRCFishMontgomery *IRCFishPrimeContext(void)
{
	static IRCFishMontgomery context;

	static dispatch_once_t onceToken;

	dispatch_once(&onceToken, ^{
		NSString *hex = IRCFishPrimeHex;

		NSMutableData *bytes = [NSMutableData dataWithCapacity:(hex.length / 2)];

		for (NSUInteger i = 0; (i + 1) < hex.length; i += 2) {
			unsigned int byte = 0;

			[[NSScanner scannerWithString:[hex substringWithRange:NSMakeRange(i, 2)]] scanHexInt:&byte];

			uint8_t value = (uint8_t)byte;

			[bytes appendBytes:&value length:1];
		}

		IRCFishNumber prime;

		IRCFishNumberFromBytes(&prime, bytes.bytes, bytes.length);

		IRCFishMontgomerySetUp(&context, &prime);
	});

	return &context;
}

#pragma mark - Messages

@interface IRCFishKeyExchangeMessage ()
@property (nonatomic, assign, readwrite) IRCFishKeyExchangeMessageType type;
@property (nonatomic, copy, readwrite) NSString *publicKey;
@property (nonatomic, assign, readwrite) BOOL prefersCBC;
@end

@implementation IRCFishKeyExchangeMessage

+ (nullable instancetype)messageWithText:(NSString *)text
{
	NSArray<NSString *> *parts = [[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
								  componentsSeparatedByString:@" "];

	if (parts.count < 2 || parts[1].length == 0) {
		return nil;
	}

	IRCFishKeyExchangeMessageType type = IRCFishKeyExchangeMessageTypeNone;

	if ([parts[0] isEqualToString:@"DH1080_INIT"] || [parts[0] isEqualToString:@"DH1080_INIT_CBC"]) {
		type = IRCFishKeyExchangeMessageTypeInit;
	} else if ([parts[0] isEqualToString:@"DH1080_FINISH"] || [parts[0] isEqualToString:@"DH1080_FINISH_CBC"]) {
		type = IRCFishKeyExchangeMessageTypeFinish;
	} else {
		return nil;
	}

	IRCFishKeyExchangeMessage *message = [IRCFishKeyExchangeMessage new];

	message.type = type;
	message.publicKey = parts[1];
	message.prefersCBC = ([parts[0] hasSuffix:@"_CBC"] || (parts.count > 2 && [parts[2] isEqualToString:@"CBC"]));

	return message;
}

+ (NSString *)textForType:(IRCFishKeyExchangeMessageType)type publicKey:(NSString *)publicKey prefersCBC:(BOOL)prefersCBC
{
	NSString *command = ((type == IRCFishKeyExchangeMessageTypeFinish) ? @"DH1080_FINISH" : @"DH1080_INIT");

	if (prefersCBC) {
		return [NSString stringWithFormat:@"%@ %@ CBC", command, publicKey];
	}

	return [NSString stringWithFormat:@"%@ %@", command, publicKey];
}

@end

#pragma mark - Key exchange

@interface IRCFishKeyExchange ()
@property (nonatomic, copy) NSData *privateKey;
@property (nonatomic, copy, readwrite) NSString *publicKey;
@end

@implementation IRCFishKeyExchange

- (nullable instancetype)init
{
	NSMutableData *privateKey = [NSMutableData dataWithLength:IRCFishPrimeBytes];

	if (SecRandomCopyBytes(kSecRandomDefault, privateKey.length, privateKey.mutableBytes) != errSecSuccess) {
		return nil;
	}

	return [self initWithPrivateKey:privateKey];
}

- (nullable instancetype)initWithPrivateKey:(NSData *)privateKey
{
	if (privateKey.length == 0 || privateKey.length > IRCFishPrimeBytes) {
		return nil;
	}

	if ((self = [super init]) == nil) {
		return nil;
	}

	const IRCFishMontgomery *context = IRCFishPrimeContext();

	IRCFishNumber generator;

	memset(&generator, 0, sizeof(generator));

	generator.limb[0] = 2;

	IRCFishNumber publicNumber;

	IRCFishModularPower(context, &publicNumber, &generator, privateKey);

	self.privateKey = privateKey;
	self.publicKey = [self.class encodeData:IRCFishNumberToBytes(&publicNumber)];

	return self;
}

- (nullable NSString *)sharedKeyWithPublicKey:(NSString *)otherPublicKey
{
	NSData *otherBytes = [self.class decodeString:otherPublicKey];

	if (otherBytes == nil || otherBytes.length == 0 || otherBytes.length > IRCFishPrimeBytes) {
		return nil;
	}

	const IRCFishMontgomery *context = IRCFishPrimeContext();

	IRCFishNumber other;

	if (IRCFishNumberFromBytes(&other, otherBytes.bytes, otherBytes.length) == NO) {
		return nil;
	}

	/* Refuse 0, 1 and anything from p - 1 up: they would force a known secret. */
	IRCFishNumber primeMinusOne = context->modulus;

	primeMinusOne.limb[0] -= 1; // The prime is odd: no borrow

	if (IRCFishNumberIsSmall(&other, 1) || IRCFishNumberCompare(&other, &primeMinusOne) >= 0) {
		return nil;
	}

	IRCFishNumber secret;

	IRCFishModularPower(context, &secret, &other, self.privateKey);

	NSData *secretBytes = IRCFishNumberToBytes(&secret);

	uint8_t digest[CC_SHA256_DIGEST_LENGTH];

	CC_SHA256(secretBytes.bytes, (CC_LONG)secretBytes.length, digest);

	return [self.class encodeData:[NSData dataWithBytes:digest length:sizeof(digest)]];
}

+ (NSString *)encodeData:(NSData *)data
{
	NSString *encoded = [data base64EncodedStringWithOptions:0];

	if ([encoded hasSuffix:@"="]) {
		return [encoded stringByReplacingOccurrencesOfString:@"=" withString:@""];
	}

	return [encoded stringByAppendingString:@"A"];
}

+ (nullable NSData *)decodeString:(NSString *)string
{
	NSString *encoded = string;

	if ((encoded.length % 4) == 1 && [encoded hasSuffix:@"A"]) {
		encoded = [encoded substringToIndex:(encoded.length - 1)];
	}

	while ((encoded.length % 4) != 0) {
		encoded = [encoded stringByAppendingString:@"="];
	}

	return [[NSData alloc] initWithBase64EncodedString:encoded options:0];
}

@end

NS_ASSUME_NONNULL_END
