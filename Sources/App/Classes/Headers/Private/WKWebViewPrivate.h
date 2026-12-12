
@interface _WKProcessPoolConfiguration : NSObject <NSCopying>
@property (nonatomic) NSUInteger maximumProcessCount;
@end

@interface WKProcessPool ()
- (instancetype)_initWithConfiguration:(_WKProcessPoolConfiguration *)configuration;

- (_WKProcessPoolConfiguration *)_configuration;
@end

@interface NSView (WKViewSwizzle)
@end

@interface WKPreferences ()
@property (nonatomic, setter=_setAllowFileAccessFromFileURLs:) BOOL _allowFileAccessFromFileURLs; // 10.11
@property (nonatomic, setter=_setDeveloperExtrasEnabled:) BOOL _developerExtrasEnabled; // 10.11
@end

@interface WKWebViewConfiguration ()
@property (nonatomic, setter=_setAllowUniversalAccessFromFileURLs:) BOOL _allowUniversalAccessFromFileURLs; // 10.12
@end

/* Defined in WebKit/Source/WebKit/UIProcess/API/Cocoa/WKNavigationDelegatePrivate.h */
/* Breaking the law, breaking the law... */
typedef NS_ENUM(NSInteger, _WKProcessTerminationReason) {
	_WKProcessTerminationReasonExceededMemoryLimit,
	_WKProcessTerminationReasonExceededCPULimit,
	_WKProcessTerminationReasonRequestedByClient,
	_WKProcessTerminationReasonCrash,
};
