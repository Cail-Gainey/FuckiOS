// 自定义黑色卡片与三行弹幕；不接管窗口焦点，也不修改系统活动视图。
#import "DNOverlay.h"
#import "DNPrivate.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>

/** 全屏透明窗口仅允许已登记的控件接收触摸。 */
@interface DNWindow : UIWindow
@property (nonatomic, strong) NSMutableArray<UIView *> *touchTargets;
@end
@implementation DNWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    for (UIView *target in self.touchTargets.reverseObjectEnumerator) {
        if (!target.hidden && target.alpha > 0.01) {
            CGPoint local = [target convertPoint:point fromView:self];
            UIView *hit = [target hitTest:local withEvent:event];
            if (hit) return hit;
        }
    }
    return nil;
}
@end
/** 随所属 SpringBoard 场景旋转，不创建额外应用场景。 */
@interface DNOverlayController : UIViewController
@end
@implementation DNOverlayController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
- (BOOL)shouldAutorotate { return YES; }
@end
/** 绑定来源标识，避免手势误操作已换位的通知。 */
@interface DNCard : UIControl
@property (nonatomic, copy) NSString *bundle;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic) BOOL secondary;
@property (nonatomic) BOOL codeOnly;
@property (nonatomic, strong) DNNotice *notice;
@end
@implementation DNCard
@end

@interface DNOverlay ()
@property (nonatomic, strong) DNWindow *window;
@property (nonatomic, strong) DNCard *mainCard;
@property (nonatomic, strong) DNCard *secondaryCard;
@property (nonatomic, strong) NSMutableArray<DNNotice *> *waiting;
@property (nonatomic, strong) NSMutableArray<DNCard *> *lanes;
@property (nonatomic, strong) NSMutableSet<NSString *> *danmakuIDs;
@property (nonatomic, readwrite) BOOL landscape;
@property (nonatomic) NSUInteger generation;
@end
@implementation DNOverlay
- (instancetype)init {
    if ((self = [super init])) { _waiting = [NSMutableArray array]; _lanes = [NSMutableArray array]; _danmakuIDs = [NSMutableSet set]; }
    return self;
}

/** 找到主屏幕的可见场景后才创建窗口，失败时保留系统横幅。 */
- (BOOL)ensureWindow {
    if (self.window) return self.window.windowScene.activationState == UISceneActivationStateForegroundActive && !self.window.hidden;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        if (windowScene.screen != UIScreen.mainScreen) continue;
        self.window = [[DNWindow alloc] initWithWindowScene:windowScene];
        self.window.frame = windowScene.coordinateSpace.bounds;
        self.window.backgroundColor = UIColor.clearColor;
        self.window.windowLevel = UIWindowLevelAlert + 1;
        self.window.touchTargets = [NSMutableArray array];
        self.window.rootViewController = [DNOverlayController new];
        self.window.rootViewController.view.backgroundColor = UIColor.clearColor;
        self.window.hidden = NO;
        [self.window.rootViewController.view layoutIfNeeded];
        [self updateOrientation];
        return !self.window.hidden && self.window.rootViewController.view.window != nil;
    }
    return NO;
}
- (BOOL)updateOrientation {
    UIInterfaceOrientation orientation = self.window.windowScene.interfaceOrientation;
    BOOL landscape = UIInterfaceOrientationIsLandscape(orientation);
    BOOL changed = landscape != self.landscape; self.landscape = landscape;
    return changed;
}
- (BOOL)prepare { if (![self ensureWindow]) return NO; [self updateOrientation]; return YES; }
- (NSArray<DNNotice *> *)danmakuNotices {
    NSMutableArray *notices = [self.waiting mutableCopy];
    for (DNCard *card in self.lanes) if (card.notice) [notices addObject:card.notice];
    return [notices copy];
}

/** 一张卡片内顺序完成图标、文本和手势布局，避免碎片化视图工厂。 */
- (DNCard *)cardForNotice:(DNNotice *)notice frame:(CGRect)frame minimal:(BOOL)minimal secondary:(BOOL)secondary {
    DNCard *card = [[DNCard alloc] initWithFrame:frame];
    card.bundle = notice.bundle; card.identifier = notice.identifier; card.secondary = secondary; card.notice = notice;
    card.backgroundColor = UIColor.blackColor; card.layer.cornerRadius = minimal ? frame.size.height / 2 : 28;
    card.clipsToBounds = YES; card.accessibilityLabel = secondary ? @"切换副岛" : notice.code.length ? @"复制验证码" : notice.title;
    UIImageView *icon = [[UIImageView alloc] initWithFrame:CGRectMake(secondary ? 8 : 12, minimal ? 8 : 16, 26, 26)];
    SEL iconSelector = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if (DNMethodMatches(object_getClass(UIImage.class), iconSelector, "@", "@id")) {
        @try { icon.image = ((id (*)(id, SEL, id, int, CGFloat))objc_msgSend)(UIImage.class, iconSelector, notice.bundle, 2, UIScreen.mainScreen.scale); }
        @catch (__unused NSException *exception) {}
    }
    if (!icon.image) icon.image = [UIImage systemImageNamed:@"app.fill"];
    icon.tintColor = UIColor.whiteColor; icon.layer.cornerRadius = 6; icon.clipsToBounds = YES; [card addSubview:icon];
    if (!secondary) {
        UILabel *count = [[UILabel alloc] initWithFrame:CGRectMake(frame.size.width - 48, 10, 36, 22)];
        count.text = [NSString stringWithFormat:@"%lu", (unsigned long)notice.identifiers.count]; count.textAlignment = NSTextAlignmentRight;
        count.textColor = UIColor.whiteColor; count.font = [UIFont boldSystemFontOfSize:14]; [card addSubview:count];
        if (!minimal || notice.code.length) {
            UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, minimal ? 9 : 54, frame.size.width - 32, 22)];
            title.textColor = UIColor.whiteColor; title.font = [UIFont boldSystemFontOfSize:15];
            title.text = notice.code.length ? notice.code : notice.title; title.lineBreakMode = NSLineBreakByTruncatingTail;
            if (minimal) title.frame = CGRectMake(44, 9, frame.size.width - 98, 22);
            [card addSubview:title];
            if (!minimal) {
                UILabel *body = [[UILabel alloc] initWithFrame:CGRectMake(16, 80, frame.size.width - 32, 40)];
                body.textColor = [UIColor colorWithWhite:0.85 alpha:1]; body.font = [UIFont systemFontOfSize:13];
                body.numberOfLines = 2; body.text = notice.code.length ? @"点击复制验证码" : notice.body; [card addSubview:body];
            }
            if (notice.code.length) {
                // 在自己的裁剪区域横向循环，未展示正文，锁屏由运行时立即清空。
                CABasicAnimation *scroll = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
                scroll.fromValue = @10; scroll.toValue = @(-28); scroll.duration = 2.4; scroll.autoreverses = YES;
                scroll.repeatCount = HUGE_VALF; [title.layer addAnimation:scroll forKey:@"verificationScroll"];
                card.accessibilityValue = notice.code;
            }
        }
    }
    [card addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
    UISwipeGestureRecognizer *up = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
    up.direction = UISwipeGestureRecognizerDirectionUp; [card addGestureRecognizer:up];
    if (!minimal && !secondary) {
        UISwipeGestureRecognizer *down = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(pulled:)];
        down.direction = UISwipeGestureRecognizerDirectionDown; [card addGestureRecognizer:down];
    }
    return card;
}
- (BOOL)showState:(DNState *)state config:(NSDictionary *)config expanded:(BOOL)expanded {
    if (!state.main) {
        [self.window.touchTargets removeObject:self.mainCard]; [self.window.touchTargets removeObject:self.secondaryCard];
        [self.mainCard removeFromSuperview]; [self.secondaryCard removeFromSuperview]; self.mainCard = nil; self.secondaryCard = nil;
        return YES;
    }
    if (![self prepare]) return NO;
    if (self.landscape) return NO;
    UIView *root = self.window.rootViewController.view;
    CGFloat width = root.bounds.size.width;
    BOOL minimal = [config[@"mode"] isEqual:@"minimal"] && !expanded && !state.main.code.length;
    CGFloat cardWidth = minimal ? MIN(230, width - 100) : width - (state.secondary ? 84 : 32);
    CGRect frame = CGRectMake((width - cardWidth) / 2 - (state.secondary ? 24 : 0), 11, cardWidth, minimal ? 42 : 132);
    DNCard *main = [self cardForNotice:state.main frame:frame minimal:minimal secondary:NO];
    DNCard *secondary = state.secondary ? [self cardForNotice:state.secondary frame:CGRectMake(CGRectGetMaxX(frame) + 8, 11, 42, 42) minimal:YES secondary:YES] : nil;
    if (!main) return NO;
    [self.window.touchTargets removeObject:self.mainCard]; [self.window.touchTargets removeObject:self.secondaryCard];
    [self.mainCard removeFromSuperview]; [self.secondaryCard removeFromSuperview];
    self.mainCard = main; self.secondaryCard = secondary;
    [root addSubview:main]; [self.window.touchTargets addObject:main];
    if (secondary) { [root addSubview:secondary]; [self.window.touchTargets addObject:secondary]; }
    return main.window != nil;
}
- (void)tapped:(DNCard *)card {
    if (DNIsLocked()) return;
    if (card.secondary) { if (self.swap) self.swap(); }
    else if (card.accessibilityValue.length) { if (self.copyCode) self.copyCode(card.bundle, card.identifier); }
    else if (self.activate) self.activate(card.bundle, NO);
}
- (void)swiped:(UISwipeGestureRecognizer *)gesture {
    DNCard *card = (DNCard *)gesture.view;
    if (self.dismiss) self.dismiss(card.bundle, card.identifier);
}
- (void)pulled:(UISwipeGestureRecognizer *)gesture { if (!DNIsLocked() && self.activate) self.activate(((DNCard *)gesture.view).bundle, YES); }

/** 普通弹幕不登记触摸目标；验证码单独固定在顶部且可复制。 */
- (BOOL)enqueueDanmaku:(DNNotice *)notice {
    if ([self.danmakuIDs containsObject:notice.identifier]) return YES;
    if (self.waiting.count + self.lanes.count >= 32 || ![self ensureWindow] || !self.landscape) return NO;
    [self.waiting addObject:[notice copy]]; [self.danmakuIDs addObject:notice.identifier];
    [self fillLanes]; return YES;
}
/** 每行同时最多一条通知，动画结束后从 FIFO 队列补位。 */
- (void)fillLanes {
    if (!self.waiting.count || self.lanes.count >= 3 || !self.landscape || DNIsLocked()) return;
    UIView *root = self.window.rootViewController.view;
    while (self.waiting.count && self.lanes.count < 3) {
        DNNotice *notice = self.waiting.firstObject; [self.waiting removeObjectAtIndex:0];
        if (notice.code.length && notice.received + 60 <= NSDate.date.timeIntervalSince1970) { [self.danmakuIDs removeObject:notice.identifier]; continue; }
        CGFloat width = MIN(400, root.bounds.size.width - 100), screenWidth = root.bounds.size.width;
        NSMutableIndexSet *used = [NSMutableIndexSet indexSet]; for (DNCard *active in self.lanes) [used addIndex:(NSUInteger)active.tag];
        NSUInteger row = 0; while ([used containsIndex:row]) row++;
        BOOL code = notice.code.length > 0;
        DNCard *card = [self cardForNotice:notice frame:CGRectMake(code ? (screenWidth - width) / 2 : screenWidth, 8 + row * 48, width, 40) minimal:YES secondary:NO];
        card.tag = (NSInteger)row; card.codeOnly = code;
        if (!code) {
            UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(46, 8, width - 58, 24)];
            label.text = [NSString stringWithFormat:@"%@  %@", notice.title, notice.body]; label.font = [UIFont systemFontOfSize:14];
            label.textColor = UIColor.whiteColor; [card addSubview:label]; card.userInteractionEnabled = NO;
        }
        [root addSubview:card]; [self.lanes addObject:card];
        if (code) [self.window.touchTargets addObject:card];
        NSUInteger generation = self.generation;
        void (^finish)(void) = ^{
            if (generation != self.generation || ![self.lanes containsObject:card]) return;
            [self.window.touchTargets removeObject:card]; [card removeFromSuperview]; [self.lanes removeObject:card];
            [self.danmakuIDs removeObject:card.identifier]; [self fillLanes];
        };
        if (code) {
            NSTimeInterval duration = MAX(0, notice.received + 60 - NSDate.date.timeIntervalSince1970);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(duration * NSEC_PER_SEC)), dispatch_get_main_queue(), finish);
        } else {
            [UIView animateWithDuration:7 delay:0 options:UIViewAnimationOptionCurveLinear | UIViewAnimationOptionAllowUserInteraction animations:^{
                card.frame = CGRectMake(-width, card.frame.origin.y, width, 40);
            } completion:^(BOOL finished) { finish(); }];
        }
    }
}
- (void)withdrawIdentifier:(NSString *)identifier {
    NSIndexSet *indexes = [self.waiting indexesOfObjectsPassingTest:^BOOL(DNNotice *notice, NSUInteger index, BOOL *stop) { return [notice.identifier isEqual:identifier]; }];
    [self.waiting removeObjectsAtIndexes:indexes];
    for (DNCard *card in self.lanes.copy) if ([card.identifier isEqual:identifier]) {
        [self.window.touchTargets removeObject:card]; [card.layer removeAllAnimations]; [card removeFromSuperview]; [self.lanes removeObject:card];
    }
    [self.danmakuIDs removeObject:identifier]; [self fillLanes];
}
- (void)hide {
    self.generation++; self.window.hidden = YES; self.window = nil; self.mainCard = nil; self.secondaryCard = nil;
    [self.waiting removeAllObjects]; [self.lanes removeAllObjects]; [self.danmakuIDs removeAllObjects];
}
@end
