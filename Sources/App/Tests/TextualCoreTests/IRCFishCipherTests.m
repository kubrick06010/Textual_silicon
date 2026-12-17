@import XCTest;

#import "IRCFishCipher.h"

@interface IRCFishCipherTests : XCTestCase
@end

@implementation IRCFishCipherTests

/* Vectors checked against an independent Blowfish (Python "cryptography")
 and against the FiSH implementation of Textual 7.2. */
- (void)testECBMatchesKnownVectors
{
	XCTAssertEqualObjects([IRCFishCipher encryptMessage:@"probando cifrado" key:@"correcthorse" mode:IRCFishModeECB],
						  @"+OK EJTUe067ohs1vmWNH06Icu/0");

	XCTAssertEqualObjects([IRCFishCipher decryptText:@"+OK EJTUe067ohs1vmWNH06Icu/0" key:@"correcthorse" wasTruncated:NULL],
						  @"probando cifrado");

	/* "mcps " is an older prefix for the same format. */
	XCTAssertEqualObjects([IRCFishCipher decryptText:@"mcps EJTUe067ohs1vmWNH06Icu/0" key:@"correcthorse" wasTruncated:NULL],
						  @"probando cifrado");
}

- (void)testLatin1FromOlderClientsIsRead
{
	/* "¿qué tal? año" sent as ISO Latin 1 by Textual 7.2. */
	XCTAssertEqualObjects([IRCFishCipher decryptText:@"+OK I51bP/NSQWh/NHMTV/bcRoO0" key:@"correcthorse" wasTruncated:NULL],
						  @"¿qué tal? año");
}

- (void)testShortKeysWork
{
	/* Blowfish uses key bytes cyclically, so "abc" equals "abcabcabcabc".
	 CommonCrypto refuses keys under 8 bytes; other FiSH clients accept them. */
	NSString *encrypted = [IRCFishCipher encryptMessage:@"short key test" key:@"abc" mode:IRCFishModeECB];

	XCTAssertEqualObjects(encrypted, @"+OK vMek817af4U1EQiRU.WA2k8/");
	XCTAssertEqualObjects(encrypted, [IRCFishCipher encryptMessage:@"short key test" key:@"abcabcabcabc" mode:IRCFishModeECB]);
	XCTAssertEqualObjects([IRCFishCipher decryptText:encrypted key:@"abc" wasTruncated:NULL], @"short key test");
}

- (void)testRoundTripsInBothModes
{
	NSArray<NSString *> *messages = @[@"hola", @"exactly8", @"ñandú 🐟 emoji y acentos", [NSString stringWithFormat:@"%cbold%c and %c04color", 0x02, 0x02, 0x03]];

	for (NSString *message in messages) {
		for (NSNumber *mode in @[@(IRCFishModeECB), @(IRCFishModeCBC)]) {
			NSString *encrypted = [IRCFishCipher encryptMessage:message key:@"una clave ñ" mode:mode.unsignedIntegerValue];

			XCTAssertTrue([IRCFishCipher isEncryptedText:encrypted]);
			XCTAssertEqual([IRCFishCipher modeOfEncryptedText:encrypted], mode.unsignedIntegerValue);
			XCTAssertEqual(encrypted.length, [IRCFishCipher encryptedLengthForMessageLength:[message lengthOfBytesUsingEncoding:NSUTF8StringEncoding] mode:mode.unsignedIntegerValue]);
			XCTAssertEqualObjects([IRCFishCipher decryptText:encrypted key:@"una clave ñ" wasTruncated:NULL], message);
		}
	}

	/* CBC uses a random first block: the same message encrypts differently. */
	XCTAssertNotEqualObjects([IRCFishCipher encryptMessage:@"hola" key:@"k" mode:IRCFishModeCBC],
							 [IRCFishCipher encryptMessage:@"hola" key:@"k" mode:IRCFishModeCBC]);
}

- (void)testWrongKeyAndMalformedInput
{
	/* FiSH has no integrity check: a wrong key is spotted because the result is
	 not text. Measured at about 0.4% of short messages slipping through. */
	NSUInteger accepted = 0;

	for (NSUInteger i = 0; i < 200; i++) {
		NSString *message = [NSString stringWithFormat:@"mensaje secreto %lu", (unsigned long)i];
		NSString *rightKey = [NSString stringWithFormat:@"rightkey%lu", (unsigned long)i];
		NSString *wrongKey = [NSString stringWithFormat:@"wrongkey%lu", (unsigned long)i];

		NSString *encrypted = [IRCFishCipher encryptMessage:message key:rightKey mode:((i % 2) ? IRCFishModeCBC : IRCFishModeECB)];

		if ([IRCFishCipher decryptText:encrypted key:wrongKey wasTruncated:NULL] != nil) {
			accepted += 1;
		}
	}

	XCTAssertLessThan(accepted, 8U);

	XCTAssertNil([IRCFishCipher decryptText:@"hello" key:@"k" wasTruncated:NULL]);
	XCTAssertNil([IRCFishCipher decryptText:@"+OK !!!!!!!!!!!!" key:@"k" wasTruncated:NULL]);
	XCTAssertNil([IRCFishCipher decryptText:@"+OK *bm90IGJhc2U2NA" key:@"k" wasTruncated:NULL]);
	XCTAssertNil([IRCFishCipher encryptMessage:@"two\nlines" key:@"k" mode:IRCFishModeECB]);
	XCTAssertNil([IRCFishCipher encryptMessage:@"x" key:@"" mode:IRCFishModeECB]);
}

- (void)testTruncatedECBIsFlagged
{
	NSString *encrypted = [IRCFishCipher encryptMessage:@"a message longer than sixteen bytes" key:@"correcthorse" mode:IRCFishModeECB];

	BOOL wasTruncated = NO;

	NSString *decrypted = [IRCFishCipher decryptText:[encrypted substringToIndex:(encrypted.length - 5)] key:@"correcthorse" wasTruncated:&wasTruncated];

	XCTAssertTrue(wasTruncated);
	XCTAssertTrue([@"a message longer than sixteen bytes" hasPrefix:decrypted]);
}

- (void)testLongMessagesAreSplitBetweenCharacters
{
	NSMutableString *message = [NSMutableString string];

	for (NSUInteger i = 0; i < 60; i++) {
		[message appendString:@"palabra ñ 🐟 "];
	}

	for (NSNumber *mode in @[@(IRCFishModeECB), @(IRCFishModeCBC)]) {
		NSArray<NSString *> *pieces = [IRCFishCipher encryptMessage:message key:@"correcthorse" mode:mode.unsignedIntegerValue maximumEncryptedLength:300];

		XCTAssertGreaterThan(pieces.count, 1U);

		NSMutableString *joined = [NSMutableString string];

		for (NSString *piece in pieces) {
			XCTAssertLessThanOrEqual(piece.length, 300U);

			[joined appendString:([IRCFishCipher decryptText:piece key:@"correcthorse" wasTruncated:NULL] ?: @"<undecryptable>")];
		}

		XCTAssertEqualObjects(joined, message);
	}

	XCTAssertNil([IRCFishCipher encryptMessage:@"x" key:@"k" mode:IRCFishModeECB maximumEncryptedLength:10]);
}

@end
