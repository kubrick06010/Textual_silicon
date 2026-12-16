/* *********************************************************************
 *                  _____         _               _
 *                 |_   _|____  _| |_ _   _  __ _| |
 *                   | |/ _ \ \/ / __| | | |/ _` | |
 *                   | |  __/>  <| |_| |_| | (_| | |
 *                   |_|\___/_/\_\\__|\__,_|\__,_|_|
 *
 * Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
 * Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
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

#import "TLOLocalization.h"
#import "TVCMemberListUserInfoPopoverPrivate.h"

NS_ASSUME_NONNULL_BEGIN

@interface TVCMemberListUserInfoPopover ()
@property (nonatomic, weak, readwrite) IBOutlet NSTextField *nicknameField;
@property (nonatomic, weak, readwrite) IBOutlet NSTextField *usernameField;
@property (nonatomic, weak, readwrite) IBOutlet NSTextField *addressField;
@property (nonatomic, weak, readwrite) IBOutlet NSTextField *realNameField;
@property (nonatomic, weak, readwrite) IBOutlet NSTextField *privilegesField;
@property (nonatomic, weak, readwrite) IBOutlet NSTextField *awayStatusField;
@property (nonatomic, strong, nullable) NSImageView *ircv3AvatarView;
@property (nonatomic, strong, nullable) NSTextField *ircv3DisplayNameField;
@property (nonatomic, strong, nullable) NSTextField *ircv3StatusField;
@property (nonatomic, strong, nullable) NSTextField *ircv3HomepageField;
@property (nonatomic, strong, nullable) NSTextField *ircv3AccountField;
@property (nonatomic, strong, nullable) NSGridRow *ircv3AvatarRow;
@property (nonatomic, strong, nullable) NSGridRow *ircv3DisplayNameRow;
@property (nonatomic, strong, nullable) NSGridRow *ircv3StatusRow;
@property (nonatomic, strong, nullable) NSGridRow *ircv3HomepageRow;
@property (nonatomic, strong, nullable) NSGridRow *ircv3AccountRow;
@end

@implementation TVCMemberListUserInfoPopover

- (NSTextField *)ircv3LabelWithTitle:(NSString *)title
{
	NSTextField *label = [NSTextField labelWithString:title];

	label.font = [NSFont boldSystemFontOfSize:12.0];
	label.alignment = NSTextAlignmentRight;

	return label;
}

- (NSTextField *)ircv3ValueField
{
	NSTextField *field = [NSTextField labelWithString:@""];

	field.font = [NSFont systemFontOfSize:12.0];
	field.lineBreakMode = NSLineBreakByTruncatingTail;
	field.selectable = YES;

	[field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	[field.widthAnchor constraintLessThanOrEqualToConstant:246.0].active = YES;

	return field;
}

- (BOOL)ircv3EnsureProfileRows
{
	if (self.ircv3AvatarRow != nil) {
		return YES;
	}

	NSGridView *grid = (NSGridView *)self.nicknameField.superview;

	if ([grid isKindOfClass:[NSGridView class]] == NO) {
		return NO;
	}

	NSImageView *avatarView = [NSImageView new];
	avatarView.imageScaling = NSImageScaleProportionallyUpOrDown;
	avatarView.wantsLayer = YES;
	avatarView.layer.cornerRadius = 24.0;
	avatarView.layer.masksToBounds = YES;
	[avatarView.widthAnchor constraintEqualToConstant:48.0].active = YES;
	[avatarView.heightAnchor constraintEqualToConstant:48.0].active = YES;

	self.ircv3AvatarView = avatarView;

	self.ircv3AvatarRow = [grid insertRowAtIndex:0 withViews:@[[NSGridCell emptyContentView], avatarView]];
	self.ircv3AvatarRow.rowAlignment = NSGridRowAlignmentNone;
	self.ircv3AvatarRow.bottomPadding = 6.0;

	self.ircv3DisplayNameField = [self ircv3ValueField];
	self.ircv3DisplayNameRow = [grid insertRowAtIndex:2 withViews:@[[self ircv3LabelWithTitle:TXLocalizationNotNeeded(@"Display name:")], self.ircv3DisplayNameField]];

	self.ircv3StatusField = [self ircv3ValueField];
	self.ircv3StatusRow = [grid addRowWithViews:@[[self ircv3LabelWithTitle:TXLocalizationNotNeeded(@"Status:")], self.ircv3StatusField]];

	self.ircv3HomepageField = [self ircv3ValueField];
	self.ircv3HomepageRow = [grid addRowWithViews:@[[self ircv3LabelWithTitle:TXLocalizationNotNeeded(@"Homepage:")], self.ircv3HomepageField]];

	self.ircv3AccountField = [self ircv3ValueField];
	self.ircv3AccountRow = [grid addRowWithViews:@[[self ircv3LabelWithTitle:TXLocalizationNotNeeded(@"Account:")], self.ircv3AccountField]];

	return YES;
}

- (void)setIRCv3Avatar:(nullable NSImage *)avatar
		   displayName:(nullable NSString *)displayName
				status:(nullable NSString *)status
			  homepage:(nullable NSString *)homepage
		   accountName:(nullable NSString *)accountName
{
	if ([self ircv3EnsureProfileRows] == NO) {
		return;
	}

	self.ircv3AvatarView.image = avatar;
	self.ircv3AvatarRow.hidden = (avatar == nil);

	self.ircv3DisplayNameField.stringValue = (displayName ?: @"");
	self.ircv3DisplayNameRow.hidden = (displayName.length == 0);

	self.ircv3StatusField.stringValue = (status ?: @"");
	self.ircv3StatusField.toolTip = status;
	self.ircv3StatusRow.hidden = (status.length == 0);

	self.ircv3HomepageField.stringValue = (homepage ?: @"");
	self.ircv3HomepageField.toolTip = homepage;
	self.ircv3HomepageRow.hidden = (homepage.length == 0);

	self.ircv3AccountField.stringValue = (accountName ?: @"");
	self.ircv3AccountRow.hidden = (accountName.length == 0);

	[self ircv3FitContentSize];
}

- (void)ircv3FitContentSize
{
	/* The XIB view has a fixed frame; grow or shrink it to the visible rows. */
	NSView *contentView = self.contentViewController.view;

	if (contentView == nil) {
		return;
	}

	[contentView layoutSubtreeIfNeeded];

	NSSize fittingSize = contentView.fittingSize;

	if (fittingSize.width > 0.0 && fittingSize.height > 0.0) {
		self.contentSize = fittingSize;
	}
}

- (void)setIRCv3Avatar:(nullable NSImage *)avatar forNickname:(NSString *)nickname
{
	NSParameterAssert(nickname != nil);

	/* Late avatar download: only apply it if the popover still shows that user. */
	if (self.isShown == NO || [self.nicknameField.stringValue isEqualToString:nickname] == NO) {
		return;
	}

	if ([self ircv3EnsureProfileRows] == NO) {
		return;
	}

	self.ircv3AvatarView.image = avatar;
	self.ircv3AvatarRow.hidden = (avatar == nil);

	[self ircv3FitContentSize];
}

- (void)mouseDown:(NSEvent *)event
{
	[self close];
}

@end

NS_ASSUME_NONNULL_END
