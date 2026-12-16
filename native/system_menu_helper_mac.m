#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <unistd.h>

@class DDSystemMenuController;

@interface DDStayMenuItemView : NSView
@property(nonatomic, copy) NSString *itemName;
@property(nonatomic, copy) NSString *displayTitle;
@property(nonatomic, assign) BOOL hasClick;
@property(nonatomic, assign) BOOL clickStay;
@property(nonatomic, weak) DDSystemMenuController *controller;
@property(nonatomic, assign) BOOL highlighted;
@property(nonatomic, strong) NSTrackingArea *trackingArea;
- (instancetype)initWithName:(NSString *)name
                       title:(NSString *)title
                  controller:(DDSystemMenuController *)controller;
- (void)setMenuTitle:(NSString *)title;
@end

// The hint surface: a plain menu item inside the hovered
// entry's submenu - the hint as its title, the detail held on
// the item itself, no custom view anywhere in it. Why no view
// is recorded at the controller's hintItemClicked: and at the
// submenu build: the view was the block, proven on the rig.

@interface DDSystemMenuController : NSObject <NSWindowDelegate>
@property(nonatomic, strong) NSMutableData *inputBuffer;
@property(nonatomic, strong) NSMutableDictionary<NSString *, id> *objectsByName;
@property(nonatomic, strong) NSMutableSet<NSString *> *topLevelNames;
@property(nonatomic, strong) NSWindow *detailWindow;
@property(nonatomic, strong) NSTextView *detailTextView;
@property(nonatomic, assign) BOOL detailPresented;
@property(nonatomic, strong) NSString *presentedDetailName;
@property(nonatomic, strong) NSDictionary *pendingDeferredDetail;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *detailsByName;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *commandQueue;
@property(nonatomic, assign) BOOL drainDeferred;
- (void)emitEvent:(NSDictionary *)event;
- (void)emitClick:(NSString *)name;
- (void)openDetailForName:(NSString *)name detail:(NSString *)detail;
- (void)presentDeferredDetail:(NSDictionary *)held;
- (void)hintItemClicked:(NSMenuItem *)sender;
@end

static const void *DDSystemMenuNameKey = &DDSystemMenuNameKey;
static DDSystemMenuController *DDSystemMenuControllerInstance = nil;

@implementation DDStayMenuItemView

- (instancetype)initWithName:(NSString *)name
                       title:(NSString *)title
                  controller:(DDSystemMenuController *)controller
{
    NSFont *font = [NSFont menuFontOfSize:0.0];
    NSDictionary *attrs = @{ NSFontAttributeName: font };
    CGFloat textWidth = ceil([title sizeWithAttributes:attrs].width);
    CGFloat width = MAX(120.0, textWidth + 34.0);

    self = [super initWithFrame:NSMakeRect(0.0, 0.0, width, 22.0)];
    if (!self) return nil;

    _itemName = [name copy];
    _displayTitle = [title copy];
    _controller = controller;
    _highlighted = NO;
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)updateTrackingAreas
{
    if (self.trackingArea) [self removeTrackingArea:self.trackingArea];
    self.trackingArea = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:(NSTrackingMouseEnteredAndExited |
                      NSTrackingActiveAlways |
                      NSTrackingInVisibleRect)
               owner:self
            userInfo:nil];
    [self addTrackingArea:self.trackingArea];
    [super updateTrackingAreas];
}

- (void)mouseEntered:(NSEvent *)event
{
    (void)event;
    self.highlighted = YES;
    self.needsDisplay = YES;
}

- (void)mouseExited:(NSEvent *)event
{
    (void)event;
    self.highlighted = NO;
    self.needsDisplay = YES;
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (!NSPointInRect(p, self.bounds)) return;
    if (!self.hasClick) return;
    [self.controller emitClick:self.itemName];
    if (!self.clickStay) {
        // A custom view does not close the menu the way choosing a
        // standard item does; reproduce that close here so a
        // non-stay entry behaves exactly as it did before it
        // carried a view for its hover payloads.
        [self.enclosingMenuItem.menu cancelTracking];
    }
}

- (void)setMenuTitle:(NSString *)title
{
    self.displayTitle = title ?: @"";
    NSFont *font = [NSFont menuFontOfSize:0.0];
    NSDictionary *attrs = @{ NSFontAttributeName: font };
    CGFloat textWidth = ceil([self.displayTitle sizeWithAttributes:attrs].width);
    NSRect frame = self.frame;
    frame.size.width = MAX(120.0, textWidth + 34.0);
    self.frame = frame;
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect
{
    [super drawRect:dirtyRect];

    if (self.highlighted) {
        [[NSColor selectedContentBackgroundColor] setFill];
        NSRectFill(self.bounds);
    }

    NSColor *textColor = self.highlighted
        ? [NSColor selectedMenuItemTextColor]
        : [NSColor textColor];

    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont menuFontOfSize:0.0],
        NSForegroundColorAttributeName: textColor,
    };

    NSSize textSize = [self.displayTitle sizeWithAttributes:attrs];
    CGFloat y = floor((NSHeight(self.bounds) - textSize.height) / 2.0);
    [self.displayTitle drawAtPoint:NSMakePoint(22.0, y)
                    withAttributes:attrs];
}

@end


@implementation DDSystemMenuController

- (instancetype)init
{
    self = [super init];
    if (!self) return nil;
    _inputBuffer = [NSMutableData data];
    _objectsByName = [NSMutableDictionary dictionary];
    _topLevelNames = [NSMutableSet set];
    _detailsByName = [NSMutableDictionary dictionary];
    _commandQueue = [NSMutableArray array];
    return self;
}

- (void)emitEvent:(NSDictionary *)event
{
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:event options:0 error:&error];
    if (error || !data) return;

    (void)write(STDOUT_FILENO, data.bytes, data.length);
    (void)write(STDOUT_FILENO, "\n", 1);
}

- (void)emitClick:(NSString *)name
{
    if (!name.length) return;

    [self emitEvent:@{ @"event": @"click", @"name": name }];
}

// Why the hint lives in a submenu, as a plain item with no
// view: three rig findings shape this, each one closing a road.
// First (at 841e1661): a separate panel window beside the menu
// is outside the menu window's frame, so a click aimed at it
// is taken by the tracking menu as an outside dismissal, and a
// local event monitor does not see the click either - five
// attempts, the menu closed every time. A submenu window IS a
// menu window, and its display side is proven. Second
// (diagnostic builds 2bc5b789 to bf1369e8): with a custom view
// inside the hint item, the view was hit-tested on hover but
// never sent the press, and with the item's action wired -
// target the live controller, selector correct, responding,
// read at build, at open and at highlight - the dispatch still
// died between selection and delivery: the handler was never
// entered and the chain simply closed. The plain entry item,
// carrying no view, performs its action on this rig every
// time. Third (test shape at 4351a600): the hint item with no
// view at all - hint as title, detail on the item - fired the
// handler on a human-speed click, and the window was created,
// centred and stood in the window list.
// So the hint item is a standard item: title, representedObject,
// target, action. Choosing it closes the menu chain as any
// selection does; the presentation stands modeless as the chain
// closes, and its Close button ends it.
- (void)hintItemClicked:(NSMenuItem *)sender
{
    NSDictionary *held = [sender.representedObject isKindOfClass:[NSDictionary class]]
        ? sender.representedObject : nil;
    NSString *name = [held[@"name"] isKindOfClass:[NSString class]] ? held[@"name"] : @"";
    NSString *detail = [held[@"detail"] isKindOfClass:[NSString class]] ? held[@"detail"] : @"";
    [self openDetailForName:name detail:detail];
}

- (void)openDetailForName:(NSString *)name detail:(NSString *)detail
{
    // A new selection supersedes a deferred one that
    // has not landed: the pending request is cancelled
    // with the exact selection it carries, so at most
    // one deferred selection is ever outstanding, and
    // it is always the latest - an earlier selection
    // can never land after a later one and displace it.
    if (self.pendingDeferredDetail) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                 selector:@selector(presentDeferredDetail:)
                                                   object:self.pendingDeferredDetail];
        self.pendingDeferredDetail = nil;
    }
    if (self.detailPresented) {
        // A presentation is standing: the new selection
        // displaces it. The presentation is modeless, so
        // nothing needs unwinding - and the displacement
        // itself ends the standing it replaces, here:
        // the modeless shape has no presentation tail to
        // clear the record, and the deferred successor
        // re-enters this consult at its landing, where a
        // standing still set would defer it against its
        // own predecessor at zero delay for ever. No
        // closing is reported for the displaced
        // presentation: its window never closed. The
        // successor is presented deferred, scheduled in
        // the default run-loop mode, so it lands after
        // this arrival's own turn and the order the
        // selections arrived in is the order they are
        // presented in. The selection presented is the
        // one the user clicked, with the detail its
        // hint carried.
        self.detailPresented = NO;
        self.presentedDetailName = nil;
        NSDictionary *deferred = @{
            @"name" : (name ?: @""),
            @"detail" : (detail ?: @""),
        };
        self.pendingDeferredDetail = deferred;
        [self performSelector:@selector(presentDeferredDetail:)
                   withObject:deferred
                   afterDelay:0.0
                      inModes:@[ NSDefaultRunLoopMode ]];
        return;
    }
    [self presentDetailForName:(name ?: @"") text:(detail ?: @"") report:NO];
}

- (void)presentDeferredDetail:(NSDictionary *)held
{
    NSString *name = [held[@"name"] isKindOfClass:[NSString class]] ? held[@"name"] : @"";
    NSString *detail = [held[@"detail"] isKindOfClass:[NSString class]] ? held[@"detail"] : @"";
    // The deferred selection has landed: it is no
    // longer the pending one, and it re-enters the
    // road it was deferred from, so the consult
    // applies again at its landing instant - if a
    // later selection is standing by then, this one
    // displaces it in the same discipline and defers
    // again behind it.
    self.pendingDeferredDetail = nil;
    [self openDetailForName:name detail:detail];
}

// The detail window: the entry's full captured text in a
// scrollable, read-only text view, with a Close button. It
// stands modeless; closing it reports the closing - the
// helper's items are never rebuilt or removed for it.
- (NSWindow *)detailWindowOrCreate
{
    if (self.detailWindow) return self.detailWindow;

    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0.0, 0.0, 440.0, 320.0)
                  styleMask:(NSWindowStyleMaskTitled |
                             NSWindowStyleMaskClosable |
                             NSWindowStyleMaskResizable)
                    backing:NSBackingStoreBuffered
                      defer:NO];

    NSScrollView *scroll = [[NSScrollView alloc]
        initWithFrame:NSMakeRect(0.0, 40.0, 440.0, 280.0)];
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = NO;
    scroll.borderType = NSBezelBorder;

    NSTextView *textView = [[NSTextView alloc]
        initWithFrame:NSMakeRect(0.0, 0.0, 440.0, 280.0)];
    textView.editable = NO;
    textView.selectable = YES;
    textView.font = [NSFont fontWithName:@"Menlo" size:12.0]
        ?: [NSFont userFontOfSize:12.0];
    textView.minSize = NSMakeSize(0.0, 280.0);
    textView.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    textView.verticallyResizable = YES;
    textView.autoresizingMask = NSViewWidthSizable;
    textView.textContainer.widthTracksTextView = YES;
    textView.textContainer.heightTracksTextView = NO;
    scroll.documentView = textView;
    [window.contentView addSubview:scroll];

    NSButton *close = [NSButton buttonWithTitle:@"Close"
                                         target:self
                                         action:@selector(closeDetail:)];
    close.frame = NSMakeRect(352.0, 8.0, 80.0, 24.0);
    close.autoresizingMask = NSViewMinXMargin;
    close.keyEquivalent = @"\r";
    [window.contentView addSubview:close];

    window.delegate = self;
    // The window is created once and reused for every opening,
    // held by the controller's strong property - so it must not
    // release itself on close. A window created in code defaults
    // to releasedWhenClosed YES: the first close then deallocates
    // it under the property, nothing touches it until the next
    // opening takes the reuse path and messages a dead window,
    // and the helper dies with no window shown (Peter's
    // spot-drive at 966f4b1d: first opening clean, the second
    // opening in the session killed the helper, twice). NO keeps
    // the window alive across closes, hidden and reused.
    window.releasedWhenClosed = NO;
    self.detailWindow = window;
    self.detailTextView = textView;
    return window;
}

// The presentation itself, made honest (issue 452): the
// reused window's view state is re-established on every
// opening - the string is set, the selection and scroll
// position are reset to the content's start, and a layout
// pass is forced to completion before the window stands - so a
// populated payload is visibly rendered at first
// presentation rather than left to whatever state the
// previous opening, or no opening, left behind. The render
// is then verified against the payload on every path: a
// layout that does not cover the payload is reported as
// detail-failed and nothing stands presented, whichever path opened
// the window, so a rendering failure surfaces instead of
// opening as a silent blank. With report set (the detail
// command's path), a verified render is also reported:
// detail-presented with the payload length, the laid-out
// length, the origin and the layout state, once the window
// stands presented and laid out and never before. A
// genuinely empty payload
// presents the explicit empty-output message in place of
// the text, so an empty capture is told apart from a
// failed render on sight.
- (void)presentDetailForName:(NSString *)name text:(NSString *)text report:(BOOL)report
{
    // A presentation is the newest selection made:
    // any deferred successor still pending from an
    // earlier one is superseded by it, cancelled
    // against its held dictionary, so no presentation
    // ever stands over a live pending deferral and
    // the older selection cannot land after this one
    // and displace it. On the roads that already
    // cancelled at their own head this finds nothing
    // pending; the command road's presentation is
    // the one it exists for.
    if (self.pendingDeferredDetail) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                 selector:@selector(presentDeferredDetail:)
                                                   object:self.pendingDeferredDetail];
        self.pendingDeferredDetail = nil;
    }
    NSWindow *window = [self detailWindowOrCreate];
    window.title = name ?: @"";
    NSUInteger payloadLength = text.length;
    NSString *shown = payloadLength
        ? text
        : @"No output was captured for this item.";
    NSTextView *textView = self.detailTextView;
    textView.string = shown;
    [textView setSelectedRange:NSMakeRange(0, 0)];
    [window center];
    [window layoutIfNeeded];
    NSLayoutManager *layoutManager = textView.layoutManager;
    [layoutManager ensureLayoutForTextContainer:textView.textContainer];
    [textView scrollRangeToVisible:NSMakeRange(0, 0)];
    NSRange glyphRange = [layoutManager glyphRangeForTextContainer:textView.textContainer];
    NSRange charRange = [layoutManager characterRangeForGlyphRange:glyphRange
                                                actualGlyphRange:NULL];
    NSUInteger renderedLength = charRange.length;
    BOOL layoutComplete = renderedLength == shown.length;
    BOOL originAtStart = textView.visibleRect.origin.y == 0.0;
    if (!layoutComplete) {
        // The failure report belongs to the presentation
        // itself, not to the detail command's path alone:
        // a layout that does not cover the payload is
        // reported whichever path opened the window - the
        // hint click the user takes included - and nothing
        // is presented on an unverified render, so a rendering
        // failure is never swallowed into a silent blank.
        // The report flag governs only the success report.
        [self emitEvent:@{
            @"event" : @"detail-failed",
            @"name" : (name ?: @""),
            @"reason" : @"the layout did not cover the payload in full",
        }];
        return;
    }
    [window makeKeyAndOrderFront:nil];
    if (report) {
        [self emitEvent:@{
            @"event" : @"detail-presented",
            @"name" : (name ?: @""),
            @"payload_length" : @(payloadLength),
            @"rendered_length" : @(renderedLength),
            @"origin_at_start" : @(originAtStart),
            @"layout_complete" : @(layoutComplete),
        }];
    }
    // The presentation stands modeless: its standing
    // and its entry's name are recorded on the
    // controller, so a successor selection can displace
    // it and a closing can be reported under its name
    // (windowWillClose:). No session runs, so nothing
    // filters the menu's actions while it stands - a
    // further selection is delivered, and displaces
    // this presentation on the reused window.
    self.detailPresented = YES;
    self.presentedDetailName = name;
}

- (void)closeDetail:(id)sender
{
    (void)sender;
    // Closing the window reports the closing in
    // windowWillClose:, whichever control closed it.
    [self.detailWindow close];
}

- (void)windowWillClose:(NSNotification *)notification
{
    if (notification.object == self.detailWindow) {
        // A close is the user's last word on the
        // window: a deferred successor still pending
        // is superseded by it - cancelled against its
        // held dictionary, exactly as a superseding
        // selection cancels it - so the window cannot
        // reopen behind the user. Every close crosses
        // this funnel: the Close button, the
        // detail-close command and a system close
        // alike.
        if (self.pendingDeferredDetail) {
            [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                     selector:@selector(presentDeferredDetail:)
                                                       object:self.pendingDeferredDetail];
            self.pendingDeferredDetail = nil;
        }
        if (self.detailPresented) {
            // The presentation ended with its window
            // closed - by a close command or by the
            // window's own Close button - and the
            // closing is reported on the same protocol
            // as the presentation was: detail-closed,
            // under the presented entry's name, and the
            // standing is cleared. A presentation
            // displaced by a successor reports no
            // closing: its window never closed.
            [self emitEvent:@{
                @"event" : @"detail-closed",
                @"name" : (self.presentedDetailName ?: @""),
            }];
            self.detailPresented = NO;
            self.presentedDetailName = nil;
        }
    }
}

- (void)setVisibleText:(NSString *)text onStatusButton:(NSStatusBarButton *)button
{
    button.image = nil;
    button.font = [NSFont menuBarFontOfSize:0.0];
    button.title = text ?: @"";
}

- (void)statusItemButtonClicked:(NSStatusBarButton *)sender
{
    NSString *name = objc_getAssociatedObject(sender, DDSystemMenuNameKey);
    [self emitClick:name];
}

- (void)menuItemClicked:(NSMenuItem *)sender
{
    NSString *name = [sender.representedObject isKindOfClass:[NSString class]]
        ? sender.representedObject : nil;
    [self emitClick:name];
}

- (void)removeAllStatusItems
{
    for (NSString *name in [self.topLevelNames allObjects]) {
        id object = self.objectsByName[name];
        if ([object isKindOfClass:[NSStatusItem class]]) {
            [[NSStatusBar systemStatusBar] removeStatusItem:(NSStatusItem *)object];
        }
    }
    [self.objectsByName removeAllObjects];
    [self.topLevelNames removeAllObjects];
    [self.detailsByName removeAllObjects];
}

- (NSMenu *)buildMenu:(NSArray *)specs
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;

    for (id raw in specs) {
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *spec = (NSDictionary *)raw;

        NSString *name = [spec[@"name"] isKindOfClass:[NSString class]] ? spec[@"name"] : nil;
        NSString *icon = [spec[@"icon"] isKindOfClass:[NSString class]] ? spec[@"icon"] : @"";
        NSString *hint = [spec[@"hint"] isKindOfClass:[NSString class]] ? spec[@"hint"] : nil;
        NSString *detail = [spec[@"detail"] isKindOfClass:[NSString class]] ? spec[@"detail"] : nil;
        BOOL clickStay = [spec[@"click_stay"] boolValue];
        if (!name.length) continue;
        // Every named item's detail is recorded as the
        // run states it, whatever surface the item
        // carries - an item with a real submenu included,
        // whose detail no hint item holds.
        if (detail) self.detailsByName[name] = detail;

        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:icon action:nil keyEquivalent:@""];
        self.objectsByName[name] = item;

        NSArray *children = [spec[@"menu"] isKindOfClass:[NSArray class]] ? spec[@"menu"] : nil;
        if (children) {
            item.submenu = [self buildMenu:children];
            item.enabled = YES;
        }
        else if ([spec[@"click"] isKindOfClass:[NSString class]] || hint.length || detail.length) {
            item.enabled = YES;
            if ([spec[@"click"] isKindOfClass:[NSString class]] && !clickStay) {
                // The entry's activation rides the item's standard
                // target and action, with the entry name held on
                // the item itself - the path proven to fire for
                // payload-carrying items (the hint item below is
                // built exactly this way, and the plain entry item
                // performs its action on the rig every time). A
                // click-stay entry is gated out of this path on
                // purpose: its view's forwarding is its single
                // emission path, and wiring the standard action
                // as well would emit the click twice - once from
                // the view and once from the action (issue 443,
                // Q's shape). The
                // custom view no longer owns an entry's press: the
                // 287 rig record stands that a custom view inside
                // a menu item is hit-tested on hover but never sent
                // the press, and its frame is sized from its own
                // title text, so a click on the row beyond the text
                // reached nothing and the menu simply closed
                // (issue 443). Payloads do not change this: the
                // hint and detail ride the submenu built below,
                // not the view.
                item.target = self;
                item.action = @selector(menuItemClicked:);
                item.representedObject = name;
            }
            if (clickStay) {
                // The view is carried only where the entry must
                // stay open on a click: a standard selection
                // closes the menu chain, so the stay shape keeps
                // its view, whose mouseDown forwards the click
                // without cancelling tracking, exactly as before.
                // Display for a non-stay entry rides the item's
                // own title, which setIcon:forName: already
                // updates on items carrying no view.
                DDStayMenuItemView *view = [[DDStayMenuItemView alloc]
                    initWithName:name title:icon controller:self];
                view.clickStay = clickStay;
                view.hasClick = [spec[@"click"] isKindOfClass:[NSString class]];
                item.view = view;
            }
            if (hint.length || detail.length) {
                // The hint surface: a one-item submenu whose
                // item is a plain menu item - the hint as its
                // title, the detail held on the item itself in
                // its representedObject beside the entry name,
                // and the standard target and action the entry's
                // own click travels (see hintItemClicked: and
                // the controller's note there on why the item
                // carries no view). Hovering the entry opens the
                // submenu beside the menu at the entry's height,
                // as a submenu does. An entry that already has a
                // real submenu never reaches this branch.
                NSMenu *submenu = [[NSMenu alloc] initWithTitle:@""];
                submenu.autoenablesItems = NO;
                NSString *hintTitle = hint.length ? hint
                    : [[detail componentsSeparatedByString:@"\n"] firstObject] ?: @"";
                NSMenuItem *hintItem = [[NSMenuItem alloc]
                    initWithTitle:hintTitle action:nil keyEquivalent:@""];
                // The pair coalesces on both sides, as the
                // payload update path already does: an entry
                // carrying a hint but no detail is a legitimate
                // wire shape, and a dictionary literal throws on
                // a nil insertion - the build must not crash on
                // the shape the update path accepts.
                hintItem.representedObject =
                    @{ @"name" : (name ?: @""), @"detail" : (detail ?: @"") };
                self.detailsByName[name] = detail ?: @"";
                hintItem.target = self;
                hintItem.action = @selector(hintItemClicked:);
                hintItem.enabled = YES;
                [submenu addItem:hintItem];
                item.submenu = submenu;
            }
        }
        else {
            item.enabled = NO;
        }

        [menu addItem:item];
    }

    return menu;
}

- (void)installSettings:(NSArray *)specs
{
    [self removeAllStatusItems];

    for (NSInteger i = (NSInteger)specs.count - 1; i >= 0; i--) {
        id raw = specs[(NSUInteger)i];
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *spec = (NSDictionary *)raw;

        NSString *name = [spec[@"name"] isKindOfClass:[NSString class]] ? spec[@"name"] : nil;
        NSString *icon = [spec[@"icon"] isKindOfClass:[NSString class]] ? spec[@"icon"] : @"";
        NSString *detail = [spec[@"detail"] isKindOfClass:[NSString class]] ? spec[@"detail"] : nil;
        if (!name.length) continue;
        // The top-level items are installed here, not by
        // the menu build: record the item's detail as the
        // run states it, matching buildMenu's recording,
        // so a top-level item carrying a submenu presents
        // its own payload rather than the empty message.
        if (detail) self.detailsByName[name] = detail;

        NSStatusItem *statusItem = [[NSStatusBar systemStatusBar]
            statusItemWithLength:NSVariableStatusItemLength];
        NSStatusBarButton *button = statusItem.button;
        [self setVisibleText:icon onStatusButton:button];
        objc_setAssociatedObject(button, DDSystemMenuNameKey, name, OBJC_ASSOCIATION_COPY_NONATOMIC);

        self.objectsByName[name] = statusItem;
        [self.topLevelNames addObject:name];

        NSArray *children = [spec[@"menu"] isKindOfClass:[NSArray class]] ? spec[@"menu"] : nil;
        if (children) {
            statusItem.menu = [self buildMenu:children];
        }
        else if ([spec[@"click"] isKindOfClass:[NSString class]]) {
            button.enabled = YES;
            button.target = self;
            button.action = @selector(statusItemButtonClicked:);
            [button sendActionOn:NSEventMaskLeftMouseUp];
        }
    }
}

- (void)setIcon:(NSString *)icon forName:(NSString *)name
{
    id object = self.objectsByName[name];
    if ([object isKindOfClass:[NSStatusItem class]]) {
        [self setVisibleText:(icon ?: @"") onStatusButton:((NSStatusItem *)object).button];
    }
    else if ([object isKindOfClass:[NSMenuItem class]]) {
        NSMenuItem *item = (NSMenuItem *)object;
        if ([item.view isKindOfClass:[DDStayMenuItemView class]]) {
            [(DDStayMenuItemView *)item.view setMenuTitle:(icon ?: @"")];
        }
        else {
            item.title = icon ?: @"";
        }
    }
}

- (void)setPayloadsHint:(NSString *)hint detail:(NSString *)detail forName:(NSString *)name
{
    // The payloads command is the authority on the item's
    // current detail: record it by name first, so the detail
    // presentation path (the detail command, and the rig
    // session behind it) resolves the same payload the hint
    // item carries, whether or not the item has a hint
    // surface to update.
    self.detailsByName[name] = detail ?: @"";
    id object = self.objectsByName[name];
    if (![object isKindOfClass:[NSMenuItem class]]) return;
    NSMenuItem *item = (NSMenuItem *)object;
    // The payloads live on the hint submenu's item itself: the
    // hint as its title, the detail in its representedObject.
    // The dictionary in the representedObject is the hint
    // item's mark - a real submenu's first item never carries
    // one - so only the hint surface is ever updated here. If
    // the submenu is open at the time, the item the user is
    // looking at takes the fresh pair in place, and a click
    // then opens the fresh detail, never the fallback text.
    NSMenuItem *hintItem = item.submenu.itemArray.firstObject;
    if (![hintItem.representedObject isKindOfClass:[NSDictionary class]]) return;
    NSString *title = hint.length ? hint
        : [[(detail ?: @"") componentsSeparatedByString:@"\n"] firstObject] ?: @"";
    hintItem.title = title;
    hintItem.representedObject =
        @{ @"name" : name, @"detail" : (detail ?: @"") };
}

- (void)removeName:(NSString *)name
{
    id object = self.objectsByName[name];
    if (!object) return;

    if ([object isKindOfClass:[NSStatusItem class]]) {
        [[NSStatusBar systemStatusBar] removeStatusItem:(NSStatusItem *)object];
        [self.topLevelNames removeObject:name];
    }
    else if ([object isKindOfClass:[NSMenuItem class]]) {
        NSMenuItem *item = (NSMenuItem *)object;
        if (item.menu) [item.menu removeItem:item];
    }
    [self.objectsByName removeObjectForKey:name];
    [self.detailsByName removeObjectForKey:name];
}

- (void)handleCommand:(NSDictionary *)command
{
    NSString *op = [command[@"op"] isKindOfClass:[NSString class]] ? command[@"op"] : @"";

    if ([op isEqualToString:@"run"]) {
        NSArray *items = [command[@"items"] isKindOfClass:[NSArray class]] ? command[@"items"] : @[];
        [self installSettings:items];
        return;
    }
    if ([op isEqualToString:@"icon"]) {
        NSString *name = [command[@"name"] isKindOfClass:[NSString class]] ? command[@"name"] : nil;
        NSString *icon = [command[@"icon"] isKindOfClass:[NSString class]] ? command[@"icon"] : @"";
        if (name.length) [self setIcon:icon forName:name];
        return;
    }
    if ([op isEqualToString:@"payloads"]) {
        NSString *name = [command[@"name"] isKindOfClass:[NSString class]] ? command[@"name"] : nil;
        NSString *hint = [command[@"hint"] isKindOfClass:[NSString class]] ? command[@"hint"] : @"";
        NSString *detail = [command[@"detail"] isKindOfClass:[NSString class]] ? command[@"detail"] : @"";
        if (name.length) [self setPayloadsHint:hint detail:detail forName:name];
        return;
    }
    if ([op isEqualToString:@"detail"]) {
        NSString *name = [command[@"name"] isKindOfClass:[NSString class]] ? command[@"name"] : nil;
        // The detail command opens the named item's detail
        // window through the same presentation path as the
        // hint click, on the payload the payloads command
        // last recorded for the item, and reports the
        // presentation's verified outcome. An item the
        // helper does not hold cannot be presented: the
        // failure is reported, never a silent blank. The
        // presentation is modeless, so a successor is
        // presented at once on the reused window: a
        // standing presentation is displaced by the
        // presentation itself, and the drain's own order
        // is already the order the commands arrived in.
        if (!name.length || (!self.objectsByName[name] && !self.detailsByName[name])) {
            [self emitEvent:@{
                @"event" : @"detail-failed",
                @"name" : (name ?: @""),
                @"reason" : @"no item is held under that name",
            }];
            return;
        }
        [self presentDetailForName:name text:(self.detailsByName[name] ?: @"") report:YES];
        return;
    }
    if ([op isEqualToString:@"detail-close"]) {
        // Ends the presentation as the window's Close
        // button does: closing the window reports the
        // closing in windowWillClose:.
        if (self.detailWindow) [self.detailWindow close];
        return;
    }
    if ([op isEqualToString:@"remove"]) {
        NSString *name = [command[@"name"] isKindOfClass:[NSString class]] ? command[@"name"] : nil;
        if (name.length) [self removeName:name];
        return;
    }
    if ([op isEqualToString:@"stop"]) {
        [self removeAllStatusItems];
        [NSApp terminate:nil];
        return;
    }
}

- (void)consumeInputData:(NSData *)data
{
    if (data.length == 0) {
        [NSApp terminate:nil];
        return;
    }

    [self.inputBuffer appendData:data];
    while (YES) {
        const unsigned char *bytes = self.inputBuffer.bytes;
        NSUInteger length = self.inputBuffer.length;
        NSUInteger newline = NSNotFound;
        for (NSUInteger i = 0; i < length; i++) {
            if (bytes[i] == '\n') { newline = i; break; }
        }
        if (newline == NSNotFound) break;

        NSData *lineData = [self.inputBuffer subdataWithRange:NSMakeRange(0, newline)];
        [self.inputBuffer replaceBytesInRange:NSMakeRange(0, newline + 1) withBytes:NULL length:0];

        NSError *error = nil;
        id json = [NSJSONSerialization JSONObjectWithData:lineData options:0 error:&error];
        if (error || ![json isKindOfClass:[NSDictionary class]]) continue;

        // Commands are handled from the main run loop in
        // the default mode, not from the main dispatch
        // queue: the run loop does not drain the dispatch
        // queue on its own turn, so a command handed over
        // through the queue - a detail-close above all -
        // can wait behind work that only that command can
        // end (issue 452, proof 827, under the modal
        // session this helper no longer runs: the queued
        // close never ran, and the next detail command
        // was never dispatched).
        // The queue is fed from this handler's context
        // while the drain runs on the main run loop: the
        // add and the drain's pop are each locked, never
        // across a command's handling, so the two never
        // race and no command of a burst is lost.
        @synchronized(self.commandQueue) {
            [self.commandQueue addObject:(NSDictionary *)json];
        }
        [self scheduleCommandDrainInModes:@[ NSDefaultRunLoopMode ]];
    }
}

- (void)scheduleCommandDrainInModes:(NSArray<NSString *> *)modes
{
    [self performSelectorOnMainThread:@selector(processCommandQueue)
                           withObject:nil
                        waitUntilDone:NO
                                modes:modes];
}

- (void)processCommandQueue
{
    // One at a time, off the front: a command appended
    // while an earlier one is being handled - a startup
    // burst above all - is never caught between a copy of
    // the queue and a clear of it and dropped unhandled.
    // A dropped command is a silent failure, the family
    // this ticket exists to kill. The pop is locked, the
    // handling is not: the lock never spans handleCommand.
    for (;;) {
        NSDictionary *command = nil;
        @synchronized(self.commandQueue) {
            if (self.commandQueue.count) {
                command = self.commandQueue.firstObject;
                [self.commandQueue removeObjectAtIndex:0];
            }
        }
        if (!command) return;
        [self handleCommand:command];
        if (self.drainDeferred) {
            // A handling deferred the rest of the queue
            // behind itself: the rest of the queue keeps
            // its order behind it, and the drain resumes
            // in the default mode only.
            self.drainDeferred = NO;
            [self scheduleCommandDrainInModes:@[ NSDefaultRunLoopMode ]];
            return;
        }
    }
}

- (void)start
{
    NSFileHandle *stdinHandle = [NSFileHandle fileHandleWithStandardInput];
    __weak typeof(self) weakSelf = self;
    stdinHandle.readabilityHandler = ^(NSFileHandle *handle) {
        NSData *data = handle.availableData;
        [weakSelf consumeInputData:data];
    };
}

@end

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        (void)argc;
        (void)argv;
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        DDSystemMenuControllerInstance = [[DDSystemMenuController alloc] init];
        [DDSystemMenuControllerInstance start];
        [app run];
        DDSystemMenuControllerInstance = nil;
    }
    return 0;
}
