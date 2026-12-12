#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, TVCLogViewTerminationRecoveryAction) {
	TVCLogViewTerminationRecoveryActionReloadImmediate = 0,
	TVCLogViewTerminationRecoveryActionReloadWithBackoff,
	TVCLogViewTerminationRecoveryActionCooldown,
};

@interface TVCLogViewPoolPolicy : NSObject

@property (nonatomic, assign) NSUInteger maximumActiveViews;
@property (nonatomic, assign) NSTimeInterval recoveryWindowInterval;
@property (nonatomic, assign) NSUInteger maximumRecoveriesInWindow;

@property (nonatomic, readonly) NSUInteger activeViewCount;
@property (nonatomic, copy, readonly) NSArray<NSString *> *activeViewIdentifiers;

- (instancetype)initWithMaximumActiveViews:(NSUInteger)maximumActiveViews NS_DESIGNATED_INITIALIZER;

- (void)touchViewWithIdentifier:(NSString *)identifier;
- (void)removeViewWithIdentifier:(NSString *)identifier;
- (BOOL)containsViewWithIdentifier:(NSString *)identifier;
- (NSArray<NSString *> *)evictableIdentifiersWithPinnedIdentifiers:(nullable NSSet<NSString *> *)pinnedIdentifiers;
- (void)resetActiveViews;

- (TVCLogViewTerminationRecoveryAction)recordProcessTerminationAtTimestamp:(NSTimeInterval)timestamp
														   backoffInterval:(nullable NSTimeInterval *)backoffInterval;
- (void)resetTerminationHistory;

+ (NSTimeInterval)recommendedBackoffIntervalForTerminationCount:(NSUInteger)terminationCount;

@end

NS_ASSUME_NONNULL_END
