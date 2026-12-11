#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <stdio.h>
#import <unistd.h>

// DIAGNOSTIC BUILD (diag/issue287-item3, not for the PR branch):
// item 3's click reaches the hint view's window but no detail
// window ever opens. These lines go to stderr (the stdout JSON
// event protocol stays untouched), prefixed DD287DIAG, one at
// each step of the click path, so a single rig drive names the
// step the chain breaks at.
#define DD287DIAG(...) do { \
    fprintf(stderr, "DD287DIAG " __VA_ARGS__); \
    fputc('\n', stderr); \
    fflush(stderr); \
} while (0)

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

// The hint surface: one menu item's view inside the hovered
// entry's submenu. A submenu window is a menu window, so it is
// the one surface beside a tracking menu that AppKit delivers
// clicks to while the parent menu stands open - a separate
// panel window beside the menu only ever reads as an outside
// dismissal (see the controller's note at the submenu build).
@interface DDHintItemView : NSView
@property(nonatomic, copy) NSString *itemName;
@property(nonatomic, copy) NSString *detailText;
@property(nonatomic, weak) DDSystemMenuController *controller;
@property(nonatomic, strong) NSTextField *label;
- (instancetype)initWithName:(NSString *)name
                        hint:(NSString *)hint
                      detail:(NSString *)detail
                  controller:(DDSystemMenuController *)controller;
- (void)setHint:(NSString *)hint detail:(NSString *)detail;
@end

@interface DDSystemMenuController : NSObject <NSWindowDelegate>
@property(nonatomic, strong) NSMutableData *inputBuffer;
@property(nonatomic, strong) NSMutableDictionary<NSString *, id> *objectsByName;
@property(nonatomic, strong) NSMutableSet<NSString *> *topLevelNames;
@property(nonatomic, strong) NSWindow *detailWindow;
@property(nonatomic, strong) NSTextView *detailTextView;
@property(nonatomic, assign) BOOL detailModalActive;
- (void)emitClick:(NSString *)name;
- (void)openDetailForName:(NSString *)name detail:(NSString *)detail;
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
    DD287DIAG("entryview mouseDown name=%s hasClick=%d in_bounds=%d",
              self.itemName.UTF8String, self.hasClick,
              NSPointInRect(p, self.bounds));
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

@implementation DDHintItemView

- (instancetype)initWithName:(NSString *)name
                        hint:(NSString *)hint
                      detail:(NSString *)detail
                  controller:(DDSystemMenuController *)controller
{
    self = [super initWithFrame:NSMakeRect(0.0, 0.0, 280.0, 36.0)];
    if (!self) return nil;

    _itemName = [name copy];
    _controller = controller;

    NSTextField *label = [NSTextField wrappingLabelWithString:@""];
    label.font = [NSFont menuFontOfSize:0.0];
    label.textColor = [NSColor textColor];
    [self addSubview:label];
    _label = label;

    [self setHint:hint detail:detail];
    DD287DIAG("hintview init name=%s hint_len=%lu detail_len=%lu",
              name.UTF8String, (unsigned long)hint.length,
              (unsigned long)detail.length);
    return self;
}

- (BOOL)isFlipped { return YES; }

// Sizes the view to the hint text at the panel's wrap width:
// the submenu window takes its size from this view, so the
// hint reads as a panel beside the parent menu at the hovered
// entry's height - the placement the separate panel window had,
// in the one window class menu tracking delivers clicks to.
- (void)setHint:(NSString *)hint detail:(NSString *)detail
{
    NSString *text = hint.length ? hint
        : [[(detail ?: @"") componentsSeparatedByString:@"\n"] firstObject] ?: @"";
    self.detailText = detail ?: @"";
    self.label.stringValue = text;

    NSDictionary *attrs = @{ NSFontAttributeName: [NSFont menuFontOfSize:0.0] };
    NSRect measured = [text boundingRectWithSize:NSMakeSize(260.0, CGFLOAT_MAX)
                                         options:NSStringDrawingUsesLineFragmentOrigin
                                      attributes:attrs
                                         context:nil];
    CGFloat height = MAX(30.0, ceil(measured.size.height) + 16.0);
    self.frame = NSMakeRect(0.0, 0.0, 280.0, height);
    self.label.frame = NSInsetRect(self.bounds, 10.0, 8.0);
    self.needsDisplay = YES;
    DD287DIAG("hintview setHint detail_len=%lu text_len=%lu frame=%.0fx%.0f",
              (unsigned long)self.detailText.length,
              (unsigned long)text.length,
              self.frame.size.width, self.frame.size.height);
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSView *hit = [self hitTest:p];
    DD287DIAG("hintview mouseDown ENTER point=%.0f,%.0f bounds=%.0fx%.0f hit=%s detail_len=%lu",
              p.x, p.y, self.bounds.size.width, self.bounds.size.height,
              hit ? NSStringFromClass([hit class]).UTF8String : "(nil)",
              (unsigned long)self.detailText.length);
    if (!NSPointInRect(p, self.bounds)) {
        DD287DIAG("hintview mouseDown RETURN point outside bounds");
        return;
    }
    // A view inside a menu item owns its clicks: the menu does
    // not perform a selection for it and the chain stays open,
    // so the modal session this opens runs with the menu
    // standing, and closing the window returns to it untouched.
    DD287DIAG("hintview mouseDown CALL openDetail");
    [self.controller openDetailForName:self.itemName detail:self.detailText];
    DD287DIAG("hintview mouseDown RETURN openDetail returned");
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

// Why the hint lives in a submenu: while a menu is tracking,
// AppKit delivers clicks only inside menu windows. A separate
// panel window beside the menu - the first build's shape - is
// outside the menu window's frame, so a click aimed at it is
// taken by the tracking menu as an outside dismissal and the
// panel never sees it; a local event monitor does not see the
// click either, on Peter's rig evidence (five attempts at
// 841e1661, the menu closed every time and no window appeared -
// had the monitor consumed a click, it would have returned no
// event and the menu would have stood). A submenu window IS a
// menu window: the hovered entry's submenu opens beside the
// menu at the entry's height, its item's view receives the
// click during tracking, and because a view owns its clicks
// the chain is not dismissed for it. The detail window opens
// from that click, below.
- (void)openDetailForName:(NSString *)name detail:(NSString *)detail
{
    DD287DIAG("openDetail ENTER name=%s detail_len=%lu",
              name.UTF8String, (unsigned long)detail.length);
    if (!detail.length) {
        DD287DIAG("openDetail RETURN early: detail empty");
        return;
    }
    [self presentDetailForName:(name ?: @"") text:detail];
    DD287DIAG("openDetail RETURN presentDetail returned");
}

// The detail window: the entry's full captured text in a
// scrollable, read-only text view, with a Close button. It runs
// as an application-modal session; closing it stops the session
// and hands control back to the menu exactly as it stood - the
// helper's items are never rebuilt or removed for it.
- (NSWindow *)detailWindowOrCreate
{
    DD287DIAG("detailWindowOrCreate ENTER cached=%d", self.detailWindow != nil);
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
    DD287DIAG("detailWindowOrCreate CREATED window=%p", (__bridge void *)window);
    return window;
}

- (void)presentDetailForName:(NSString *)name text:(NSString *)text
{
    DD287DIAG("presentDetail ENTER name=%s text_len=%lu",
              name.UTF8String, (unsigned long)text.length);
    NSWindow *window = [self detailWindowOrCreate];
    DD287DIAG("presentDetail window=%p app_windows=%lu",
              (__bridge void *)window, (unsigned long)NSApp.windows.count);
    window.title = name ?: @"";
    self.detailTextView.string = text ?: @"";
    [window center];
    self.detailModalActive = YES;
    DD287DIAG("presentDetail CALL runModalForWindow");
    NSInteger response = [NSApp runModalForWindow:window];
    DD287DIAG("presentDetail runModal RETURNED response=%ld visible=%d",
              (long)response, window.isVisible);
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
    DD287DIAG("windowWillClose object_is_detail=%d modal_active=%d",
              notification.object == self.detailWindow, self.detailModalActive);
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
                // the view forwards the entry's own click, and the
                // payloads ride the submenu built below. Entries
                // with neither keep the standard item, unchanged.
                DDStayMenuItemView *view = [[DDStayMenuItemView alloc]
                    initWithName:name title:icon controller:self];
                view.clickStay = clickStay;
                view.hasClick = [spec[@"click"] isKindOfClass:[NSString class]];
                item.view = view;
            }
            else {
                item.target = self;
                item.action = @selector(menuItemClicked:);
                item.representedObject = name;
            }
            if (hint.length || detail.length) {
                // The hint surface: a one-item submenu whose
                // item's view carries the hint text and the
                // detail. Hovering the entry opens it beside the
                // menu at the entry's height, as a submenu does;
                // clicking its view opens the detail window (see
                // openDetailForName:). An entry that already has
                // a real submenu never reaches this branch.
                NSMenu *submenu = [[NSMenu alloc] initWithTitle:@""];
                submenu.autoenablesItems = NO;
                DDHintItemView *hintView = [[DDHintItemView alloc]
                    initWithName:name hint:hint detail:detail controller:self];
                NSMenuItem *hintItem = [[NSMenuItem alloc]
                    initWithTitle:(hint.length ? hint : @"") action:nil keyEquivalent:@""];
                hintItem.view = hintView;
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
    if (![object isKindOfClass:[NSMenuItem class]]) return;
    NSMenuItem *item = (NSMenuItem *)object;
    // The payloads live on the hint submenu's item view; a real
    // submenu's first item never carries that view class, so
    // only the hint surface is ever updated here. If the submenu
    // is open at the time, the view the user is looking at takes
    // the fresh pair in place.
    NSMenuItem *hintItem = item.submenu.itemArray.firstObject;
    if ([hintItem.view isKindOfClass:[DDHintItemView class]]) {
        [(DDHintItemView *)hintItem.view setHint:hint detail:detail];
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
