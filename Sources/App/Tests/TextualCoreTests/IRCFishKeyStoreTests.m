@import XCTest;

#import "IRCFishKeyStore.h"

@interface IRCFishKeyStoreTests : XCTestCase
@end

@implementation IRCFishKeyStoreTests

- (void)testSetFindRemoveIgnoringCase
{
	IRCFishKeyStore *store = [IRCFishKeyStore sessionOnlyStore];

	XCTAssertNil([store entryForClientIdentifier:@"server-1" target:@"#Test"]);

	XCTAssertTrue([store setKey:@"secret" mode:IRCFishModeCBC storeInKeychain:YES forClientIdentifier:@"server-1" target:@"#Test"]);

	IRCFishKeyEntry *entry = [store entryForClientIdentifier:@"server-1" target:@"#test"];

	XCTAssertEqualObjects(entry.key, @"secret");
	XCTAssertEqual(entry.mode, IRCFishModeCBC);
	XCTAssertFalse(entry.storedInKeychain); // A session-only store never writes the Keychain

	/* Other servers and conversations are separate. */
	XCTAssertNil([store entryForClientIdentifier:@"server-2" target:@"#test"]);
	XCTAssertNil([store entryForClientIdentifier:@"server-1" target:@"#other"]);

	[store removeKeyForClientIdentifier:@"server-1" target:@"#TEST"];

	XCTAssertNil([store entryForClientIdentifier:@"server-1" target:@"#test"]);
}

- (void)testRejectsUnusableKeys
{
	IRCFishKeyStore *store = [IRCFishKeyStore sessionOnlyStore];

	XCTAssertFalse([store setKey:@"" mode:IRCFishModeECB storeInKeychain:NO forClientIdentifier:@"s" target:@"#t"]);
	XCTAssertFalse([store setKey:@"two\nlines" mode:IRCFishModeECB storeInKeychain:NO forClientIdentifier:@"s" target:@"#t"]);
	XCTAssertNil([store entryForClientIdentifier:@"s" target:@"#t"]);
}

- (void)testMoveFollowsNicknameChange
{
	IRCFishKeyStore *store = [IRCFishKeyStore sessionOnlyStore];

	[store setKey:@"k" mode:IRCFishModeECB storeInKeychain:NO forClientIdentifier:@"s" target:@"alice"];
	[store moveKeyForClientIdentifier:@"s" fromTarget:@"alice" toTarget:@"alice_away"];

	XCTAssertNil([store entryForClientIdentifier:@"s" target:@"alice"]);
	XCTAssertEqualObjects([store entryForClientIdentifier:@"s" target:@"Alice_Away"].key, @"k");
}

- (void)testKeyPrefixes
{
	IRCFishMode mode = IRCFishModeECB;

	XCTAssertEqualObjects([IRCFishKeyStore keyFromText:@"cbc:abc" mode:&mode defaultMode:IRCFishModeECB], @"abc");
	XCTAssertEqual(mode, IRCFishModeCBC);

	XCTAssertEqualObjects([IRCFishKeyStore keyFromText:@"ECB:abc" mode:&mode defaultMode:IRCFishModeCBC], @"abc");
	XCTAssertEqual(mode, IRCFishModeECB);

	XCTAssertEqualObjects([IRCFishKeyStore keyFromText:@"abc" mode:&mode defaultMode:IRCFishModeCBC], @"abc");
	XCTAssertEqual(mode, IRCFishModeCBC);
}

@end
