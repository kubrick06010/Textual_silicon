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

#import "TXMasterController.h"
#import "TXMenuControllerPrivate.h"
#import "IRCChannel.h"
#import "IRCClientPrivate.h"
#import "IRCv3Core.h"
#import "TDCAlert.h"
#import "TLOLocalization.h"
#import "TLOpenLink.h"
#import "TPCPreferencesLocal.h"
#import "TPCThemeController.h"
#import "TVCLogController.h"
#import "TVCLogViewPrivate.h"
#import "TVCLogPolicyPrivate.h"
#import "TVCMainWindow.h"

NS_ASSUME_NONNULL_BEGIN

/* Specific menu items are gathered and inserted at specific locations */
#define _WebKit2MenuItemTagInspectElement			57
#define _WebKit2MenuItemTagLookupInDictionary		22
#define _WebKit2MenuItemTagSearchWithGoogle			21

@implementation TVCLogPolicy

- (NSArray<NSMenuItem *> *)constructContextMenuItemsForWebView:(TVCLogView *)webView defaultMenuItems:(NSArray<NSMenuItem *> *)defaultMenuItems
{
	TVCLogController *viewController = webView.viewController;

	IRCv3ReplyDraft *contextMessageDraft = self.contextMessageDraft;
	self.contextMessageDraft = nil;

	NSMutableArray<NSMenuItem *> *menuItems = [NSMutableArray array];

	if (self.anchorURL)
	{
		NSMenu *urlMenu = menuController().channelViewURLMenu;

		for (NSMenuItem *item in urlMenu.itemArray) {
			NSMenuItem *newItem = [item copy];

			[newItem setUserInfo:self.anchorURL recursively:YES];

			[menuItems addObject:newItem];
		}

		self.anchorURL = nil;
	}
	else if (self.nickname)
	{
		if (viewController.associatedChannel == nil ||
			viewController.associatedChannel.isUtility)
		{
			NSMenuItem *noActionMenuItem =
			[[NSMenuItem alloc] initWithTitle:TXTLS(@"BasicLanguage[7kc-mo]")
									   action:nil
								keyEquivalent:@""];

			[menuItems addObject:noActionMenuItem];
		} else {
			NSMenu *memberMenu = menuController().userControlMenu;

			for (NSMenuItem *item in memberMenu.itemArray) {
				NSMenuItem *newItem = [item copy];

				[newItem setUserInfo:self.nickname recursively:YES];

				[menuItems addObject:newItem];
			}

			[menuItems addObject:[NSMenuItem separatorItem]];

			NSMenuItem *searchByNickItem =
			[NSMenuItem menuItemWithTitle:[NSString stringWithFormat:@"Search Messages by %@", self.nickname]
								   target:self
								   action:@selector(searchMessagesByNickname:)];
			searchByNickItem.representedObject = [self.nickname copy];

			[menuItems addObject:searchByNickItem];
		}

		self.nickname = nil;
	}
	else if (self.channelName)
	{
		NSMenu *chanMenu = menuController().channelViewChannelNameMenu;

		for (NSMenuItem *item in chanMenu.itemArray) {
			NSMenuItem *newItem = [item copy];

			[newItem setUserInfo:self.channelName recursively:YES];

			[menuItems addObject:newItem];
		}

		self.channelName = nil;
	}
	else
	{
		IRCClient *associatedClient = viewController.associatedClient;
		IRCChannel *associatedChannel = viewController.associatedChannel;

		if (contextMessageDraft != nil &&
			associatedClient != nil &&
			associatedChannel != nil &&
			[associatedClient supportsIRCv3RepliesAndReactionsForChannel:associatedChannel])
		{
			NSString *replyTitle = (contextMessageDraft.senderNickname.length > 0)
				? [NSString stringWithFormat:@"Reply to %@", contextMessageDraft.senderNickname]
				: @"Reply to Message";

			NSMenuItem *replyItem =
			[NSMenuItem menuItemWithTitle:replyTitle
								   target:self
								   action:@selector(replyToContextMessage:)];

			replyItem.representedObject = @{
				@"client" : associatedClient,
				@"channel" : associatedChannel,
				@"draft" : contextMessageDraft
			};

			[menuItems addObject:replyItem];

			NSMenu *reactSubmenu = [[NSMenu alloc] initWithTitle:TXLocalizationNotNeeded(@"React")];
			NSArray<NSString *> *quickReactions = @[@"\U0001F44D", @"\u2764\uFE0F", @"\U0001F602", @"\U0001F440", @"\U0001F389", @"\U0001F680"];

			for (NSString *emoji in quickReactions) {
				NSMenuItem *emojiItem =
				[NSMenuItem menuItemWithTitle:emoji
									   target:self
									   action:@selector(reactToContextMessage:)];

				emojiItem.representedObject = @{
					@"client" : associatedClient,
					@"channel" : associatedChannel,
					@"draft" : contextMessageDraft,
					@"emoji" : emoji
				};

				[reactSubmenu addItem:emojiItem];
			}

			[reactSubmenu addItem:[NSMenuItem separatorItem]];

			NSMenuItem *otherEmojiItem =
			[NSMenuItem menuItemWithTitle:TXLocalizationNotNeeded(@"Other Emoji\u2026")
								   target:self
								   action:@selector(promptOtherReactionForContextMessage:)];

			otherEmojiItem.representedObject = @{
				@"client" : associatedClient,
				@"channel" : associatedChannel,
				@"draft" : contextMessageDraft
			};

			[reactSubmenu addItem:otherEmojiItem];

			NSMenuItem *reactItem = [[NSMenuItem alloc] initWithTitle:TXLocalizationNotNeeded(@"React")
															   action:nil
														keyEquivalent:@""];
			reactItem.submenu = reactSubmenu;

			[menuItems addObject:reactItem];

			/* IRCv3 draft/message-redaction: delete our own messages */
			if (contextMessageDraft.senderNickname.length > 0 &&
				[associatedClient nicknameIsMyself:contextMessageDraft.senderNickname] &&
				[associatedClient supportsIRCv3MessageRedactionForChannel:associatedChannel])
			{
				NSMenuItem *deleteItem =
				[NSMenuItem menuItemWithTitle:TXLocalizationNotNeeded(@"Delete Message\u2026")
									   target:self
									   action:@selector(deleteContextMessage:)];

				deleteItem.representedObject = @{
					@"client" : associatedClient,
					@"channel" : associatedChannel,
					@"draft" : contextMessageDraft
				};

				[menuItems addObject:deleteItem];
			}

			[menuItems addObject:[NSMenuItem separatorItem]];
		}

		NSMenu *menu = menuController().channelViewGeneralMenu;

		NSMenuItem *inspectElementItem = nil;
		NSMenuItem *lookupInDictionaryItem = nil;
		NSMenuItem *searchWithGoogleItem = nil;
		NSMenuItem *translateItem = nil;

		for (NSMenuItem *item in defaultMenuItems) {
			if (item.tag == _WebKit2MenuItemTagLookupInDictionary) {
				lookupInDictionaryItem = [item copy];
			} else if (item.tag == _WebKit2MenuItemTagInspectElement) {
				inspectElementItem = [item copy];
			} else if (item.tag == _WebKit2MenuItemTagSearchWithGoogle) {
				searchWithGoogleItem = [item copy];
			} else if ([item.identifier isEqualToString:@"WKMenuItemIdentifierTranslate"]) {
				translateItem = [item copy];
			}
		}

		for (NSMenuItem *item in menu.itemArray) {
			NSMenuItem *newItem = [item copy];

			if (newItem.tag == MTWKGeneralSearchWithGoogle) {
				if (searchWithGoogleItem != nil) {
					[menuItems addObject:searchWithGoogleItem];

					if (translateItem != nil) {
						[menuItems addObject:translateItem];
						translateItem = nil;
					}

					continue;
				}
			} else if (newItem.tag == MTWKGeneralLookUpInDictionary) {
				if (lookupInDictionaryItem != nil) {
					[menuItems addObject:lookupInDictionaryItem];

					if (translateItem != nil) {
						[menuItems addObject:translateItem];
						translateItem = nil;
					}

					continue;
				}
			}

			[menuItems addObject:newItem];
		}

		if (translateItem != nil) {
			[menuItems insertObject:translateItem atIndex:0];
		}

		if ([TPCPreferences developerModeEnabled]) {
			[menuItems addObject:[NSMenuItem separatorItem]];

			[menuItems addObject:
			 [NSMenuItem menuItemWithTitle:TXTLS(@"BasicLanguage[6cw-ni]")
									target:menuController()
									action:@selector(copyLogAsHtml:)]];

			[menuItems addObject:
			 [NSMenuItem menuItemWithTitle:TXTLS(@"BasicLanguage[ngd-ms]")
									target:menuController()
									action:@selector(forceReloadTheme:)]];

			if (inspectElementItem == nil) {
				[menuItems addObject:
				 [NSMenuItem menuItemWithTitle:TXTLS(@"BasicLanguage[tfj-m9]")
										target:menuController()
										action:@selector(openWebInspector:)]];
			} else {
				[menuItems addObject:inspectElementItem];
			}
		}
	}

	return [menuItems copy];
}

- (NSMenu *)constructContextMenuForWebView:(TVCLogView *)webView withDefaultMenuItems:(NSArray<NSMenuItem *> *)defaultMenuItems
{
	NSMenu *contextMenu = [[NSMenu alloc] initWithTitle:TXLocalizationNotNeeded(@"Context Menu")];

	NSArray *menuItems = [self constructContextMenuItemsForWebView:webView defaultMenuItems:defaultMenuItems];

	for (NSMenuItem *menuItem in menuItems) {
		[contextMenu addItem:menuItem];
	}

	return contextMenu;
}

- (void)displayContextMenuInWebView:(TVCLogView *)webView
{
	NSMenu *contextMenu = [self constructContextMenuForWebView:webView withDefaultMenuItems:@[]];

	NSView *webViewBacking = webView.webView;

	NSWindow *webViewWindow = webViewBacking.window;

	NSPoint mouseLocationGlobal = [NSEvent mouseLocation];

	NSRect mouseLocationLocal =
	[webViewWindow convertRectFromScreen:NSMakeRect(mouseLocationGlobal.x, mouseLocationGlobal.y, 0, 0)];

	NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeRightMouseUp
										location:mouseLocationLocal.origin
								   modifierFlags:0
									   timestamp:0
									windowNumber:webViewWindow.windowNumber
										 context:nil
									 eventNumber:0
									  clickCount:0
										pressure:0];

	[NSMenu popUpContextMenu:contextMenu withEvent:event forView:webViewBacking];
}

#pragma mark -
#pragma mark WebKit2 Delegate

- (void)webView2:(WKWebView *)webView logView:(TVCLogView *)logView didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential * _Nonnull))completionHandler
{
	NSString *authenticationMethod = challenge.protectionSpace.authenticationMethod;

	if ([authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust]) {
		completionHandler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
	} else {
		completionHandler(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
	}
}

- (void)webView2:(WKWebView *)webView logView:(TVCLogView *)logView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler
{
	WKNavigationType action = navigationAction.navigationType;

	if (action == WKNavigationTypeLinkActivated) {
		NSURL *actionURL = navigationAction.request.URL;

		decisionHandler(WKNavigationActionPolicyCancel);

		[self openWebpage:actionURL];
	} else {
		decisionHandler(WKNavigationActionPolicyAllow);
	}
}

- (NSMenu *)webView2:(WKWebView *)webView logView:(TVCLogView *)logView contextMenuWithDefaultMenu:(NSMenu *)defaultMenu
{
	return [self constructContextMenuForWebView:logView withDefaultMenuItems:defaultMenu.itemArray];
}

#pragma mark -
#pragma mark Shared

- (void)channelNameDoubleClicked
{
	[menuController() joinChannelClicked:self.channelName];

	self.channelName = nil;
}

- (void)nicknameDoubleClicked
{
	menuController().pointedNickname = self.nickname;

	[menuController() memberInChannelViewDoubleClicked:nil];

	self.nickname = nil;
}

- (void)topicBarDoubleClicked
{
	[menuController() showChannelModifyTopicSheet:nil];
}

- (void)replyToContextMessage:(NSMenuItem *)sender
{
	NSDictionary<NSString *, id> *payload = sender.representedObject;

	if ([payload isKindOfClass:[NSDictionary class]] == NO) {
		return;
	}

	IRCClient *client = payload[@"client"];
	IRCChannel *channel = payload[@"channel"];
	IRCv3ReplyDraft *draft = payload[@"draft"];

	if ([client isKindOfClass:[IRCClient class]] == NO ||
		[channel isKindOfClass:[IRCChannel class]] == NO ||
		[draft isKindOfClass:[IRCv3ReplyDraft class]] == NO)
	{
		return;
	}

	[client setPendingReplyDraft:draft forChannel:channel];
}

- (void)reactToContextMessage:(NSMenuItem *)sender
{
	NSDictionary<NSString *, id> *payload = sender.representedObject;

	if ([payload isKindOfClass:[NSDictionary class]] == NO) {
		return;
	}

	IRCClient *client = payload[@"client"];
	IRCChannel *channel = payload[@"channel"];
	IRCv3ReplyDraft *draft = payload[@"draft"];
	NSString *emoji = payload[@"emoji"];

	if ([client isKindOfClass:[IRCClient class]] == NO ||
		[channel isKindOfClass:[IRCChannel class]] == NO ||
		[draft isKindOfClass:[IRCv3ReplyDraft class]] == NO ||
		[emoji isKindOfClass:[NSString class]] == NO)
	{
		return;
	}

	[client sendReaction:emoji toMessageIdentifier:draft.messageIdentifier inChannel:channel];
}

- (void)promptOtherReactionForContextMessage:(NSMenuItem *)sender
{
	NSDictionary<NSString *, id> *payload = sender.representedObject;

	if ([payload isKindOfClass:[NSDictionary class]] == NO) {
		return;
	}

	IRCClient *client = payload[@"client"];
	IRCChannel *channel = payload[@"channel"];
	IRCv3ReplyDraft *draft = payload[@"draft"];

	if ([client isKindOfClass:[IRCClient class]] == NO ||
		[channel isKindOfClass:[IRCChannel class]] == NO ||
		[draft isKindOfClass:[IRCv3ReplyDraft class]] == NO)
	{
		return;
	}

	[self promptCustomReactionForClient:client channel:channel messageIdentifier:draft.messageIdentifier];
}

- (void)deleteContextMessage:(NSMenuItem *)sender
{
	NSDictionary<NSString *, id> *payload = sender.representedObject;

	if ([payload isKindOfClass:[NSDictionary class]] == NO) {
		return;
	}

	IRCClient *client = payload[@"client"];
	IRCChannel *channel = payload[@"channel"];
	IRCv3ReplyDraft *draft = payload[@"draft"];

	if ([client isKindOfClass:[IRCClient class]] == NO ||
		[channel isKindOfClass:[IRCChannel class]] == NO ||
		[draft isKindOfClass:[IRCv3ReplyDraft class]] == NO)
	{
		return;
	}

	[self confirmRedactionForClient:client
							channel:channel
				  messageIdentifier:draft.messageIdentifier
					 messagePreview:draft.messagePreview];
}

- (void)confirmRedactionForClient:(IRCClient *)client
						  channel:(IRCChannel *)channel
				messageIdentifier:(NSString *)messageIdentifier
				   messagePreview:(nullable NSString *)messagePreview
{
	NSParameterAssert(client != nil);
	NSParameterAssert(channel != nil);
	NSParameterAssert(messageIdentifier != nil);

	if ([client supportsIRCv3MessageRedactionForChannel:channel] == NO) {
		return;
	}

	NSString *informativeText = [NSString stringWithFormat:TXLocalizationNotNeeded(@"Everyone in %@ whose app supports deletion will see \u201CMessage deleted\u201D in its place. Other apps and logs may still keep a copy."), channel.name];

	if (messagePreview.length > 0) {
		informativeText = [informativeText stringByAppendingFormat:@"\n\n\u201C%@\u201D", messagePreview];
	}

	NSAlert *alert = [NSAlert new];
	alert.alertStyle = NSAlertStyleWarning;
	alert.messageText = TXLocalizationNotNeeded(@"Delete this message?");
	alert.informativeText = informativeText;
	[alert addButtonWithTitle:TXLocalizationNotNeeded(@"Delete")];
	[alert addButtonWithTitle:TXLocalizationNotNeeded(@"Cancel")];

	if (@available(macOS 11.0, *)) {
		alert.buttons.firstObject.hasDestructiveAction = YES;
	}

	NSTextField *reasonField = [[NSTextField alloc] initWithFrame:NSMakeRect(0.0, 0.0, 260.0, 24.0)];
	reasonField.placeholderString = TXLocalizationNotNeeded(@"Reason (optional)");
	alert.accessoryView = reasonField;
	alert.window.initialFirstResponder = reasonField;

	NSWindow *hostWindow = mainWindow();

	void (^handleResponse)(NSModalResponse) = ^(NSModalResponse response) {
		if (response != NSAlertFirstButtonReturn) {
			return;
		}

		[client redactMessageIdentifier:messageIdentifier inChannel:channel reason:reasonField.stringValue];
	};

	if (hostWindow != nil) {
		[alert beginSheetModalForWindow:hostWindow completionHandler:handleResponse];
	} else {
		handleResponse([alert runModal]);
	}
}

- (void)promptCustomReactionForClient:(IRCClient *)client channel:(IRCChannel *)channel messageIdentifier:(NSString *)messageIdentifier
{
	NSParameterAssert(client != nil);
	NSParameterAssert(channel != nil);
	NSParameterAssert(messageIdentifier != nil);

	if ([client supportsIRCv3RepliesAndReactionsForChannel:channel] == NO) {
		return;
	}

	NSAlert *alert = [NSAlert new];
	alert.messageText = TXLocalizationNotNeeded(@"Add Reaction");
	alert.informativeText = TXLocalizationNotNeeded(@"Enter an emoji to react to this message (press Control-Command-Space for the macOS emoji picker).");
	[alert addButtonWithTitle:TXLocalizationNotNeeded(@"React")];
	[alert addButtonWithTitle:TXLocalizationNotNeeded(@"Cancel")];

	NSTextField *input = [[NSTextField alloc] initWithFrame:NSMakeRect(0.0, 0.0, 220.0, 24.0)];
	input.placeholderString = @"\U0001F44D";
	alert.accessoryView = input;
	alert.window.initialFirstResponder = input;

	NSWindow *hostWindow = mainWindow();

	void (^handleResponse)(NSModalResponse) = ^(NSModalResponse response) {
		if (response != NSAlertFirstButtonReturn) {
			return;
		}

		NSString *emoji = [input.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

		if (IRCv3IsValidReactionValue(emoji)) {
			[client sendReaction:emoji toMessageIdentifier:messageIdentifier inChannel:channel];
		}
	};

	if (hostWindow != nil) {
		[alert beginSheetModalForWindow:hostWindow completionHandler:handleResponse];
	} else {
		handleResponse([alert runModal]);
	}
}

- (void)searchMessagesByNickname:(NSMenuItem *)sender
{
	NSString *nickname = sender.representedObject;

	if ([nickname isKindOfClass:[NSString class]] == NO || nickname.length == 0) {
		return;
	}

	[menuController() searchCurrentViewForString:nickname];
}

- (void)openWebpage:(NSURL *)webpageURL
{
	NSParameterAssert(webpageURL != nil);

	BOOL openInBackground = [TPCPreferences openBrowserInBackground];

	NSUInteger keyboardKeys = ([NSEvent modifierFlags] & NSEventModifierFlagDeviceIndependentFlagsMask);

	if ((keyboardKeys & NSEventModifierFlagCommand) == NSEventModifierFlagCommand) {
		openInBackground = !openInBackground;
	}

	if ([webpageURL.scheme isEqualToString:@"http"] ||
		[webpageURL.scheme isEqualToString:@"https"] ||
		[webpageURL.scheme isEqualToString:@"textual"])
	{
		[TLOpenLink open:webpageURL inBackground:openInBackground];

		return;
	}

	NSString *applicationName = [RZWorkspace() nameOfApplicationToOpenURL:webpageURL];

	BOOL openLink =
	[TDCAlert modalAlertWithMessage:TXTLS(@"Prompts[5oq-vv]", webpageURL.absoluteString)
							  title:TXTLS(@"Prompts[2ul-cl]", applicationName)
					  defaultButton:TXTLS(@"Prompts[mvh-ms]")
					alternateButton:TXTLS(@"Prompts[99q-gg]")
					 suppressionKey:@"open_non_http_url_warning"
					suppressionText:nil];

	if (openLink == NO) {
		return;
	}

	[TLOpenLink open:webpageURL inBackground:openInBackground];
}

@end

NS_ASSUME_NONNULL_END
