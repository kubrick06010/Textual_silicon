@import XCTest;

#import "../../Classes/Headers/TVCLogViewPoolPolicy.h"

@interface TVCLogViewPoolPolicyTests : XCTestCase
@end

@implementation TVCLogViewPoolPolicyTests

- (void)testTouchMaintainsLRUOrderAndEvictsOldestUnpinnedViews
{
	TVCLogViewPoolPolicy *policy = [[TVCLogViewPoolPolicy alloc] initWithMaximumActiveViews:3];

	[policy touchViewWithIdentifier:@"chan-1"];
	[policy touchViewWithIdentifier:@"chan-2"];
	[policy touchViewWithIdentifier:@"chan-3"];
	[policy touchViewWithIdentifier:@"chan-1"]; // chan-1 becomes MRU; order: chan-2, chan-3, chan-1
	[policy touchViewWithIdentifier:@"chan-4"]; // 4 active, max 3 -> evict 1 (chan-2)

	XCTAssertEqual(policy.activeViewCount, (NSUInteger)3 + 1);
	XCTAssertEqualObjects(policy.activeViewIdentifiers, (@[@"chan-2", @"chan-3", @"chan-1", @"chan-4"]));

	NSArray<NSString *> *evictable = [policy evictableIdentifiersWithPinnedIdentifiers:[NSSet setWithObject:@"chan-4"]];
	XCTAssertEqualObjects(evictable, (@[@"chan-2"]));

	[policy removeViewWithIdentifier:@"chan-2"];
	XCTAssertEqual(policy.activeViewCount, (NSUInteger)3);
	XCTAssertEqualObjects([policy evictableIdentifiersWithPinnedIdentifiers:nil], (@[]));
}

- (void)testPinnedVisibleAndEncryptedViewsAreNeverEvicted
{
	TVCLogViewPoolPolicy *policy = [[TVCLogViewPoolPolicy alloc] initWithMaximumActiveViews:2];

	[policy touchViewWithIdentifier:@"visible-1"];
	[policy touchViewWithIdentifier:@"encrypted-1"];
	[policy touchViewWithIdentifier:@"background-1"];
	[policy touchViewWithIdentifier:@"background-2"];

	NSSet<NSString *> *pinned = [NSSet setWithArray:@[@"visible-1", @"encrypted-1"]];
	NSArray<NSString *> *evictable = [policy evictableIdentifiersWithPinnedIdentifiers:pinned];

	XCTAssertEqualObjects(evictable, (@[@"background-1", @"background-2"]));

	// If every active view is pinned, nothing is evicted.
	NSSet<NSString *> *allPinned = [NSSet setWithArray:policy.activeViewIdentifiers];
	XCTAssertEqualObjects([policy evictableIdentifiersWithPinnedIdentifiers:allPinned], (@[]));
}

- (void)testHandlesTwoHundredChannelsBoundedToPoolLimit
{
	TVCLogViewPoolPolicy *policy = [[TVCLogViewPoolPolicy alloc] initWithMaximumActiveViews:24];

	for (NSUInteger i = 1; i <= 200; i++) {
		NSString *identifier = [NSString stringWithFormat:@"chan-%lu", (unsigned long)i];
		[policy touchViewWithIdentifier:identifier];

		NSArray<NSString *> *evictable = [policy evictableIdentifiersWithPinnedIdentifiers:[NSSet setWithObject:identifier]];
		for (NSString *evictID in evictable) {
			[policy removeViewWithIdentifier:evictID];
		}

		XCTAssertLessThanOrEqual(policy.activeViewCount, (NSUInteger)24);
	}

	XCTAssertEqual(policy.activeViewCount, (NSUInteger)24);
	XCTAssertEqualObjects(policy.activeViewIdentifiers.firstObject, @"chan-177");
	XCTAssertEqualObjects(policy.activeViewIdentifiers.lastObject, @"chan-200");
}

- (void)testTerminationRecoveryBackoffAndCooldownPreventInfiniteLoop
{
	TVCLogViewPoolPolicy *policy = [[TVCLogViewPoolPolicy alloc] initWithMaximumActiveViews:24];
	policy.recoveryWindowInterval = 30.0;
	policy.maximumRecoveriesInWindow = 3;

	NSTimeInterval backoff = -1.0;

	XCTAssertEqual([policy recordProcessTerminationAtTimestamp:100.0 backoffInterval:&backoff],
				   TVCLogViewTerminationRecoveryActionReloadImmediate);
	XCTAssertEqualWithAccuracy(backoff, 0.0, 0.001);

	XCTAssertEqual([policy recordProcessTerminationAtTimestamp:105.0 backoffInterval:&backoff],
				   TVCLogViewTerminationRecoveryActionReloadWithBackoff);
	XCTAssertEqualWithAccuracy(backoff, 1.0, 0.001);

	XCTAssertEqual([policy recordProcessTerminationAtTimestamp:110.0 backoffInterval:&backoff],
				   TVCLogViewTerminationRecoveryActionReloadWithBackoff);
	XCTAssertEqualWithAccuracy(backoff, 3.0, 0.001);

	// 4th termination inside 30s window triggers cooldown instead of endless reload loop.
	XCTAssertEqual([policy recordProcessTerminationAtTimestamp:115.0 backoffInterval:&backoff],
				   TVCLogViewTerminationRecoveryActionCooldown);
	XCTAssertEqualWithAccuracy(backoff, 0.0, 0.001);

	// After the 30s window passes, recovery resets cleanly.
	XCTAssertEqual([policy recordProcessTerminationAtTimestamp:160.0 backoffInterval:&backoff],
				   TVCLogViewTerminationRecoveryActionReloadImmediate);
	XCTAssertEqualWithAccuracy(backoff, 0.0, 0.001);
}

@end
