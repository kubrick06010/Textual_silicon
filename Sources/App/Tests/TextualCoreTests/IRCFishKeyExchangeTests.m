@import XCTest;

#import "IRCFishKeyExchange.h"

@interface IRCFishKeyExchangeTests : XCTestCase
@end

@implementation IRCFishKeyExchangeTests

/* Values computed independently with Python (pow, hashlib) and checked
 against the DH1080 implementation of Textual 7.2. */
- (void)testFixedPrivateKeysMatchKnownValues
{
	uint8_t first[3] = {0x01, 0x02, 0x03};
	uint8_t second[2] = {0xBE, 0xEF};

	IRCFishKeyExchange *a = [[IRCFishKeyExchange alloc] initWithPrivateKey:[NSData dataWithBytes:first length:sizeof(first)]];
	IRCFishKeyExchange *b = [[IRCFishKeyExchange alloc] initWithPrivateKey:[NSData dataWithBytes:second length:sizeof(second)]];

	XCTAssertEqualObjects(a.publicKey, @"cYo3Jzgeo3iX1ktSaxs1UBu4w5CEpyGYQVmlCUgk7ujMgUJIz2zLBVza4qP5pikHrXuUjco7iwa/hShzXAR4Daltde+py8YwR1jYzzORPXaHsnstOon19GXKaYlJqs4E2fAUwdjHXAQOGz8qgeMJzjbNevqsg9A3KvG7sshRTauUh20zJCvjA");

	XCTAssertEqualObjects([a sharedKeyWithPublicKey:b.publicKey], @"Zr+DSjvxB0omgCuX3TQnGzdAkmy2nUSJiuOdVECE9cI");
	XCTAssertEqualObjects([b sharedKeyWithPublicKey:a.publicKey], @"Zr+DSjvxB0omgCuX3TQnGzdAkmy2nUSJiuOdVECE9cI");
}

- (void)testRandomPairsAgree
{
	for (NSUInteger i = 0; i < 5; i++) {
		IRCFishKeyExchange *a = [IRCFishKeyExchange new];
		IRCFishKeyExchange *b = [IRCFishKeyExchange new];

		NSString *sharedKey = [a sharedKeyWithPublicKey:b.publicKey];

		XCTAssertNotNil(sharedKey);
		XCTAssertEqualObjects(sharedKey, [b sharedKeyWithPublicKey:a.publicKey]);
		XCTAssertNotEqualObjects(a.publicKey, b.publicKey);
	}
}

- (void)testWeakOrMalformedPublicKeysAreRefused
{
	IRCFishKeyExchange *exchange = [IRCFishKeyExchange new];

	uint8_t zero = 0x00;
	uint8_t one = 0x01;

	XCTAssertNil([exchange sharedKeyWithPublicKey:[IRCFishKeyExchange encodeData:[NSData dataWithBytes:&zero length:1]]]);
	XCTAssertNil([exchange sharedKeyWithPublicKey:[IRCFishKeyExchange encodeData:[NSData dataWithBytes:&one length:1]]]);
	XCTAssertNil([exchange sharedKeyWithPublicKey:@"!!!"]);
	XCTAssertNil([exchange sharedKeyWithPublicKey:@""]);

	/* Longer than the prime. */
	XCTAssertNil([exchange sharedKeyWithPublicKey:[IRCFishKeyExchange encodeData:[NSMutableData dataWithLength:200]]]);
}

- (void)testBase64Variant
{
	/* No padding needed: "A" is appended; padding needed: "=" is removed. */
	XCTAssertEqualObjects([IRCFishKeyExchange encodeData:[@"abc" dataUsingEncoding:NSASCIIStringEncoding]], @"YWJjA");
	XCTAssertEqualObjects([IRCFishKeyExchange encodeData:[@"ab" dataUsingEncoding:NSASCIIStringEncoding]], @"YWI");

	XCTAssertEqualObjects([IRCFishKeyExchange decodeString:@"YWJjA"], [@"abc" dataUsingEncoding:NSASCIIStringEncoding]);
	XCTAssertEqualObjects([IRCFishKeyExchange decodeString:@"YWI"], [@"ab" dataUsingEncoding:NSASCIIStringEncoding]);
}

- (void)testMessages
{
	IRCFishKeyExchangeMessage *message = [IRCFishKeyExchangeMessage messageWithText:@"DH1080_INIT abcdA CBC"];

	XCTAssertEqual(message.type, IRCFishKeyExchangeMessageTypeInit);
	XCTAssertEqualObjects(message.publicKey, @"abcdA");
	XCTAssertTrue(message.prefersCBC);

	message = [IRCFishKeyExchangeMessage messageWithText:@"DH1080_FINISH abcdA"];

	XCTAssertEqual(message.type, IRCFishKeyExchangeMessageTypeFinish);
	XCTAssertFalse(message.prefersCBC);

	XCTAssertNil([IRCFishKeyExchangeMessage messageWithText:@"DH1080_INIT"]);
	XCTAssertNil([IRCFishKeyExchangeMessage messageWithText:@"hello DH1080_INIT abc"]);

	XCTAssertEqualObjects([IRCFishKeyExchangeMessage textForType:IRCFishKeyExchangeMessageTypeInit publicKey:@"k" prefersCBC:YES], @"DH1080_INIT k CBC");
	XCTAssertEqualObjects([IRCFishKeyExchangeMessage textForType:IRCFishKeyExchangeMessageTypeFinish publicKey:@"k" prefersCBC:NO], @"DH1080_FINISH k");
}

@end
