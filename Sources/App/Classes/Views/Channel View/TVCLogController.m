/* *********************************************************************
 *                  _____         _               _
 *                 |_   _|____  _| |_ _   _  __ _| |
 *                   | |/ _ \ \/ / __| | | |/ _` | |
 *                   | |  __/>  <| |_| |_| | (_| | |
 *                   |_|\___/_/\_\\__|\__,_|\__,_|_|
 *
 * Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
 * Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
 *       Please see Acknowledgements.pdf for additional information.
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
 *  * Neither the name of Textual, "Codeux Software, LLC", nor the
 *    names of its contributors may be used to endorse or promote products
 *    derived from this software without specific prior written permission.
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

#import <QuartzCore/QuartzCore.h>

#import "NSObjectHelperPrivate.h"
#import "TXGlobalModels.h"
#import "TXMasterController.h"
#import "TXMenuControllerPrivate.h"
#import "ICLPayloadLocalPrivate.h"
#import "IRCClientConfig.h"
#import "IRCClientPrivate.h"
#import "IRCChannel.h"
#import "THOPluginDispatcherPrivate.h"
#import "THOPluginManagerPrivate.h"
#import "THOPluginProtocolPrivate.h"
#import "TPCPathInfo.h"
#import "TPCPreferencesLocalPrivate.h"
#import "TPCPreferencesUserDefaults.h"
#import "TPCThemeController.h"
#import "TPCThemePrivate.h"
#import "TLOLinkParser.h"
#import "TLOLocalization.h"
#import "TVCLogViewPrivate.h"
#import "TVCLogLinePrivate.h"
#import "TVCLogRenderer.h"
#import "TVCLogControllerHistoricLogFilePrivate.h"
#import "TVCLogControllerInlineMediaServicePrivate.h"
#import "TVCLogControllerOperationQueuePrivate.h"
#import "TVCMainWindowPrivate.h"
#import "TVCLogControllerPrivate.h"
#import "../../Headers/TVCLogViewPoolPolicy.h"

NS_ASSUME_NONNULL_BEGIN

#define _enqueueBlock(operationBlock)			\
	[self.printingQueue enqueueMessageBlock:(operationBlock) for:self isStandalone:NO];

#define _enqueueBlockStandalone(operationBlock)			\
	[self.printingQueue enqueueMessageBlock:(operationBlock) for:self isStandalone:YES];

@interface TVCLogControllerPrintOperationContext ()
@property (nonatomic, weak, readwrite) IRCClient *client;
@property (nonatomic, weak, readwrite) IRCChannel *channel;
@property (nonatomic, assign, readwrite, getter=isHighlight) BOOL highlight;
@property (nonatomic, copy, readwrite) TVCLogLine *logLine;
@property (nonatomic, copy, readwrite) NSString *lineNumber;
@end

/* Lines printed while "Load Earlier Messages" output is being collected. */
@interface TVCLogControllerEarlierLines : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *html;
@property (nonatomic, strong) NSMutableArray<NSString *> *lineNumbers;
@property (nonatomic, copy, nullable) TVCLogLine *lastLine; // For grouping within the batch
@property (nonatomic, assign) NSUInteger contentLineCount; // Lines other than debug notices
@end

@implementation TVCLogControllerEarlierLines
@end

@interface TVCLogController ()
@property (nonatomic, strong, nullable) TVCLogControllerEarlierLines *earlierLines;
@property (nonatomic, assign, readwrite, getter=viewIsLoaded) BOOL loaded;
@property (nonatomic, assign) BOOL terminating;
@property (nonatomic, assign) BOOL historyLoadedForFirstTime;
@property (nonatomic, assign) BOOL reloadingHistory;
@property (nonatomic, assign) BOOL reloadingTheme;
@property (nonatomic, assign) BOOL historyLoaded;
@property (nonatomic, assign) NSInteger activeLineCount;
@property (nonatomic, copy, nullable) NSString *lastVisitedHighlight;
@property (nonatomic, copy, nullable, readwrite) NSString *newestLineNumberFromPreviousSession;
@property (nonatomic, copy, nullable, readwrite) NSString *oldestLineNumber;
@property (nonatomic, copy, nullable, readwrite) NSString *newestLineNumber;
@property (nonatomic, strong, nullable) TVCLogLine *lastLine;
@property (nonatomic, strong) NSMutableArray<NSString *> *highlightedLineNumbers;
@property (nonatomic, strong) NSCache *jumpToLineCallbacks;
@property (atomic, strong, nullable, readwrite) TVCLogView *backingView;
@property (nonatomic, assign) BOOL hasDormantLinesInSession;
@property (nonatomic, assign) NSTimeInterval sessionStartTimestamp;
@property (weak, readonly) IRCTreeItem *associatedItem;
@property (nonatomic, weak, readwrite) IRCClient *associatedClient;
@property (nonatomic, weak, readwrite) IRCChannel *associatedChannel;
@property (nonatomic, weak, readwrite) TVCMainWindow *attachedWindow;
@property (nonatomic, assign) NSTimeInterval viewLoadedTimestamp;
@property (readonly) TVCLogControllerPrintingOperationQueue *printingQueue;
@property (readonly, copy) NSURL *baseURL;

- (nullable NSString *)renderLogLine:(TVCLogLine *)logLine
					previousLine:(nullable TVCLogLine *)previousLine
					  resultInfo:(NSDictionary<NSString *, id> ** _Nullable)resultInfo;
@end

NSString * const TVCLogControllerViewFinishedLoadingNotification = @"TVCLogControllerViewFinishedLoadingNotification";

NSTimeInterval const TVCLogControllerMessageGroupingMaximumInterval = (5.0 * 60.0);

typedef NS_ENUM(NSUInteger, TVCLogLineGroupingFamily) {
	TVCLogLineGroupingFamilyNone = 0,
	TVCLogLineGroupingFamilyPrivateMessage,
	TVCLogLineGroupingFamilyAction
};

static TVCLogLineGroupingFamily TVCLogLineGroupingFamilyForLineType(TVCLogLineType lineType)
{
	if (lineType == TVCLogLineTypePrivateMessage || lineType == TVCLogLineTypePrivateMessageNoHighlight) {
		return TVCLogLineGroupingFamilyPrivateMessage;
	}

	if (lineType == TVCLogLineTypeAction || lineType == TVCLogLineTypeActionNoHighlight) {
		return TVCLogLineGroupingFamilyAction;
	}

	return TVCLogLineGroupingFamilyNone;
}

static void TVCLogControllerRetainBackingViewUntilCurrentTransactionCompletes(TVCLogView *backingView)
{
	void (^existingCompletionBlock)(void) = [CATransaction completionBlock];

	[CATransaction setCompletionBlock:^{
		if (existingCompletionBlock) {
			existingCompletionBlock();
		}

		/* WebKit registers Core Animation commit handlers for WKWebView. Keep the
		 backing alive until those handlers have finished to avoid releasing their
		 callback target from the menu action that removes a channel. */
		(void)backingView;
	}];
}

static TVCLogViewPoolPolicy *TVCLogControllerSharedViewPoolPolicy(void)
{
	static TVCLogViewPoolPolicy *policy = nil;
	static dispatch_once_t onceToken;

	dispatch_once(&onceToken, ^{
		policy = [[TVCLogViewPoolPolicy alloc] initWithMaximumActiveViews:24];
	});

	return policy;
}

static NSMapTable<NSString *, TVCLogController *> *TVCLogControllerActiveControllersTable(void)
{
	static NSMapTable<NSString *, TVCLogController *> *table = nil;
	static dispatch_once_t onceToken;

	dispatch_once(&onceToken, ^{
		table = [NSMapTable strongToWeakObjectsMapTable];
	});

	return table;
}

static dispatch_queue_t TVCLogControllerDormantPrintQueue(void)
{
	static dispatch_queue_t queue = nil;
	static dispatch_once_t onceToken;

	dispatch_once(&onceToken, ^{
		queue = dispatch_queue_create("com.kubrick06010.textual-silicon.dormant-print", DISPATCH_QUEUE_SERIAL);
	});

	return queue;
}

static void TVCLogControllerRemoveFromPool(TVCLogController *controller)
{
	NSString *identifier = controller.uniqueIdentifier;

	if (identifier.length == 0) {
		return;
	}

	[TVCLogControllerSharedViewPoolPolicy() removeViewWithIdentifier:identifier];
	[TVCLogControllerActiveControllersTable() removeObjectForKey:identifier];
}

static void TVCLogControllerTouchAndEvictPool(TVCLogController *controller)
{
	NSString *identifier = controller.uniqueIdentifier;

	if (identifier.length == 0) {
		return;
	}

	TVCLogViewPoolPolicy *policy = TVCLogControllerSharedViewPoolPolicy();
	NSMapTable<NSString *, TVCLogController *> *table = TVCLogControllerActiveControllersTable();

	[table setObject:controller forKey:identifier];
	[policy touchViewWithIdentifier:identifier];

	NSMutableSet<NSString *> *pinned = [NSMutableSet setWithObject:identifier];
	NSMutableArray<NSString *> *staleIdentifiers = [NSMutableArray new];

	for (NSString *activeID in policy.activeViewIdentifiers) {
		TVCLogController *candidate = [table objectForKey:activeID];

		if (candidate == nil || candidate.backingView == nil) {
			[staleIdentifiers addObject:activeID];

			continue;
		}

		if (candidate == controller ||
			candidate.visible ||
			candidate.encrypted ||
			candidate.associatedChannel.isUtility ||
			candidate.reloadingHistory ||
			candidate.reloadingTheme)
		{
			[pinned addObject:activeID];
		}
	}

	for (NSString *staleID in staleIdentifiers) {
		[policy removeViewWithIdentifier:staleID];
		[table removeObjectForKey:staleID];
	}

	NSArray<NSString *> *evictable = [policy evictableIdentifiersWithPinnedIdentifiers:pinned];

	for (NSString *evictID in evictable) {
		TVCLogController *victim = [table objectForKey:evictID];

		[policy removeViewWithIdentifier:evictID];
		[table removeObjectForKey:evictID];

		[victim evictBackingViewForMemoryManagement];
	}
}

BOOL TVCLogLineShouldGroupWithPreviousLine(TVCLogLine *currentLine,
										 TVCLogLine * _Nullable previousLine,
										 BOOL currentLineHighlighted,
										 BOOL startsNewSession)
{
	NSCParameterAssert(currentLine != nil);

	TVCLogLineGroupingFamily currentFamily = TVCLogLineGroupingFamilyForLineType(currentLine.lineType);
	TVCLogLineGroupingFamily previousFamily = TVCLogLineGroupingFamilyNone;

	if (previousLine != nil) {
		previousFamily = TVCLogLineGroupingFamilyForLineType(previousLine.lineType);
	}

	if (previousLine == nil ||
		currentLineHighlighted ||
		currentLine.isFirstForDay ||
		startsNewSession ||
		currentFamily == TVCLogLineGroupingFamilyNone ||
		currentFamily != previousFamily ||
		currentLine.memberType != previousLine.memberType ||
		currentLine.nickname.length == 0 ||
		[previousLine.nickname isEqualToString:currentLine.nickname] == NO)
	{
		return NO;
	}

	NSTimeInterval interval = [currentLine.receivedAt timeIntervalSinceDate:previousLine.receivedAt];

	return (interval >= 0.0 && interval <= TVCLogControllerMessageGroupingMaximumInterval);
}

@implementation TVCLogController

#pragma mark -
#pragma mark Initialization

- (instancetype)init
{
	[self doesNotRecognizeSelector:_cmd];

	return nil;
}

- (instancetype)initWithClient:(IRCClient *)client inWindow:(TVCMainWindow *)window
{
	NSParameterAssert(client != nil);
	NSParameterAssert(window != nil);

	if ((self = [super init])) {
		self.associatedClient = client;

		self.attachedWindow = window;

		[self prepareInitialState];

		[self setUp];

		return self;
	}

	return nil;
}

- (instancetype)initWithChannel:(IRCChannel *)channel inWindow:(TVCMainWindow *)window
{
	NSParameterAssert(channel != nil);
	NSParameterAssert(window != nil);

	if ((self = [super init])) {
		self.associatedClient = channel.associatedClient;
		self.associatedChannel = channel;

		self.attachedWindow = window;

		[self prepareInitialState];

		[self setUp];

		return self;
	}

	return nil;
}

- (void)prepareInitialState
{
#if TEXTUAL_BUILT_WITH_ADVANCED_ENCRYPTION == 1
	self.encrypted = self.associatedChannel.encryptionStateIsEncrypted;
#endif

	self.sessionStartTimestamp = [NSDate timeIntervalSince1970];

	self.highlightedLineNumbers	= [NSMutableArray new];

	self.jumpToLineCallbacks = [NSCache new];
}

- (void)prepareForTermination:(BOOL)isTerminatingApplication
{
	self.terminating = YES;

	self.loaded = NO;

	TVCLogControllerRemoveFromPool(self);

	TVCLogView *backingView = self.backingView;

	[backingView stopLoading]; // allow view to teardown
	self.backingView = nil;

	if (isTerminatingApplication == NO && backingView != nil) {
		TVCLogControllerRetainBackingViewUntilCurrentTransactionCompletes(backingView);
	}

	[self.printingQueue cancelOperationsForViewController:self];

	if (isTerminatingApplication) {
		[self closeHistoricLog];
	} else {
		[self historicLogForgetChannel];
	}
}

- (void)prepareForApplicationTermination
{
	LogToConsoleTerminationProgress("Preparing view controller: %{public}@", self.uniqueIdentifier);

	[self prepareForTermination:YES];
}

- (void)prepareForPermanentDestruction
{
	[self prepareForTermination:NO];
}

- (void)dealloc
{
	[self cancelPerformRequests];
}

#pragma mark -
#pragma mark Create View

- (void)setEncrypted:(BOOL)encrypted
{
	if (self->_encrypted == encrypted) {
		return;
	}

	self->_encrypted = encrypted;

	if (encrypted && self.backingView == nil && self.terminating == NO) {
		XRPerformBlockAsynchronouslyOnMainQueue(^{
			[self ensureBackingViewLoaded];
		});
	}
}

- (void)setUp
{
	/* Materialize backing web views lazily when a channel becomes visible so
	 sessions with 50-200+ channels do not spawn a WKWebView per channel at launch.
	 Encrypted and utility channels do not replay from the historic log, so keep
	 them materialized. */
	if (self.encrypted || self.associatedChannel.isUtility) {
		[self ensureBackingViewLoaded];
	}
}

- (nullable TVCLogView *)ensureBackingViewLoaded
{
	if (self.terminating) {
		return nil;
	}

	if (self.backingView == nil) {
		[self buildBackingView];

		[self loadInitialDocument];
	}

	TVCLogControllerTouchAndEvictPool(self);

	return self.backingView;
}

- (void)evictBackingViewForMemoryManagement
{
	if (self.terminating ||
		self.visible ||
		self.encrypted ||
		self.associatedChannel.isUtility ||
		self.reloadingHistory ||
		self.reloadingTheme ||
		self.backingView == nil)
	{
		return;
	}

	[self.printingQueue cancelOperationsForViewController:self];

	TVCLogView *backingView = self.backingView;

	self.loaded = NO;
	self.historyLoaded = NO;
	self.historyLoadedForFirstTime = YES;
	self.reloadingHistory = NO;
	self.activeLineCount = 0;

	self.backingView = nil;

	[backingView stopLoading];

	if (backingView != nil) {
		TVCLogControllerRetainBackingViewUntilCurrentTransactionCompletes(backingView);
	}
}

- (void)buildBackingView
{
	self.backingView = [[TVCLogView alloc] initWithViewController:self];
}

- (void)rebuildBackingView
{
	[self buildBackingView];

	if (self.visible) {
		[self.attachedWindow updateChannelViewBoxContentViewSelection];
	}
}

- (void)loadInitialDocument
{
	NSString *initialDocument = [self initialDocument];

	if (initialDocument == nil) {
		LogToConsoleError("Cannot load initial document because the baseLayout template is unavailable");

		return;
	}

	[self loadAlternateHTML:initialDocument];
}

- (void)loadAlternateHTML:(NSString *)newHTML
{
	NSParameterAssert(newHTML != nil);

	[self.backingView stopLoading];

	[self.backingView loadHTMLString:newHTML baseURL:self.baseURL];
}

#pragma mark -
#pragma mark Manage Historic Log

- (void)historicLogForgetChannel
{
	/* Delete any trace of the channel, including context */
	[TVCLogControllerHistoricLogSharedInstance() forgetItem:self.associatedItem];
}

- (void)historicLogResetChannel
{
	/* Delete log for channel but keep context */
	[TVCLogControllerHistoricLogSharedInstance() resetDataForItem:self.associatedItem];
}

- (void)closeHistoricLog
{
	/* The historic log file is always open regardless of whether the user asked
	 Textual to remember the history between restarts. It is always open because
	 the reloading of a theme uses it to fill in the backlog after a reload.
	 -closeHistoricLog is the point where we decide to actually save the file
	 or erase it. If the user has Textual configured to remember between restarts,
	 then we call a save before terminating. Or, we just erase the file from the
	 path that it is written to entirely. */

	IRCChannel *channel = self.associatedChannel;

	if (
		/* 1 */ [TPCPreferences reloadScrollbackOnLaunch] == NO ||
		/* 2 */  channel.isUtility ||
		/* 3 */ (channel.isPrivateMessage &&
				 [TPCPreferences rememberServerListQueryStates] == NO) ||
		/* 4 */ self.encrypted)
	{
		[self historicLogResetChannel];
	}
}

#pragma mark -
#pragma mark Properties

- (nullable IRCTreeItem *)associatedItem
{
	if (self.associatedChannel) {
		return self.associatedChannel;
	} else {
		return self.associatedClient;
	}
}

- (NSString *)uniqueIdentifier
{
	return self.associatedItem.uniqueIdentifier;
}

- (NSURL *)baseURL
{
	return themeController().temporaryURL;
}

- (TVCLogControllerPrintingOperationQueue *)printingQueue
{
	return [TXSharedApplication sharedPrintingQueue];
}

- (BOOL)inlineMediaEnabledForView
{
	IRCChannel *channel = self.associatedChannel;

	if (channel == nil) {
		return NO;
	}

	IRCChannelConfig *config = channel.config;

	return (([TPCPreferences showInlineMedia]		&& config.inlineMediaDisabled == NO) ||
			([TPCPreferences showInlineMedia] == NO	&& config.inlineMediaEnabled));
}

- (BOOL)viewIsSelected
{
	return (self.attachedWindow.selectedViewController == self);
}

- (BOOL)viewIsVisible
{
	IRCChannel *channel = self.associatedChannel;

	if (channel) {
		return [self.attachedWindow isItemVisible:channel];
	} else {
		return [self.attachedWindow isItemVisible:self.associatedClient];
	}
}

#pragma mark -
#pragma mark Document Append & JavaScript Controller

- (void)evaluateFunction:(NSString *)function withArguments:(nullable NSArray *)arguments
{
	[self evaluateFunction:function withArguments:arguments onQueue:YES];
}

- (void)evaluateFunction:(NSString *)function withArguments:(nullable NSArray *)arguments onQueue:(BOOL)onQueue
{
	NSParameterAssert(function != nil);

	if (self.terminating || self.backingView == nil) {
		return;
	}

	if (onQueue) {
		TVCLogControllerPrintingBlock scriptBlock = ^(id operation) {
			[self _evaluateFunction:function withArguments:arguments];
		};

		_enqueueBlock(scriptBlock)
	} else {
		[self _evaluateFunction:function withArguments:arguments];
	}
}

- (void)_evaluateFunction:(NSString *)function withArguments:(nullable NSArray *)arguments
{
	NSParameterAssert(function != nil);

	if (self.loaded == NO || self.terminating) {
		return;
	}

	[self.backingView evaluateFunction:function withArguments:arguments];
}

- (void)appendToDocumentBody:(NSString *)html withLineNumbers:(NSArray<NSString *> *)lineNumbers
{
	NSParameterAssert(html != nil);

	[self _evaluateFunction:@"MessageBuffer.bufferElementAppend" withArguments:@[html, lineNumbers]];
}

#pragma mark -
#pragma mark Channel Topic Bar

- (void)setInitialTopic
{
	NSString *topic = self.associatedChannel.topic;

	[self setTopic:topic];
}

- (void)setTopic:(nullable NSString *)topic
{
	if (self.terminating || self.backingView == nil) {
		return;
	}

	TVCLogControllerPrintingBlock operationBlock = ^(id operation) {
		NSString *topicString = nil;

		if (topic == nil || topic.length == 0) {
			topicString = TXTLS(@"TVCMainWindow[vi3-23]");
		} else {
			topicString = topic;
		}

		NSString *topicTemplate = [TVCLogRenderer renderBody:topicString
										   forViewController:self
											  withAttributes:@{
													TVCLogRendererConfigurationRenderLinksAttribute : @YES,
													TVCLogRendererConfigurationLineTypeAttribute : @(TVCLogLineTypeTopic)
															}
												  resultInfo:NULL];

		[self _evaluateFunction:@"Textual.setTopicBarValue" withArguments:@[topicString, topicTemplate]];

		[self.backingView redrawView];
	};

	_enqueueBlockStandalone(operationBlock)
}

#pragma mark -
#pragma mark Move to Bottom/Top

- (void)moveToTop
{
	[self _evaluateFunction:@"Textual.scrollToTopOfView" withArguments:@[@(YES)]];
}

- (void)moveToBottom
{
	[self _evaluateFunction:@"Textual.scrollToBottomOfView" withArguments:@[@(YES)]];
}

#pragma mark -
#pragma mark Add/Remove History Mark

- (void)mark
{
	if (self.terminating || self.backingView == nil) {
		return;
	}

	TVCLogControllerPrintingBlock operationBlock = ^(id operation) {
		NSString *markTemplate = [TVCLogRenderer renderTemplateNamed:@"historyIndicator"];

		if (markTemplate == nil) {
			LogToConsoleError("Cannot add history indicator because its template is unavailable");

			return;
		}

		[self _evaluateFunction:@"_Textual.historyIndicatorAdd" withArguments:@[markTemplate]];
	};

	_enqueueBlock(operationBlock);
}

- (void)unmark
{
	[self _evaluateFunction:@"_Textual.historyIndicatorRemove" withArguments:nil];
}

- (void)goToMark
{
	[self _evaluateFunction:@"Textual.scrollToHistoryIndicator" withArguments:nil];
}

#pragma mark -
#pragma mark Reload Scrollback

- (void)appendHistoricMessageFragment:(NSString *)html withLineNumbers:(NSArray<NSString *> *)lineNumbers isReload:(BOOL)isReload
{
	NSParameterAssert(html != nil);

	[self _evaluateFunction:@"_Textual.documentBodyAppendHistoric" withArguments:@[html, lineNumbers, @(isReload)]];
}

/* reloadOldLines: is supposed to be called from inside a queue. */
- (void)reloadOldLines:(NSArray<TVCLogLine *> *)oldLines isReload:(BOOL)isReload
{
	NSParameterAssert(oldLines != nil);

	NSMutableArray<NSString *> *lineNumbers = [NSMutableArray array];

	NSMutableString *patchedAppend = [NSMutableString string];

	NSMutableArray<THOPluginDidPostNewMessageConcreteObject *> *pluginObjects = nil;

	TVCLogLine *previousLine = nil;

	for (TVCLogLine *logLine in oldLines) {
		/* Render result info HTML */
		NSDictionary<NSString *, id> *resultInfo = nil;

		NSString *html = [self renderLogLine:logLine previousLine:previousLine resultInfo:&resultInfo];

		previousLine = logLine;

		if (html == nil) {
			LogToConsoleError("Failed to render log line %{public}@", logLine.description);

			continue;
		}

		[patchedAppend appendString:html];

		/* Record information about rendering */
		NSString *lineNumber = logLine.uniqueIdentifier;

		[lineNumbers addObject:lineNumber];

		/* Add reference to plugin concrete object */
		THOPluginDidPostNewMessageConcreteObject *pluginObject = resultInfo[@"pluginConcreteObject"];

		if (pluginObject) {
			if (pluginObjects == nil) {
				pluginObjects = [NSMutableArray array];
			}

			[pluginObjects addObject:pluginObject];
		}

		/* Record highlights */
		BOOL highlighted = [resultInfo boolForKey:TVCLogRendererResultsKeywordMatchFoundAttribute];

		if (highlighted) {
			@synchronized(self.highlightedLineNumbers) {
				[self.highlightedLineNumbers addObject:lineNumber];
			}
		}
	}

	/* Render the result in WebKit */
	[self appendHistoricMessageFragment:patchedAppend withLineNumbers:lineNumbers isReload:isReload];

	/* Inform plugins of new content */
	for (THOPluginDidPostNewMessageConcreteObject *pluginObject in pluginObjects) {
		pluginObject.isProcessedInBulk = YES;

		[THOPluginDispatcher enqueueDidPostNewMessage:pluginObject];
	}
}

- (void)maybeReloadHistory
{
	if (self.loaded == NO) {
		return;
	}

	if (self.historyLoaded) {
		return;
	}

	[self reloadHistory];
}

- (void)reloadHistory
{
	if (self.terminating) {
		return;
	}

	BOOL firstTimeLoadingHistory = (self.historyLoadedForFirstTime == NO);

	IRCChannel *channel = self.associatedChannel;

	BOOL shouldSkipPreviousSessionHistory =
		(firstTimeLoadingHistory &&
		 [TPCPreferences reloadScrollbackOnLaunch] == NO) ||
		(firstTimeLoadingHistory &&
		 channel.isPrivateMessage &&
		 [TPCPreferences rememberServerListQueryStates] == NO);

	BOOL hasDormantLinesInSession = self.hasDormantLinesInSession;

	if (
		/* 1 */ self.encrypted ||
		/* 2 */ channel.isUtility ||
		/* 3 */ (shouldSkipPreviousSessionHistory && hasDormantLinesInSession == NO))
	{
		self.historyLoadedForFirstTime = YES;

		self.historyLoaded = YES;
		self.hasDormantLinesInSession = NO;

		[self notifyViewFinishedLoadingHistory];

		return;
	} else {
		BOOL lazyLoadHistory = [RZUserDefaults() boolForKey:@"Optimizations -> Load History Lazily"];

		if (lazyLoadHistory && self.visible == NO) {
			return;
		}
	}

	self.reloadingHistory = YES;

	NSTimeInterval sessionStartTimestamp = self.sessionStartTimestamp;

	void (^reloadBlock)(NSArray *) = ^(NSArray<TVCLogLine *> *objects) {
		NSArray<TVCLogLine *> *linesToRender = objects;

		if (shouldSkipPreviousSessionHistory && hasDormantLinesInSession) {
			NSMutableArray<TVCLogLine *> *sessionLines = [NSMutableArray arrayWithCapacity:objects.count];

			for (TVCLogLine *line in objects) {
				if (line.receivedAt.timeIntervalSince1970 >= sessionStartTimestamp) {
					[sessionLines addObject:line];
				}
			}

			linesToRender = sessionLines;
		}

		TVCLogLine *lastLine = linesToRender.lastObject;

		/* Only assign lastLine to self if there is none because
		 if we do it when there is some, then there will be a big
		 cluster fuck of incorrect date changes. */
		if (self.lastLine == nil) {
			self.lastLine = lastLine;
		}

		if (firstTimeLoadingHistory) {
			/* The newest line that really is from a previous session. A conversation
			 that was created and received messages while not visible loads them
			 here too, but they belong to the current session: the "Current Session"
			 marker must not be drawn below them. */
			TVCLogLine *newestPreviousSessionLine = nil;

			for (TVCLogLine *line in linesToRender.reverseObjectEnumerator) {
				if (line.fromCurrentSession == NO) {
					newestPreviousSessionLine = line;

					break;
				}
			}

			self.newestLineNumberFromPreviousSession = newestPreviousSessionLine.uniqueIdentifier;
		}

		[self reloadOldLines:linesToRender isReload:(firstTimeLoadingHistory == NO || hasDormantLinesInSession)];

		self.reloadingHistory = NO;

		self.historyLoaded = YES;
		self.historyLoadedForFirstTime = YES;
		self.hasDormantLinesInSession = NO;

		[self notifyViewFinishedLoadingHistory];

		[self.backingView redrawViewIfNeeded];
	};

	TVCLogControllerPrintingBlock operationBlock = ^(id operation) {
		NSDate *limitToDate = [NSDate dateWithTimeIntervalSince1970:self.viewLoadedTimestamp];

		[TVCLogControllerHistoricLogSharedInstance()
		 fetchEntriesForItem:self.associatedItem
				   ascending:NO
				  fetchLimit:100
				 limitToDate:limitToDate
		 withCompletionBlock:^(NSArray<TVCLogLine *> *objects) {
				if ([operation isCancelled]) {
					return;
				}

				reloadBlock(objects.reverseObjectEnumerator.allObjects);
		 }];
	};

	_enqueueBlockStandalone(operationBlock)
}

- (void)reloadTheme
{
	XRPerformBlockAsynchronouslyOnMainQueue(^{
		[self _reloadTheme];
	});
}

- (void)_reloadTheme
{
	if (self.terminating) {
		return;
	}

	if (self.reloadingTheme) {
		return;
	}

	/* Even if the user has never loaded their history, we force this
	 flag to YES when reloading theme. We do not want history to be
	 displayed as historic when playing it back after a reload. */
	self.historyLoadedForFirstTime = YES;

	self.reloadingTheme = YES;

	[self clearWithReset:NO];

	self.reloadingTheme = NO;
}

- (NSString *)dateIndicatorWithDate:(NSDate *)date
{
	NSParameterAssert(date != nil);

	NSString *dateString = TXFormatDate(date, NSDateFormatterLongStyle, NSDateFormatterNoStyle, NO);

	return dateString;
}

#pragma mark -
#pragma mark Utilities

- (void)jumpToCurrentSession
{
	NSString *lineNumber = self.newestLineNumberFromPreviousSession;

	if (lineNumber == nil) {
		lineNumber = self.oldestLineNumber;
	}

	if (lineNumber == nil) {
		return;
	}

	[self jumpToLine:lineNumber];
}

- (void)jumpToPresent
{
	NSString *lineNumber = self.newestLineNumber;

	if (lineNumber == nil) {
		lineNumber = self.newestLineNumberFromPreviousSession;
	}

	if (lineNumber == nil) {
		return;
	}

	[self jumpToLine:lineNumber];
}

- (void)jumpToLine:(NSString *)lineNumber
{
	[self jumpToLine:lineNumber completionHandler:nil];
}

- (void)jumpToLine:(NSString *)lineNumber completionHandler:(void (^ _Nullable)(BOOL result))completionHandler
{
	NSParameterAssert(lineNumber != nil);

	/* Jumping to line chains callback functions which may take time to load.
	 We do not want invoke the completion handler until we know for certain
	 whether the line was jumped to. We therefore change the completion
	 handler and call it from a bridged function when we are finished. */
	if (completionHandler) {
		[self.jumpToLineCallbacks setObject:completionHandler forKey:lineNumber];
	}

	[self.backingView evaluateFunction:@"Textual.jumpToLine" withArguments:@[lineNumber]];
}

- (void)notifyDidBecomeVisible /* When the view is switched to */
{
	[self ensureBackingViewLoaded];

	[self _evaluateFunction:@"_Textual.notifyDidBecomeVisible" withArguments:nil];

	[self maybeReloadHistory];

	[self.backingView restoreScrollerPosition];

	[self.backingView enableOffScreenUpdates];

	[self.backingView redrawViewIfNeeded];
}

- (void)notifySelectionChanged
{
	[self _evaluateFunction:@"_Textual.notifySelectionChanged" withArguments:@[@(self.selected)]];
}

- (void)notifyDidBecomeHidden
{
	[self _evaluateFunction:@"_Textual.notifyDidBecomeHidden" withArguments:nil];

	[self.backingView saveScrollerPosition];

	[self.backingView disableOffScreenUpdates];
}

- (void)notifyViewFinishedLoadingHistory
{
	[self _evaluateFunction:@"_Textual.viewFinishedLoadingHistory" withArguments:nil];
}

- (void)changeTextSize:(BOOL)bigger
{
	double sizeMultiplier = self.attachedWindow.textSizeMultiplier;

	[self _evaluateFunction:@"Textual.changeTextSizeMultiplier" withArguments:@[@(sizeMultiplier)]];

	[self _evaluateFunction:@"Textual.viewFontSizeChanged" withArguments:@[@(bigger)]];
}

- (void)changeScrollbackLimit
{
	NSUInteger scrollbackLimit = [TPCPreferences scrollbackVisibleLimit];

	[self _evaluateFunction:@"_MessageBuffer.setBufferLimit" withArguments:@[@(scrollbackLimit)]];
}

#pragma mark -
#pragma mark Plugins

- (void)notifyJumpToLine:(NSString *)lineNumber successful:(BOOL)successful scrolledToBottom:(BOOL)scrolledToBottom
{
	NSParameterAssert(lineNumber != nil);

	/* The Objective-C based automatic scroller relies on notifications of
	 bounds and frame changes to know when a WebView scrolls. If the WebView
	 is offscreen, then we have no way to know when a jump occurs because
	 these notifications are not received. To workaround this, the JavaScript
	 passes the scrolledToBottom argument. The Objective-C automatic scroller
	 can then be passed this argument to know whether to perform automatic
	 scrolling when the view becomes visible. */
	if (successful) {
		[self.backingView resetScrollerPositionTo:scrolledToBottom];
	}

	void (^callbackHandler)(BOOL) = [self.jumpToLineCallbacks objectForKey:lineNumber];

	if (callbackHandler == nil) {
		return;
	}

	/* Remove callback handler first incase the callback handler
	 tries to jump to same line number again for some reason. */
	[self.jumpToLineCallbacks removeObjectForKey:lineNumber];

	callbackHandler(successful);
}

- (void)notifyLinesAddedToView:(NSArray<NSString *> *)lineNumbers
{
	NSParameterAssert(lineNumbers != nil);

	if (self.loaded == NO || self.terminating) {
		return;
	}

	self.activeLineCount += lineNumbers.count;

	if ([sharedPluginManager() supportsFeature:THOPluginItemSupportedFeatureNewMessagePostedEvent] == NO) {
		return;
	}

	for (NSString *lineNumber in lineNumbers) {
		[THOPluginDispatcher dequeueDidPostNewMessageWithLineNumber:lineNumber forViewController:self];
	}
}

- (void)notifyLinesRemovedFromView:(NSArray<NSString *> *)lineNumbers
{
	NSParameterAssert(lineNumbers != nil);

	if (self.loaded == NO || self.terminating) {
		return;
	}

	self.activeLineCount -= lineNumbers.count;
}

- (void)notifyHistoricLogWillDeleteLines:(NSArray<NSString *> *)lineNumbers
{
	NSParameterAssert(lineNumbers != nil);

	/* It is possible for this method to be invoked before loaded is YES
	 such as when performing a clear. */
	if (/* self.loaded == NO || */ self.terminating) {
		return;
	}

	@synchronized(self.highlightedLineNumbers) {
		[self.highlightedLineNumbers removeObjectsInArray:lineNumbers];
	}
}

#pragma mark -
#pragma mark Inline Media

- (void)processingInlineMediaPayloadSucceeded:(ICLPayload *)payload
{
	[self _evaluateFunction:@"_InlineMediaLoader.processPayload" withArguments:@[payload.javaScriptObject]];
}

- (void)processingInlineMediaPayload:(ICLPayload *)payload failedWithError:(NSError *)error
{
	LogToConsoleError("Processing request for '%{public}@' at '%{public}@' failed with error: %{public}@",
		payload.uniqueIdentifier, payload.lineNumber, error.localizedDescription);
}

- (void)processInlineMedia:(NSArray<AHHyperlinkScannerResult *> *)mediaLinks atLineNumber:(NSString *)lineNumber
{
	NSParameterAssert(mediaLinks != nil);
	NSParameterAssert(lineNumber != nil);

	if (mediaLinks.count == 0) {
		return;
	}

	/* Unique list */
	NSMutableArray<NSString *> *linksMatched = [NSMutableArray array];

	NSMutableArray<AHHyperlinkScannerResult *> *linksToProcess = [NSMutableArray array];

	for (AHHyperlinkScannerResult *link in mediaLinks) {
		if ([linksMatched containsObject:link.stringValue]) {
			continue;
		}

		[linksToProcess addObject:link];
	}

	[linksToProcess enumerateObjectsUsingBlock:^(AHHyperlinkScannerResult *link, NSUInteger index, BOOL *stop) {
		[self processInlineMediaAtAddress:link.stringValue
					 withUniqueIdentifier:link.uniqueIdentifier
							 atLineNumber:lineNumber
									index:index];
	}];
}

- (void)processInlineMediaAtAddress:(NSString *)address withUniqueIdentifier:(NSString *)uniqueIdentifier atLineNumber:(NSString *)lineNumber index:(NSUInteger)index
{
	NSParameterAssert(address != nil);
	NSParameterAssert(uniqueIdentifier != nil);
	NSParameterAssert(lineNumber != nil);

	IRCTreeItem *associatedItem = self.associatedItem;

	[TVCLogControllerInlineMediaSharedInstance()
			 processAddress:address
	   withUniqueIdentifier:uniqueIdentifier
			   atLineNumber:lineNumber
					  index:index
					forItem:associatedItem];
}

#pragma mark -
#pragma mark Manage Highlights

- (NSUInteger)numberOfLines
{
	return self.activeLineCount;
}

- (BOOL)highlightAvailable:(BOOL)previous
{
	if (self.loaded == NO || self.terminating) {
		return NO;
	}

	@synchronized(self.highlightedLineNumbers) {
		return (self.highlightedLineNumbers.count > 0);
	}
}

- (void)nextHighlight
{
	if (self.loaded == NO || self.terminating) {
		return;
	}

	@synchronized(self.highlightedLineNumbers) {
		if (self.highlightedLineNumbers.count == 0) {
			return;
		}

		if ([self.highlightedLineNumbers containsObject:self.lastVisitedHighlight]) {
			NSUInteger hli_ci = [self.highlightedLineNumbers indexOfObject:self.lastVisitedHighlight];

			if (hli_ci == (self.highlightedLineNumbers.count - 1)) {
				/* Circle around back to the beginning of the list. */
				self.lastVisitedHighlight = self.highlightedLineNumbers[0];
			} else {
				self.lastVisitedHighlight = self.highlightedLineNumbers[(hli_ci + 1)];
			}
		} else {
			self.lastVisitedHighlight = self.highlightedLineNumbers[0];
		}

		[self jumpToLine:self.lastVisitedHighlight];
	}
}

- (void)previousHighlight
{
	if (self.loaded == NO || self.terminating) {
		return;
	}

	@synchronized(self.highlightedLineNumbers) {
		if (self.highlightedLineNumbers.count == 0) {
			return;
		}

		if ([self.highlightedLineNumbers containsObject:self.lastVisitedHighlight]) {
			NSInteger hli_ci = [self.highlightedLineNumbers indexOfObject:self.lastVisitedHighlight];

			if (hli_ci == 0) {
				/* Circle around back to the end of the list. */
				self.lastVisitedHighlight = self.highlightedLineNumbers[(self.highlightedLineNumbers.count - 1)];
			} else {
				self.lastVisitedHighlight = self.highlightedLineNumbers[(hli_ci - 1)];
			}
		} else {
			self.lastVisitedHighlight = self.highlightedLineNumbers[0];
		}

		[self jumpToLine:self.lastVisitedHighlight];
	}
}

- (void)clearWithReset:(BOOL)clearWithReset
{
	if (self.terminating) {
		return;
	}

	[self.printingQueue cancelOperationsForViewController:self];

	if (clearWithReset) {
		[self historicLogResetChannel];
	}

	@synchronized(self.highlightedLineNumbers) {
		[self.highlightedLineNumbers removeAllObjects];
	}

	self.activeLineCount = 0;

	self.lastVisitedHighlight = nil;

	self.oldestLineNumber = nil;
	self.newestLineNumber = nil;

	self.lastLine = nil;

	self.loaded = NO;

	self.reloadingHistory = NO;

	self.historyLoaded = NO;

	if (self.backingView == nil) {
		if (clearWithReset) {
			self.hasDormantLinesInSession = NO;
		}

		return;
	}

	[self loadInitialDocument];
}

- (void)clear
{
	if (self.terminating) {
		return;
	}

	[self clearWithReset:YES];
}

- (void)clearBackingView
{
	if (self.terminating) {
		return;
	}

	[self clearWithReset:YES];
}

#pragma mark -
#pragma mark History

- (void)renderLogLinesBeforeLineNumber:(NSString *)lineNumber maximumNumberOfLines:(NSUInteger)maximumNumberOfLines completionBlock:(void (^)(NSArray<NSDictionary<NSString *, id> *> *))completionBlock
{
	[self _renderLogLinesAfter:NO lineNumber:lineNumber maximumNumberOfLines:maximumNumberOfLines completionBlock:completionBlock];
}

- (void)renderLogLinesAfterLineNumber:(NSString *)lineNumber maximumNumberOfLines:(NSUInteger)maximumNumberOfLines completionBlock:(void (^)(NSArray<NSDictionary<NSString *, id> *> *))completionBlock
{
	[self _renderLogLinesAfter:YES lineNumber:lineNumber maximumNumberOfLines:maximumNumberOfLines completionBlock:completionBlock];
}

- (void)_renderLogLinesAfter:(BOOL)after lineNumber:(NSString *)lineNumber maximumNumberOfLines:(NSUInteger)maximumNumberOfLines completionBlock:(void (^)(NSArray<NSDictionary<NSString *, id> *> *))completionBlock
{
	NSParameterAssert(lineNumber != nil);
	NSParameterAssert(maximumNumberOfLines > 0);
	NSParameterAssert(completionBlock != nil);

	TVCLogControllerPrintingBlock operationBlock = ^(id operation) {
		void (^historicLogCompletionBlock)(NSArray *) = ^(NSArray<TVCLogLine *> *entries) {
			if ([operation isCancelled]) {
				return;
			}

			[self _renderLogLinesAfterLineNumberPostFlight:entries completionBlock:completionBlock];
		};

		if (after == NO) {
			[TVCLogControllerHistoricLogSharedInstance()
			 fetchEntriesForItem:self.associatedItem
		  beforeUniqueIdentifier:lineNumber
					  fetchLimit:maximumNumberOfLines
					 limitToDate:nil
			 withCompletionBlock:historicLogCompletionBlock];
		} else {
			[TVCLogControllerHistoricLogSharedInstance()
			 fetchEntriesForItem:self.associatedItem
		   afterUniqueIdentifier:lineNumber
					  fetchLimit:maximumNumberOfLines
					 limitToDate:nil
			 withCompletionBlock:historicLogCompletionBlock];
		}
	};

	_enqueueBlockStandalone(operationBlock)
}

- (void)renderLogLinesAfterLineNumber:(NSString *)lineNumberAfter beforeLineNumber:(NSString *)lineNumberBefore maximumNumberOfLines:(NSUInteger)maximumNumberOfLines completionBlock:(void (^)(NSArray<NSDictionary<NSString *,id> *> * _Nonnull))completionBlock
{
	NSParameterAssert(lineNumberAfter != nil);
	NSParameterAssert(lineNumberBefore != nil);
	NSParameterAssert(completionBlock != nil);

	TVCLogControllerPrintingBlock operationBlock = ^(id operation) {
		void (^historicLogCompletionBlock)(NSArray *) = ^(NSArray<TVCLogLine *> *entries) {
			if ([operation isCancelled]) {
				return;
			}

			[self _renderLogLinesAfterLineNumberPostFlight:entries completionBlock:completionBlock];
		};

		[TVCLogControllerHistoricLogSharedInstance()
			 fetchEntriesForItem:self.associatedItem
		   afterUniqueIdentifier:lineNumberAfter
		  beforeUniqueIdentifier:lineNumberBefore
					  fetchLimit:maximumNumberOfLines
			 withCompletionBlock:historicLogCompletionBlock];
	};

	_enqueueBlockStandalone(operationBlock)
}

- (void)renderLogLineAtLineNumber:(NSString *)lineNumber numberOfLinesBefore:(NSUInteger)numberOfLinesBefore numberOfLinesAfter:(NSUInteger)numberOfLinesAfter completionBlock:(void (^)(NSArray<NSDictionary<NSString *,id> *> * _Nonnull))completionBlock
{
	NSParameterAssert(lineNumber != nil);
	NSParameterAssert(completionBlock != nil);

	TVCLogControllerPrintingBlock operationBlock = ^(id operation) {
		void (^historicLogCompletionBlock)(NSArray *) = ^(NSArray<TVCLogLine *> *entries) {
			if ([operation isCancelled]) {
				return;
			}

			[self _renderLogLinesAfterLineNumberPostFlight:entries completionBlock:completionBlock];
		};

		[TVCLogControllerHistoricLogSharedInstance()
			 fetchEntriesForItem:self.associatedItem
			withUniqueIdentifier:lineNumber
				beforeFetchLimit:numberOfLinesBefore
				 afterFetchLimit:numberOfLinesAfter
					 limitToDate:nil
			 withCompletionBlock:historicLogCompletionBlock];
	};

	_enqueueBlockStandalone(operationBlock)
}

- (void)_renderLogLinesAfterLineNumberPostFlight:(NSArray<TVCLogLine *> *)logLines completionBlock:(void (^)(NSArray<NSDictionary<NSString *, id> *> *))completionBlock
{
	NSParameterAssert(logLines != nil);
	NSParameterAssert(completionBlock != nil);

	NSMutableArray<NSDictionary<NSString *, id> *> *renderedLogLines = [NSMutableArray arrayWithCapacity:logLines.count];

	NSMutableArray<THOPluginDidPostNewMessageConcreteObject *> *pluginObjects = nil;

	TVCLogLine *previousLine = nil;

	for (TVCLogLine *logLine in logLines) {
		/* Render result info HTML */
		NSDictionary<NSString *, id> *resultInfo = nil;

		NSString *html = [self renderLogLine:logLine previousLine:previousLine resultInfo:&resultInfo];

		previousLine = logLine;

		if (html == nil) {
			LogToConsoleError("Failed to render log line %{public}@", logLine.description);

			continue;
		}

		/* Record information about rendering */
		NSString *lineNumber = logLine.uniqueIdentifier;

		[renderedLogLines addObject:@{
			@"lineNumber" : lineNumber,
			@"html" : html,
			@"timestamp" : @(logLine.receivedAt.timeIntervalSince1970)
		}];

		/* Add reference to plugin concrete object */
		THOPluginDidPostNewMessageConcreteObject *pluginObject = resultInfo[@"pluginConcreteObject"];

		if (pluginObject) {
			if (pluginObjects == nil) {
				pluginObjects = [NSMutableArray array];
			}

			[pluginObjects addObject:pluginObject];
		}
	}

	/* Inform plugins of new content */
	for (THOPluginDidPostNewMessageConcreteObject *pluginObject in pluginObjects) {
		pluginObject.isProcessedInBulk = YES;

		[THOPluginDispatcher enqueueDidPostNewMessage:pluginObject];
	}

	/* Finish */
	completionBlock([renderedLogLines copy]);
}

#pragma mark -
#pragma mark Earlier Lines

- (void)beginInsertingEarlierLines
{
	NSAssert([NSThread isMainThread], @"Call on the main thread");

	TVCLogControllerEarlierLines *earlierLines = [TVCLogControllerEarlierLines new];

	earlierLines.html = [NSMutableArray array];
	earlierLines.lineNumbers = [NSMutableArray array];

	self.earlierLines = earlierLines;
}

- (void)_printEarlierLine:(TVCLogLine *)logLine into:(TVCLogControllerEarlierLines *)earlierLines
{
	TVCLogLine *previousLine = earlierLines.lastLine;

	earlierLines.lastLine = logLine;

	if (logLine.lineType != TVCLogLineTypeDebug) {
		earlierLines.contentLineCount += 1;
	}

	TVCLogControllerPrintingBlock printBlock = ^(id operation) {
		NSDictionary<NSString *, id> *resultInfo = nil;

		NSString *html = [self renderLogLine:logLine previousLine:previousLine resultInfo:&resultInfo];

		if (html == nil) {
			return;
		}

		NSString *lineNumber = logLine.uniqueIdentifier;

		XRPerformBlockAsynchronouslyOnMainQueue(^{
			[earlierLines.html addObject:html];
			[earlierLines.lineNumbers addObject:lineNumber];
		});
	};

	_enqueueBlock(printBlock)
}

- (BOOL)endInsertingEarlierLines
{
	NSAssert([NSThread isMainThread], @"Call on the main thread");

	TVCLogControllerEarlierLines *earlierLines = self.earlierLines;

	if (earlierLines == nil) {
		return NO;
	}

	self.earlierLines = nil;

	if (earlierLines.contentLineCount == 0) {
		return NO;
	}

	/* Runs after the lines printed above (operations for a view are chained),
	 and its main queue block after theirs. */
	TVCLogControllerPrintingBlock insertBlock = ^(id operation) {
		XRPerformBlockAsynchronouslyOnMainQueue(^{
			if (self.terminating || self.backingView == nil || earlierLines.html.count == 0) {
				return;
			}

			[self _evaluateFunction:@"SiliconIRCv3.insertEarlierLines"
					  withArguments:@[[earlierLines.html componentsJoinedByString:@""], [earlierLines.lineNumbers copy]]];
		});
	};

	_enqueueBlock(insertBlock)

	return YES;
}

- (void)oldestLineReferenceWithCompletionHandler:(void (^)(NSString * _Nullable messageIdentifier, NSDate * _Nullable date))completionHandler
{
	NSParameterAssert(completionHandler != nil);

	if (self.backingView == nil) {
		completionHandler(nil, nil);

		return;
	}

	[self.backingView arrayByEvaluatingFunction:@"SiliconIRCv3.oldestLineReference" completionHandler:^(NSArray * _Nullable result) {
		NSString *messageIdentifier = nil;
		NSDate *date = nil;

		if (result.count == 2) {
			if ([result[0] isKindOfClass:[NSString class]] && [result[0] length] > 0) {
				messageIdentifier = result[0];
			}

			if ([result[1] isKindOfClass:[NSString class]] && [result[1] doubleValue] > 0) {
				date = [NSDate dateWithTimeIntervalSince1970:[result[1] doubleValue]];
			}
		}

		completionHandler(messageIdentifier, date);
	}];
}

#pragma mark -
#pragma mark Print

- (void)print:(TVCLogLine *)logLine
{
	[self print:logLine completionBlock:NULL];
}

- (void)print:(TVCLogLine *)logLine completionBlock:(nullable TVCLogControllerPrintOperationCompletionBlock)completionBlock
{
	NSParameterAssert(logLine != nil);

	if (self.terminating) {
		return;
	}

	if ([logLine isKindOfClass:[TVCLogLineMutable class]]) {
		logLine = [logLine copy];
	}

	/* Earlier lines go above everything: they neither use nor change the
	 last line of the view, and are dropped if the view is not loaded. */
	TVCLogControllerEarlierLines *earlierLines = self.earlierLines;

	if (earlierLines) {
		if (self.backingView == nil) {
			return;
		}

		[self _printEarlierLine:logLine into:earlierLines];

		return;
	}

	TVCLogLine *previousLine = self.lastLine;

	self.lastLine = logLine;

	BOOL requiresMaterializedView = (self.encrypted || self.associatedChannel.isUtility);

	if (requiresMaterializedView && self.backingView == nil) {
		XRPerformBlockSynchronouslyOnMainQueue(^{
			[self ensureBackingViewLoaded];
		});
	}

	if (self.backingView == nil && requiresMaterializedView == NO) {
		dispatch_async(TVCLogControllerDormantPrintQueue(), ^{
			if (self.terminating) {
				return;
			}

			NSDictionary<NSString *, id> *resultInfo = nil;

			NSString *html = [self renderLogLine:logLine previousLine:previousLine resultInfo:&resultInfo];

			if (html == nil) {
				LogToConsoleError("Failed to render dormant log line %{public}@", logLine.description);

				return;
			}

			NSString *lineNumber = logLine.uniqueIdentifier;
			NSSet<IRCChannelUser *> *listOfUsers = resultInfo[TVCLogRendererResultsListOfUsersFoundAttribute];
			BOOL processInlineMedia = [resultInfo boolForKey:@"processInlineMedia"];
			BOOL highlighted = [resultInfo boolForKey:TVCLogRendererResultsKeywordMatchFoundAttribute];
			THOPluginDidPostNewMessageConcreteObject *pluginObject = resultInfo[@"pluginConcreteObject"];

			XRPerformBlockAsynchronouslyOnMainQueue(^{
				if (self.terminating) {
					return;
				}

				if (self.oldestLineNumber == nil) {
					self.oldestLineNumber = lineNumber;
				}

				self.newestLineNumber = lineNumber;

				IRCClient *client = self.associatedClient;
				IRCChannel *channel = self.associatedChannel;

				if (highlighted) {
					@synchronized(self.highlightedLineNumbers) {
						[self.highlightedLineNumbers addObject:lineNumber];
					}

					[client cacheHighlightInChannel:channel withLogLine:logLine];
				}

				if (pluginObject) {
					[THOPluginDispatcher enqueueDidPostNewMessage:pluginObject];
				}

				[TVCLogControllerHistoricLogSharedInstance() writeNewEntryWithLogLine:logLine forItem:self.associatedItem];

				self.hasDormantLinesInSession = YES;

				if (self.backingView != nil && self.loaded && self.historyLoaded) {
					[self appendToDocumentBody:html withLineNumbers:@[lineNumber]];

					if (processInlineMedia) {
						NSArray<AHHyperlinkScannerResult *> *listOfLinks = resultInfo[TVCLogRendererResultsListOfLinksInBodyAttribute];

						[self processInlineMedia:listOfLinks atLineNumber:lineNumber];
					}

					[self.backingView redrawViewIfNeeded];
				}

				if (logLine.memberType == TVCLogLineMemberTypeLocalUser) {
					[listOfUsers.allObjects makeObjectsPerformSelector:@selector(outgoingConversation)];
				} else {
					[listOfUsers.allObjects makeObjectsPerformSelector:@selector(conversation)];
				}

				if (completionBlock == nil) {
					return;
				}

				TVCLogControllerPrintOperationContext *contextObject =
				[TVCLogControllerPrintOperationContext new];

				contextObject.client = client;
				contextObject.channel = channel;
				contextObject.highlight = highlighted;
				contextObject.logLine = logLine;
				contextObject.lineNumber = lineNumber;

				completionBlock(contextObject);
			});
		});

		return;
	}

	TVCLogControllerPrintingBlock printBlock = ^(id operation) {
		NSDictionary<NSString *, id> *resultInfo = nil;

		NSString *html = [self renderLogLine:logLine previousLine:previousLine resultInfo:&resultInfo];

		if (html == nil) {
			LogToConsoleError("Failed to render log line %{public}@", logLine.description);

			return;
		}

		NSString *lineNumber = logLine.uniqueIdentifier;

		NSSet<IRCChannelUser *> *listOfUsers = resultInfo[TVCLogRendererResultsListOfUsersFoundAttribute];

		BOOL processInlineMedia = [resultInfo boolForKey:@"processInlineMedia"];

		BOOL highlighted = [resultInfo boolForKey:TVCLogRendererResultsKeywordMatchFoundAttribute];

		THOPluginDidPostNewMessageConcreteObject *pluginObject = resultInfo[@"pluginConcreteObject"];

		XRPerformBlockAsynchronouslyOnMainQueue(^{
			if (self.terminating) {
				return;
			}

			if (self.oldestLineNumber == nil) {
				self.oldestLineNumber = lineNumber;
			}

			self.newestLineNumber = lineNumber;

			IRCClient *client = self.associatedClient;
			IRCChannel *channel = self.associatedChannel;

			if (highlighted) {
				@synchronized(self.highlightedLineNumbers) {
					[self.highlightedLineNumbers addObject:lineNumber];
				}

				[client cacheHighlightInChannel:channel withLogLine:logLine];
			}

			if (pluginObject) {
				[THOPluginDispatcher enqueueDidPostNewMessage:resultInfo[@"pluginConcreteObject"]];
			}

			[self appendToDocumentBody:html withLineNumbers:@[lineNumber]];

			/* TODO: Modify logic of inline media to only truly
			 process images if the line is in fact on the WebView. */
			/* Begin processing inline media */
			/* We go through the inline media list here and pass to the loader now so
			 that we know the links have hit the WebView before we even try loading them. */
			if (processInlineMedia) {
				NSArray<AHHyperlinkScannerResult *> *listOfLinks = resultInfo[TVCLogRendererResultsListOfLinksInBodyAttribute];

				[self processInlineMedia:listOfLinks atLineNumber:lineNumber];
			}

			/* Log this log line */
			/* If the channel is encrypted, then we refuse to write to
			 the actual historic log so there is no trace of the chatter
			 on the disk in the form of an unencrypted cache file. */
			/* Doing it this way does break the ability to reload chatter
			 in the view as well as playback on restart, but the added
			 security can be seen as a bonus. */
			if (self.encrypted == NO) {
				[TVCLogControllerHistoricLogSharedInstance() writeNewEntryWithLogLine:logLine forItem:self.associatedItem];
			}

			/* Redraw view if needed */
			[self.backingView redrawViewIfNeeded];

			/* Using information provided by conversation tracking we can update 
			 our internal array of favored nicknames for nick completion. */
			if (logLine.memberType == TVCLogLineMemberTypeLocalUser) {
				[listOfUsers.allObjects makeObjectsPerformSelector:@selector(outgoingConversation)];
			} else {
				[listOfUsers.allObjects makeObjectsPerformSelector:@selector(conversation)];
			}

			if (completionBlock == nil) {
				return;
			}

			 TVCLogControllerPrintOperationContext *contextObject =
			[TVCLogControllerPrintOperationContext new];

			contextObject.client = client;
			contextObject.channel = channel;
			contextObject.highlight = highlighted;
			contextObject.logLine = logLine;
			contextObject.lineNumber = lineNumber;

			completionBlock(contextObject);
		});
	};

	_enqueueBlock(printBlock)
}

- (nullable NSString *)renderLogLine:(TVCLogLine *)logLine
					previousLine:(nullable TVCLogLine *)previousLine
					  resultInfo:(NSDictionary<NSString *, id> ** _Nullable)resultInfo
{
	NSParameterAssert(logLine != nil);

	// ************************************************************************** /

	TVCLogLineType lineType = logLine.lineType;

	NSString *lineTypeString = logLine.lineTypeString;

	BOOL renderLinks = ([[TLOLinkParser bannedLineTypes] containsObject:lineTypeString] == NO);

	NSMutableDictionary<NSString *, id> *rendererAttributes = [NSMutableDictionary dictionary];

	if (logLine.rendererAttributes != nil) {
		[rendererAttributes addEntriesFromDictionary:logLine.rendererAttributes];
	}

	[rendererAttributes maybeSetObject:logLine.excludeKeywords forKey:TVCLogRendererConfigurationExcludedKeywordsAttribute];
	[rendererAttributes maybeSetObject:logLine.highlightKeywords forKey:TVCLogRendererConfigurationHighlightKeywordsAttribute];

	[rendererAttributes setBool:renderLinks forKey:TVCLogRendererConfigurationRenderLinksAttribute];

	[rendererAttributes setUnsignedInteger:logLine.lineType forKey:TVCLogRendererConfigurationLineTypeAttribute];
	[rendererAttributes setUnsignedInteger:logLine.memberType forKey:TVCLogRendererConfigurationMemberTypeAttribute];

	NSDictionary<NSString *, id> *rendererResults = nil;

	NSString *renderedBody =
	[TVCLogRenderer renderBody:logLine.messageBody
			 forViewController:self
				withAttributes:rendererAttributes
					resultInfo:&rendererResults];

	if (renderedBody == nil) {
		return nil;
	}

	NSMutableDictionary<NSString *, id> *resultInfoTemp = nil;

	if (resultInfo) {
		resultInfoTemp = [rendererResults mutableCopy];
	}

	BOOL highlighted = [rendererResults boolForKey:TVCLogRendererResultsKeywordMatchFoundAttribute];

	BOOL inlineMedia =
		(self.inlineMediaEnabledForView &&
		 (lineType == TVCLogLineTypePrivateMessage || lineType == TVCLogLineTypeAction));

	NSString *lineNumber = logLine.uniqueIdentifier;

	NSDate *receivedAt = logLine.receivedAt;

	BOOL startsNewSession = (previousLine != nil && previousLine.sessionIdentifier != logLine.sessionIdentifier);

	BOOL groupedWithPrevious = TVCLogLineShouldGroupWithPreviousLine(logLine,
														  previousLine,
														  highlighted,
														  startsNewSession);

	// ************************************************************************** /

	NSMutableDictionary<NSString *, id> *pathAttributes = [NSMutableDictionary new];

	pathAttributes[@"activeStyleAbsolutePath"] = self.baseURL.path;

	pathAttributes[@"applicationResourcePath"] = [TPCPathInfo applicationResources];

	NSMutableDictionary<NSString *, id> *templateAttributes = [pathAttributes mutableCopy];

	// ---- //

	templateAttributes[@"timestamp"] = @(receivedAt.timeIntervalSince1970);

	templateAttributes[@"formattedTimestamp"] = logLine.formattedTimestamp;
	templateAttributes[@"compactTimestamp"] = (TXFormattedTimestamp(receivedAt, @"%H:%M") ?: @"");

	templateAttributes[@"localizedTimestamp"] = TXFormatDateLongStyle(receivedAt, NO);

	// ---- //

	NSString *nickname = [logLine formattedNicknameInChannel:self.associatedChannel];

	if (nickname.length == 0) {
		templateAttributes[@"isNicknameAvailable"] = @(NO);
	} else {
		templateAttributes[@"isNicknameAvailable"] = @(YES);

		templateAttributes[@"nicknameColorStyle"] = logLine.nicknameColorStyle;
		templateAttributes[@"nicknameColorStyleOverride"] = @(logLine.nicknameColorStyleOverride);

		templateAttributes[@"nicknameColorHashingEnabled"] = @([TPCPreferences disableNicknameColorHashing] == NO);

		templateAttributes[@"formattedNickname"] = nickname.trim;

		templateAttributes[@"nickname"]	= logLine.nickname;
		templateAttributes[@"nicknameType"]	= logLine.memberTypeString;
	}

	// ---- //

	templateAttributes[@"lineType"] = lineTypeString;

	templateAttributes[@"command"] = logLine.command;
	templateAttributes[@"rawCommand"] = logLine.command; // Legacy key

	// ---- //

	NSString *classAttribute = nil;

	if (lineType == TVCLogLineTypePrivateMessage || lineType == TVCLogLineTypeAction || lineType == TVCLogLineTypeNotice) {
		classAttribute = @"text";
	} else {
		classAttribute = @"event";
	}

	if ([logLine.rendererAttributes boolForKey:TVCLogRendererConfigurationServerHistoryAttribute]) {
		classAttribute = [classAttribute stringByAppendingString:@" silicon-server-history"];
	}

	templateAttributes[@"lineClassAttribute"] = classAttribute;
	templateAttributes[@"isGroupedWithPrevious"] = @(groupedWithPrevious);

	// ---- //

	if (highlighted) {
		templateAttributes[@"highlightAttribute"] = @"true";
	} else {
		templateAttributes[@"highlightAttribute"] = @"false";
	}

	// ---- //

	templateAttributes[@"message"] = logLine.messageBody;

	templateAttributes[@"formattedMessage"]	= renderedBody;

	templateAttributes[@"isHighlight"] = @(highlighted);

	templateAttributes[@"isRemoteMessage"] = @(logLine.memberType == TVCLogLineMemberTypeNormal);

	// ---- //

	if (logLine.isEncrypted) {
		templateAttributes[@"isEncrypted"] = @(YES);

		/* Rendered here, not as a {{> partial}}: a partial is looked up only next to
		 the template that includes it, so a style that customizes the padlock but
		 not the whole message template never had its padlock shown. The theme
		 looks in the style first and then in the default templates. */
		GRMustacheTemplate *lockTemplate = [theme() templateWithName:@"encryptedMessageLock"];

		if (lockTemplate) {
			NSString *lockHTML = [TVCLogRenderer renderTemplate:lockTemplate attributes:pathAttributes];

			if (lockHTML) {
				templateAttributes[@"encryptedMessageLockTemplate"] = lockHTML;
			}
		}
	}

	// ---- //

	NSString *serverName = self.associatedClient.networkNameAlt;

	if (serverName) {
		templateAttributes[@"configuredServerName"] = serverName;
	}

	// ---- //

	templateAttributes[@"inlineMediaEnabled"] = @(inlineMedia);

	templateAttributes[@"lineNumber"] = lineNumber;

	if (logLine.messageIdentifier.length > 0) {
		templateAttributes[@"messageIdentifier"] = logLine.messageIdentifier;
	}

	if (logLine.replyToMessageIdentifier.length > 0) {
		templateAttributes[@"replyToMessageIdentifier"] = logLine.replyToMessageIdentifier;
	}

	if (logLine.unsentToken.length > 0) {
		templateAttributes[@"unsentToken"] = logLine.unsentToken;
	}

	templateAttributes[@"lineRenderTime"] = @([NSDate timeIntervalSince1970]);

	// ---- //

	if (logLine.isFirstForDay && [TPCPreferences showDateChanges]) {
		templateAttributes[@"showDateIndicator"] = @(YES);

		templateAttributes[@"dateIndicatorMessage"] = [self dateIndicatorWithDate:receivedAt];
	}

	if ([lineNumber isEqualToString:self.newestLineNumberFromPreviousSession]) {
		templateAttributes[@"showSessionIndicator"] = @(YES);

		templateAttributes[@"sessionIndicatorMessage"] = TXTLS(@"TVCMainWindow[4yo-mk]");
	}

	// ************************************************************************** /

	if (resultInfoTemp) {
		resultInfoTemp[@"processInlineMedia"] = @(inlineMedia);

		if ([sharedPluginManager() supportsFeature:THOPluginItemSupportedFeatureNewMessagePostedEvent]) {
			NSArray<AHHyperlinkScannerResult *> *listOfLinks = rendererResults[TVCLogRendererResultsListOfLinksInBodyAttribute];

			 THOPluginDidPostNewMessageConcreteObject *pluginConcreteObject =
			[THOPluginDidPostNewMessageConcreteObject new];

			pluginConcreteObject.keywordMatchFound = highlighted;

			pluginConcreteObject.lineType = lineType;
			pluginConcreteObject.memberType = logLine.memberType;

			pluginConcreteObject.senderNickname = logLine.nickname;

			pluginConcreteObject.receivedAt = receivedAt;

			pluginConcreteObject.lineNumber = lineNumber;

			pluginConcreteObject.messageContents = rendererResults[TVCLogRendererResultsOriginalBodyWithoutEffectsAttribute];

			pluginConcreteObject.listOfHyperlinks = listOfLinks;

			pluginConcreteObject.listOfUsers = rendererResults[TVCLogRendererResultsListOfUsersFoundAttribute];

			resultInfoTemp[@"pluginConcreteObject"] = pluginConcreteObject;
		}
	}

	// ************************************************************************** /

	if ( resultInfo) {
		*resultInfo = [resultInfoTemp copy];
	}

	// ************************************************************************** /

	GRMustacheTemplate *template = [theme() templateWithLineType:lineType];

	NSString *html = [TVCLogRenderer renderTemplate:template attributes:templateAttributes];

	return html;
}

#pragma mark -
#pragma mark Initial Document

- (BOOL)usesCustomScrollers
{
	NSScrollerStyle preferredScrollerStyle = [NSScroller preferredScrollerStyle];

	BOOL onlyShowDuringScrolling = (preferredScrollerStyle == NSScrollerStyleOverlay);

	BOOL usesCustomScrollers = [TPCPreferences themeChannelViewUsesCustomScrollers];

	return (onlyShowDuringScrolling == NO && usesCustomScrollers);
}

- (nullable NSString *)initialDocument
{
	NSMutableDictionary *templateTokens = [self generateOverrideStyle];

	templateTokens[@"applicationResourcePath"] = [TPCPathInfo applicationResources];

	templateTokens[@"applicationTemplatesPath"] = theme().applicationTemplateRepositoryPath;

	templateTokens[@"activeStyleAbsolutePath"] = self.baseURL.path;

	templateTokens[@"activeStyleCSSFiles"] = theme().temporaryCSSFilePaths;
	templateTokens[@"activeStyleJSFiles"] = theme().temporaryJSFilePaths;

	templateTokens[@"cacheToken"] = themeController().cacheToken;

	templateTokens[@"configuredServerName"] = self.associatedClient.networkNameAlt;

	templateTokens[@"isReloadingStyle"] = @(self.reloadingTheme);

	templateTokens[@"operatingSystemVersion"] = [XRSystemInformation systemStandardVersion];

	if ([TPCPreferences messagePresentationStyle] == TVCLogMessagePresentationStyleChat) {
		templateTokens[@"messagePresentationStyleToken"] = @"chat";
	} else {
		templateTokens[@"messagePresentationStyleToken"] = @"classic";
	}

	TVCMainWindowAppearance *appearance = self.attachedWindow.userInterfaceObjects;

	templateTokens[@"appearanceDescription"] = appearance.shortAppearanceDescription;
	templateTokens[@"sidebarInversionIsEnabled"] = @(appearance.isDarkAppearance);

	templateTokens[@"userConfiguredTextEncoding"] = [NSString charsetRepFromStringEncoding:self.associatedClient.config.primaryEncoding];

	templateTokens[@"userStyleSheetRules"] = [TPCPreferences themeUserStyleSheetRules];

	templateTokens[@"usesCustomScrollers"] = @([self usesCustomScrollers]);

	IRCChannel *channel = self.associatedChannel;

	if (channel) {
		templateTokens[@"isChannelView"] = @(channel.isChannel);
		templateTokens[@"isPrivateMessageView"] = @(channel.isPrivateMessage);
		templateTokens[@"isUtilityView"] = @(channel.isUtility);

		templateTokens[@"channelName"] = channel.name;

		templateTokens[@"viewTypeToken"] = channel.channelTypeString;
	} else {
		templateTokens[@"viewTypeToken"] = @"server";
	}

	if ([TPCPreferences rightToLeftFormatting]) {
		templateTokens[@"textDirectionToken"] = @"rtl";
	} else {
		templateTokens[@"textDirectionToken"] = @"ltr";
	}

	if ([themeSettings() underlyingWindowColorIsDark]) {
		templateTokens[@"appearanceToken"] = @"dark";
	} else {
		templateTokens[@"appearanceToken"] = @"light";
	}

	return [TVCLogRenderer renderTemplateNamed:@"baseLayout" attributes:templateTokens];
}

- (NSMutableDictionary<NSString *, id> *)generateOverrideStyle
{
	NSMutableDictionary<NSString *, id> *templateTokens = [NSMutableDictionary dictionary];

	// ---- //

	NSFont *channelFont = themeSettings().themeChannelViewFont;

	if (channelFont == nil) {
		channelFont = [TPCPreferences themeChannelViewFont];
	}

	templateTokens[@"userConfiguredFontName"] =   channelFont.fontName;
	templateTokens[@"userConfiguredFontSize"] = @(channelFont.pointSize * (72.0 / 96.0));

	// ---- //

	double indentOffset = themeSettings().indentationOffset;

	if (round(indentOffset) < 0.0 || [TPCPreferences rightToLeftFormatting]) {
		templateTokens[@"nicknameIndentationAvailable"] = @(NO);
	} else {
		templateTokens[@"nicknameIndentationAvailable"] = @(YES);

		NSString *timeFormat = themeSettings().themeTimestampFormat;

		if (timeFormat == nil) {
			timeFormat = [TPCPreferences themeTimestampFormat];
		}

		NSString *time = TXFormattedTimestamp([NSDate date], timeFormat);

		NSSize textSize = [time sizeWithAttributes:@{NSFontAttributeName : channelFont}];

		templateTokens[@"predefinedTimestampWidth"] = @(textSize.width + indentOffset);
	}

	// ---- //

	return templateTokens;
}

#pragma mark -
#pragma mark LogView Delegate

- (void)logViewWebViewFinishedLoading
{
	if (self.loaded == NO) {
		self.loaded = YES;
	} else {
		return;
	}

	self.viewLoadedTimestamp = [NSDate timeIntervalSince1970];

	IRCChannel *channel = self.associatedChannel;

	NSString *viewType = nil;

	if (channel) {
		viewType = channel.channelTypeString;
	} else {
		viewType = @"server";
	}

	[self _evaluateFunction:@"Textual.viewInitiated" withArguments:@[
		 NSDictionaryNilValue(viewType),
		 NSDictionaryNilValue(self.associatedClient.uniqueIdentifier),
		 NSDictionaryNilValue(channel.uniqueIdentifier),
		 NSDictionaryNilValue(channel.name)
	]];

	double textSizeMultiplier = self.attachedWindow.textSizeMultiplier;

	NSUInteger scrollbackLimit = [TPCPreferences scrollbackVisibleLimit];

	[self _evaluateFunction:@"_Textual.viewFinishedLoading"
			  withArguments:
	 @[
		  @{
			  @"selected" : @(self.selected),
			  @"visible" : @(self.visible),
			  @"reloadingTheme" : @(self.reloadingTheme), // TODO: Fix this always being false
			  @"textSizeMultiplier" : @(textSizeMultiplier),
			  @"scrollbackLimit" : @(scrollbackLimit)
		  }
	  ]];

	[self setInitialTopic];

	[self reloadHistory];

	[self syncIRCv3InteractionState];

	[RZNotificationCenter() postNotificationName:TVCLogControllerViewFinishedLoadingNotification object:self];

	[self.printingQueue updateReadinessState:self];
}

- (void)syncIRCv3InteractionState
{
	if (self.terminating || self.backingView == nil) {
		return;
	}

	IRCClient *client = self.associatedClient;
	IRCChannel *channel = self.associatedChannel;

	BOOL enabled = (client != nil && channel != nil && [client supportsIRCv3RepliesAndReactionsForChannel:channel]);

	[self evaluateFunction:@"SiliconIRCv3.setEnabled" withArguments:@[@(enabled)]];

	BOOL redactionEnabled = (enabled && [client supportsIRCv3MessageRedactionForChannel:channel]);

	[self evaluateFunction:@"SiliconIRCv3.setRedactionEnabled" withArguments:@[@(redactionEnabled)]];

	if (client != nil && channel != nil) {
		[client syncIRCv3ProfilesForChannel:channel];
		[client syncIRCv3RedactionsForChannel:channel];
	}

	if (enabled) {
		NSArray<NSString *> *trackedIds = [client trackedReactionMessageIdentifiersInChannel:channel];

		for (NSString *messageIdentifier in trackedIds) {
			NSArray<NSDictionary<NSString *, id> *> *reactions =
				[client serializedReactionsForMessageIdentifier:messageIdentifier inChannel:channel];

			if (reactions.count > 0) {
				[self evaluateFunction:@"SiliconIRCv3.updateReactions" withArguments:@[messageIdentifier, reactions]];
			}
		}
	}
}

- (void)updateReactions:(NSArray<NSDictionary<NSString *, id> *> *)reactions forMessageIdentifier:(NSString *)messageIdentifier
{
	NSParameterAssert(reactions != nil);
	NSParameterAssert(messageIdentifier != nil);

	if (self.terminating || self.backingView == nil || messageIdentifier.length == 0) {
		return;
	}

	[self evaluateFunction:@"SiliconIRCv3.updateReactions" withArguments:@[messageIdentifier, reactions]];
}

- (void)updateIRCv3Profile:(NSDictionary<NSString *, id> *)profile
{
	NSParameterAssert(profile != nil);

	if (self.terminating || self.backingView == nil) {
		return;
	}

	[self evaluateFunction:@"SiliconIRCv3.updateProfile" withArguments:@[profile]];
}

- (void)markIRCv3MessageRedacted:(NSString *)messageIdentifier redactedBy:(nullable NSString *)redactedBy reason:(nullable NSString *)reason
{
	NSParameterAssert(messageIdentifier != nil);

	if (self.terminating || self.backingView == nil || messageIdentifier.length == 0) {
		return;
	}

	[self evaluateFunction:@"SiliconIRCv3.markRedacted"
			 withArguments:@[messageIdentifier, (redactedBy ?: [NSNull null]), (reason ?: [NSNull null])]];
}

- (void)jumpToMessageIdentifier:(NSString *)messageIdentifier
{
	NSParameterAssert(messageIdentifier != nil);

	if (self.terminating || self.backingView == nil || messageIdentifier.length == 0) {
		return;
	}

	[self evaluateFunction:@"SiliconIRCv3.jumpToMessage" withArguments:@[messageIdentifier]];
}

- (void)markUnsentMessageResolvedForToken:(NSString *)token
{
	if (self.terminating || self.viewIsLoaded == NO || token.length == 0) {
		return;
	}

	[self evaluateFunction:@"SiliconIRCv3.markUnsentResolved" withArguments:@[token]];
}

- (void)performIRCv3KeyboardNavigationCommand:(NSString *)command
{
	if (self.terminating || self.viewIsLoaded == NO || command.length == 0) {
		return;
	}

	[self evaluateFunction:@"SiliconIRCv3.keyboardCommand" withArguments:@[command]];
}

- (void)clearIRCv3KeyboardFocus
{
	if (self.terminating || self.viewIsLoaded == NO) {
		return;
	}

	[self evaluateFunction:@"SiliconIRCv3.clearKeyboardFocus" withArguments:@[]];
}

- (void)logViewWebViewClosedUnexpectedly
{
	if (self.terminating) {
		return;
	}

	if (self.visible == NO && self.encrypted == NO && self.associatedChannel.isUtility == NO) {
		TVCLogControllerRemoveFromPool(self);

		[self evictBackingViewForMemoryManagement];

		return;
	}

	NSTimeInterval backoffInterval = 0.0;

	TVCLogViewTerminationRecoveryAction action =
	[TVCLogControllerSharedViewPoolPolicy() recordProcessTerminationAtTimestamp:[NSDate timeIntervalSince1970]
																backoffInterval:&backoffInterval];

	if (action == TVCLogViewTerminationRecoveryActionCooldown) {
		LogToConsoleError("WebContent process terminated repeatedly for %{public}@; pausing automatic reload to avoid a termination loop", self.uniqueIdentifier);

		return;
	}

	self.historyLoadedForFirstTime = YES;

	if (action == TVCLogViewTerminationRecoveryActionReloadImmediate || backoffInterval <= 0.0) {
		[self clearWithReset:NO];

		return;
	}

	LogToConsoleInfo("Scheduling WebView recovery for %{public}@ in %.1f seconds", self.uniqueIdentifier, backoffInterval);

	__weak typeof(self) weakSelf = self;

	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(backoffInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		__strong typeof(weakSelf) strongSelf = weakSelf;

		if (strongSelf == nil || strongSelf.terminating || strongSelf.backingView == nil) {
			return;
		}

		[strongSelf clearWithReset:NO];
	});
}

- (void)logViewWebViewKeyDown:(NSEvent *)e
{
	[self.attachedWindow redirectKeyDown:e];
}

- (void)logViewWebViewReceivedDropWithFile:(NSString *)filename
{
	[menuController() memberSendDroppedFilesToSelectedChannel:@[filename]];
}

@end

#pragma mark -

@implementation TVCLogControllerPrintOperationContext
@end

NS_ASSUME_NONNULL_END
