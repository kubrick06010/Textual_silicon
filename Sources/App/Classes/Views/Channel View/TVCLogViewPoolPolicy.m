#import "../../Headers/TVCLogViewPoolPolicy.h"

NS_ASSUME_NONNULL_BEGIN

static const NSUInteger TVCLogViewPoolPolicyDefaultMaximumActiveViews = 24;
static const NSTimeInterval TVCLogViewPoolPolicyDefaultRecoveryWindowInterval = 30.0;
static const NSUInteger TVCLogViewPoolPolicyDefaultMaximumRecoveriesInWindow = 3;

@interface TVCLogViewPoolPolicy ()
@property (nonatomic, strong) NSMutableOrderedSet<NSString *> *activeIdentifiers;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *terminationTimestamps;
@end

@implementation TVCLogViewPoolPolicy

- (instancetype)init
{
	return [self initWithMaximumActiveViews:TVCLogViewPoolPolicyDefaultMaximumActiveViews];
}

- (instancetype)initWithMaximumActiveViews:(NSUInteger)maximumActiveViews
{
	if ((self = [super init])) {
		_maximumActiveViews = MAX((NSUInteger)1, maximumActiveViews);
		_recoveryWindowInterval = TVCLogViewPoolPolicyDefaultRecoveryWindowInterval;
		_maximumRecoveriesInWindow = TVCLogViewPoolPolicyDefaultMaximumRecoveriesInWindow;
		_activeIdentifiers = [NSMutableOrderedSet new];
		_terminationTimestamps = [NSMutableArray new];
	}

	return self;
}

- (void)setMaximumActiveViews:(NSUInteger)maximumActiveViews
{
	self->_maximumActiveViews = MAX((NSUInteger)1, maximumActiveViews);
}

- (void)setRecoveryWindowInterval:(NSTimeInterval)recoveryWindowInterval
{
	self->_recoveryWindowInterval = MAX(1.0, recoveryWindowInterval);
}

- (void)setMaximumRecoveriesInWindow:(NSUInteger)maximumRecoveriesInWindow
{
	self->_maximumRecoveriesInWindow = MAX((NSUInteger)1, maximumRecoveriesInWindow);
}

- (NSUInteger)activeViewCount
{
	return self.activeIdentifiers.count;
}

- (NSArray<NSString *> *)activeViewIdentifiers
{
	return self.activeIdentifiers.array;
}

- (void)touchViewWithIdentifier:(NSString *)identifier
{
	if (identifier.length == 0) {
		return;
	}

	if ([self.activeIdentifiers containsObject:identifier]) {
		[self.activeIdentifiers removeObject:identifier];
	}

	[self.activeIdentifiers addObject:identifier];
}

- (void)removeViewWithIdentifier:(NSString *)identifier
{
	if (identifier.length == 0) {
		return;
	}

	[self.activeIdentifiers removeObject:identifier];
}

- (BOOL)containsViewWithIdentifier:(NSString *)identifier
{
	if (identifier.length == 0) {
		return NO;
	}

	return [self.activeIdentifiers containsObject:identifier];
}

- (NSArray<NSString *> *)evictableIdentifiersWithPinnedIdentifiers:(nullable NSSet<NSString *> *)pinnedIdentifiers
{
	NSUInteger activeCount = self.activeIdentifiers.count;

	if (activeCount <= self.maximumActiveViews) {
		return @[];
	}

	NSUInteger neededEvictions = (activeCount - self.maximumActiveViews);

	NSMutableArray<NSString *> *evictable = [NSMutableArray arrayWithCapacity:neededEvictions];

	for (NSString *identifier in self.activeIdentifiers) {
		if (pinnedIdentifiers != nil && [pinnedIdentifiers containsObject:identifier]) {
			continue;
		}

		[evictable addObject:identifier];

		if (evictable.count >= neededEvictions) {
			break;
		}
	}

	return [evictable copy];
}

- (void)resetActiveViews
{
	[self.activeIdentifiers removeAllObjects];
}

- (TVCLogViewTerminationRecoveryAction)recordProcessTerminationAtTimestamp:(NSTimeInterval)timestamp
														   backoffInterval:(nullable NSTimeInterval *)backoffInterval
{
	NSTimeInterval window = self.recoveryWindowInterval;

	NSMutableArray<NSNumber *> *recent = [NSMutableArray arrayWithCapacity:(self.terminationTimestamps.count + 1)];

	for (NSNumber *entry in self.terminationTimestamps) {
		NSTimeInterval elapsed = (timestamp - entry.doubleValue);

		if (elapsed >= 0.0 && elapsed <= window) {
			[recent addObject:entry];
		}
	}

	[recent addObject:@(timestamp)];

	self.terminationTimestamps = recent;

	NSUInteger terminationCount = recent.count;

	if (terminationCount <= 1) {
		if (backoffInterval != NULL) {
			*backoffInterval = 0.0;
		}

		return TVCLogViewTerminationRecoveryActionReloadImmediate;
	}

	if (terminationCount <= self.maximumRecoveriesInWindow) {
		if (backoffInterval != NULL) {
			*backoffInterval = [self.class recommendedBackoffIntervalForTerminationCount:terminationCount];
		}

		return TVCLogViewTerminationRecoveryActionReloadWithBackoff;
	}

	if (backoffInterval != NULL) {
		*backoffInterval = 0.0;
	}

	return TVCLogViewTerminationRecoveryActionCooldown;
}

- (void)resetTerminationHistory
{
	[self.terminationTimestamps removeAllObjects];
}

+ (NSTimeInterval)recommendedBackoffIntervalForTerminationCount:(NSUInteger)terminationCount
{
	if (terminationCount <= 1) {
		return 0.0;
	}

	if (terminationCount == 2) {
		return 1.0;
	}

	if (terminationCount == 3) {
		return 3.0;
	}

	return 8.0;
}

@end

NS_ASSUME_NONNULL_END
