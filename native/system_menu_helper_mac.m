#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <unistd.h>

@class DDSystemMenuController;

@interface DDStayMenuItemView : NSView
@property(nonatomic, copy) NSString *itemName;
@property(nonatomic, copy) NSString *displayTitle;
@property(nonatomic, copy) NSString *hintText;
@property(nonatomic, copy) NSString *detailText;
@property(nonatomic, assign) BOOL hasClick;
@property(nonatomic, assign) BOOL clickStay;
@property(nonatomic, weak) DDSystemMenuController *controller;
@property(nonatomic, assign) BOOL highlighted;
@property(nonatomic, strong) NSTrackingArea *trackingArea;
- (instancetype)initWithName:(NSString *)name
                       title:(NSString *)title
                  controller:(DDSystemMenuController *)controller;
- (void)setMenuTitle:(NSString *)title;
- (void)setHint:(NSString *)hint detail:(NSString *)detail;
@end

@interface DDHintPanelView : NSView
@property(nonatomic, weak) DDSystemMenuController *controller;
@property(nonatomic, strong) NSTrackingArea *trackingArea;
@end

@interface DDSystemMenuController : NSObject <NSWindowDelegate>
@property(nonatomic, strong) NSMutableData *inputBuffer;
@property(nonatomic, strong) NSMutableDictionary<NSString *, id> *objectsByName;
@property(nonatomic, strong) NSMutableSet<NSString *> *topLevelNames;
@property(nonatomic, strong) NSPanel *hintPanel;
@property(nonatomic, strong) NSTextField *hintPanelLabel;
@property(nonatomic, copy) NSString *hintItemName;
@property(nonatomic, copy) NSString *hintDetailText;
@property(nonatomic, assign) BOOL hintPanelShown;
@property(nonatomic, strong) id hintClickMonitor;
@property(nonatomic, strong) NSWindow *detailWindow;
@property(nonatomic, strong) NSTextView *detailTextView;
@property(nonatomic, assign) BOOL detailModalActive;
- (void)emitClick:(NSString *)name;
- (void)hoverEnteredForView:(DDStayMenuItemView *)view;
- (void)hoverExitedForView:(DDStayMenuItemView *)view;
- (void)hintPanelClicked;
- (void)hintPanelHovered;
- (void)hintPanelUnhovered;
- (void)hideHintPanelImmediately;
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

- (void)setHint:(NSString *)hint detail:(NSString *)detail
{
    self.hintText = hint ?: @"";
    self.detailText = detail ?: @"";
}

- (void)mouseEntered:(NSEvent *)event
{
    (void)event;
    self.highlighted = YES;
    self.needsDisplay = YES;
    [self.controller hoverEnteredForView:self];
}

- (void)mouseExited:(NSEvent *)event
{
    (void)event;
    self.highlighted = NO;
    self.needsDisplay = YES;
    [self.controller hoverExitedForView:self];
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
        [self.controller hideHintPanelImmediately];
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

@implementation DDHintPanelView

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
    [self.controller hintPanelHovered];
}

- (void)mouseExited:(NSEvent *)event
{
    (void)event;
    [self.controller hintPanelUnhovered];
}

- (void)mouseDown:(NSEvent *)event
{
    (void)event;
    [self.controller hintPanelClicked];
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
    return self;
}

- (void)emitClick:(NSString *)name
{
    if (!name.length) return;

    NSDictionary *event = @{ @"event": @"click", @"name": name };
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:event options:0 error:&error];
    if (error || !data) return;

    (void)write(STDOUT_FILENO, data.bytes, data.length);
    (void)write(STDOUT_FILENO, "\n", 1);
}

// The hover hint panel: one borderless, non-activating panel,
// reused for every entry. It is shown as a child window of the
// menu window, beside the menu at the hovered entry's height, so
// it travels with the menu and can itself be clicked while the
// menu is open. It fades in on hover and fades out when the
// pointer leaves the entry; clicking it opens the entry's
// detail text in the modal detail window.
- (NSPanel *)hintPanelOrCreate
{
    if (self.hintPanel) return self.hintPanel;

    NSPanel *panel = [[NSPanel alloc]
        initWithContentRect:NSMakeRect(0.0, 0.0, 280.0, 40.0)
                  styleMask:(NSWindowStyleMaskBorderless |
                             NSWindowStyleMaskNonactivatingPanel)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    panel.backgroundColor = [NSColor controlBackgroundColor];
    panel.level = NSStatusWindowLevel;
    panel.hidesOnDeactivate = NO;
    panel.alphaValue = 0.0;

    DDHintPanelView *content = [[DDHintPanelView alloc] initWithFrame:panel.contentView.bounds];
    content.controller = self;
    content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    NSTextField *label = [NSTextField wrappingLabelWithString:@""];
    label.frame = NSInsetRect(content.bounds, 10.0, 8.0);
    label.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    label.font = [NSFont menuFontOfSize:0.0];
    label.textColor = [NSColor textColor];
    [content addSubview:label];
    panel.contentView = content;

    self.hintPanel = panel;
    self.hintPanelLabel = label;
    return panel;
}

- (void)hoverEnteredForView:(DDStayMenuItemView *)view
{
    NSString *hint = view.hintText ?: @"";
    NSString *detail = view.detailText ?: @"";
    if (!hint.length && !detail.length) return;

    self.hintItemName = view.itemName;
    self.hintDetailText = detail;

    NSPanel *panel = [self hintPanelOrCreate];
    NSString *text = hint.length ? hint : detail;
    self.hintPanelLabel.stringValue = text;

    // Size the panel to the text at a fixed wrap width, and place
    // it beside the menu window at the hovered entry's height,
    // flipping to the menu's other side when it would leave the
    // screen.
    CGFloat wrapWidth = 280.0 - 20.0;
    NSDictionary *attrs = @{ NSFontAttributeName: [NSFont menuFontOfSize:0.0] };
    NSRect measured = [text boundingRectWithSize:NSMakeSize(wrapWidth, CGFLOAT_MAX)
                                         options:NSStringDrawingUsesLineFragmentOrigin
                                      attributes:attrs
                                         context:nil];
    CGFloat height = MAX(30.0, ceil(measured.size.height) + 16.0);

    NSWindow *menuWindow = view.window;
    NSRect viewOnScreen = [menuWindow convertRectToScreen:[view convertRect:view.bounds toView:nil]];
    NSRect menuFrame = menuWindow.frame;
    NSScreen *screen = menuWindow.screen ?: [NSScreen mainScreen];
    NSRect visible = screen.visibleFrame;

    CGFloat x = NSMaxX(menuFrame) + 4.0;
    if (x + 280.0 > NSMaxX(visible)) x = NSMinX(menuFrame) - 280.0 - 4.0;
    CGFloat y = NSMaxY(viewOnScreen) - height;
    if (y < NSMinY(visible)) y = NSMinY(visible);
    if (y + height > NSMaxY(visible)) y = NSMaxY(visible) - height;

    [panel setFrame:NSMakeRect(x, y, 280.0, height) display:NO];
    [panel.parentWindow removeChildWindow:panel];
    [menuWindow addChildWindow:panel ordered:NSWindowAbove];

    self.hintPanelShown = YES;
    [panel orderFrontRegardless];
    [self installHintClickMonitor];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.15;
        panel.animator.alphaValue = 1.0;
    } completionHandler:nil];
}

// While the menu is tracking, a mouse down outside the menu
// window's frame is the menu's own dismissal: the hint panel
// sits beside the menu, outside that frame, so a click aimed at
// the panel closes the menu and the panel never sees the click
// at all (Peter's rig, at a45c1f4c: three genuine attempts, each
// closed the menu and opened nothing). The panel's clicks are
// therefore taken at the one point that runs before the menu's
// dismissal - a local event monitor, installed only while the
// panel is shown. A click inside the panel's frame is consumed
// and handed to the panel synchronously, so the modal session
// runs inside this event's dispatch, with the menu's tracking
// suspended below it on the stack and still standing when the
// session ends; every other click passes through untouched, so
// the menu's own dismissal and item clicks behave as always.
// The panel view's own mouseDown remains as the delivery path
// on any system that does deliver the click to the panel - the
// monitor consumes the event first, so the two never both fire.
- (void)installHintClickMonitor
{
    if (self.hintClickMonitor) return;
    __weak typeof(self) weakSelf = self;
    self.hintClickMonitor = [NSEvent
        addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown
        handler:^NSEvent *(NSEvent *event) {
            DDSystemMenuController *controller = weakSelf;
            if (!controller) return event;
            NSPanel *panel = controller.hintPanel;
            if (panel.isVisible
                && NSPointInRect([NSEvent mouseLocation], panel.frame)) {
                [controller hintPanelClicked];
                return nil;
            }
            return event;
        }];
}

- (void)removeHintClickMonitor
{
    if (!self.hintClickMonitor) return;
    [NSEvent removeMonitor:self.hintClickMonitor];
    self.hintClickMonitor = nil;
}

- (void)hoverExitedForView:(DDStayMenuItemView *)view
{
    if (![self.hintItemName isEqualToString:view.itemName]) return;
    [self fadeOutHintPanel];
}

- (void)fadeOutHintPanel
{
    if (!self.hintPanel) return;
    // The item name and detail text are kept while the panel
    // fades: the pointer may be crossing from the entry into the
    // panel to click it, and the click must still find them.
    // They are cleared when the panel is hidden outright, and
    // replaced by the next hover.
    self.hintPanelShown = NO;
    NSPanel *panel = self.hintPanel;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.2;
        panel.animator.alphaValue = 0.0;
    } completionHandler:^{
        // A hover that re-showed the panel during the fade leaves
        // it shown; only a still-hidden panel is ordered out.
        if (!self.hintPanelShown) {
            [panel orderOut:nil];
            [panel.parentWindow removeChildWindow:panel];
            [self removeHintClickMonitor];
        }
    }];
}

- (void)hideHintPanelImmediately
{
    [self removeHintClickMonitor];
    if (!self.hintPanel) return;
    self.hintPanelShown = NO;
    self.hintItemName = nil;
    self.hintDetailText = nil;
    [self.hintPanel orderOut:nil];
    [self.hintPanel.parentWindow removeChildWindow:self.hintPanel];
    self.hintPanel.alphaValue = 0.0;
}

- (void)hintPanelHovered
{
    if (!self.hintItemName.length) return;
    self.hintPanelShown = YES;
    NSPanel *panel = self.hintPanel;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.15;
        panel.animator.alphaValue = 1.0;
    } completionHandler:nil];
}

- (void)hintPanelUnhovered
{
    [self fadeOutHintPanel];
}

- (void)hintPanelClicked
{
    NSString *detail = self.hintDetailText ?: @"";
    NSString *name = self.hintItemName ?: @"";
    if (!detail.length) return;
    [self hideHintPanelImmediately];
    [self presentDetailForName:name text:detail];
}

// The detail window: the entry's full captured text in a
// scrollable, read-only text view, with a Close button. It runs
// as an application-modal session; closing it stops the session
// and hands control back to the menu exactly as it stood - the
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
    self.detailWindow = window;
    self.detailTextView = textView;
    return window;
}

- (void)presentDetailForName:(NSString *)name text:(NSString *)text
{
    NSWindow *window = [self detailWindowOrCreate];
    window.title = name ?: @"";
    self.detailTextView.string = text ?: @"";
    [window center];
    self.detailModalActive = YES;
    [NSApp runModalForWindow:window];
    self.detailModalActive = NO;
}

- (void)closeDetail:(id)sender
{
    (void)sender;
    // Closing the window ends the modal session in
    // windowWillClose:, whichever control closed it.
    [self.detailWindow close];
}

- (void)windowWillClose:(NSNotification *)notification
{
    if (notification.object == self.detailWindow && self.detailModalActive) {
        [NSApp stopModal];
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
    [self hideHintPanelImmediately];
    for (NSString *name in [self.topLevelNames allObjects]) {
        id object = self.objectsByName[name];
        if ([object isKindOfClass:[NSStatusItem class]]) {
            [[NSStatusBar systemStatusBar] removeStatusItem:(NSStatusItem *)object];
        }
    }
    [self.objectsByName removeAllObjects];
    [self.topLevelNames removeAllObjects];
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

        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:icon action:nil keyEquivalent:@""];
        self.objectsByName[name] = item;

        NSArray *children = [spec[@"menu"] isKindOfClass:[NSArray class]] ? spec[@"menu"] : nil;
        if (children) {
            item.submenu = [self buildMenu:children];
            item.enabled = YES;
        }
        else if ([spec[@"click"] isKindOfClass:[NSString class]] || hint.length || detail.length) {
            item.enabled = YES;
            if (clickStay || hint.length || detail.length) {
                // The entry carries a view when it must stay open
                // on a click, or when it carries hover payloads:
                // the view is what receives the hover, shows the
                // hint panel and forwards the click. Entries with
                // neither keep the standard item below, unchanged.
                DDStayMenuItemView *view = [[DDStayMenuItemView alloc]
                    initWithName:name title:icon controller:self];
                view.clickStay = clickStay;
                view.hasClick = [spec[@"click"] isKindOfClass:[NSString class]];
                [view setHint:hint detail:detail];
                item.view = view;
            }
            else {
                item.target = self;
                item.action = @selector(menuItemClicked:);
                item.representedObject = name;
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
        if (!name.length) continue;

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
    id object = self.objectsByName[name];
    if ([object isKindOfClass:[NSMenuItem class]]) {
        NSMenuItem *item = (NSMenuItem *)object;
        if ([item.view isKindOfClass:[DDStayMenuItemView class]]) {
            [(DDStayMenuItemView *)item.view setHint:hint detail:detail];
        }
    }
    // If this entry's hint is on screen now, the panel and the
    // detail it would open take the fresh pair too, so what the
    // user is reading never lags the store the poll just read.
    if ([self.hintItemName isEqualToString:name] && self.hintPanel.isVisible) {
        self.hintDetailText = detail ?: @"";
        NSString *text = hint.length ? hint : detail;
        self.hintPanelLabel.stringValue = text ?: @"";
    }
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

        dispatch_async(dispatch_get_main_queue(), ^{
            [self handleCommand:(NSDictionary *)json];
        });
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
