// 自定义 One UI 简洁风格灵动岛卡片与三行弹幕；不接管窗口焦点，也不修改系统活动视图。
#import "DNOverlay.h"
#import "DNPrivate.h"
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>

static const CGFloat DNIslandTop = 11.0;
static const CGFloat DNIslandPillWidth = 126.0;
static const CGFloat DNIslandPillHeight = 37.0;
static const CGFloat DNStandardHeight = 94.0;
static const CGFloat DNStandardRadius = 34.0;
static const CGFloat DNMinimalHeight = 40.0;
static const CGFloat DNSecondarySize = 40.0;

/** 返回物理灵动岛参考区域，用于卡片展开与收起动画锚点。 */
static CGRect DNPillFrameForWidth(CGFloat width) {
    return CGRectMake((width - DNIslandPillWidth) / 2.0, DNIslandTop, DNIslandPillWidth, DNIslandPillHeight);
}
/** 安全读取应用图标，私有方法不可用时回退系统符号图标。 */
static UIImage *DNIconForBundle(NSString *bundle, BOOL *isFallback) {
    UIImage *image = nil;
    SEL iconSelector = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if (bundle.length && DNMethodMatches(object_getClass(UIImage.class), iconSelector, "@", "@id")) {
        @try {
            image = ((id (*)(id, SEL, id, int, CGFloat))objc_msgSend)(UIImage.class, iconSelector, bundle, 2, UIScreen.mainScreen.scale);
        } @catch (__unused NSException *exception) {}
    }
    if (image) {
        if (isFallback) *isFallback = NO;
        return image;
    }
    if (isFallback) *isFallback = YES;
    return [UIImage systemImageNamed:@"app.fill"];
}
/** 从应用图标采样主色调，规范化亮度以适配深黑 OLED 边缘微光。 */
static UIColor *DNAccentColorForImage(UIImage *image, NSString *bundle, BOOL isFallback, NSMutableDictionary<NSString *, UIColor *> *cache) {
    UIColor *fallback = [UIColor colorWithRed:0.46 green:0.68 blue:1.0 alpha:1.0];
    if (isFallback || !image.CGImage) return fallback;
    if (bundle.length && cache[bundle]) return cache[bundle];
    uint8_t pixels[8 * 8 * 4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = space ? CGBitmapContextCreate(pixels, 8, 8, 8, 8 * 4, space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big) : NULL;
    if (space) CGColorSpaceRelease(space);
    if (!ctx) return fallback;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    CGContextDrawImage(ctx, CGRectMake(0, 0, 8, 8), image.CGImage);
    CGContextRelease(ctx);
    CGFloat sumR = 0, sumG = 0, sumB = 0, totalWeight = 0;
    for (NSUInteger i = 0; i < 64; i++) {
        uint8_t a = pixels[i * 4 + 3];
        if (a < 128) continue;
        CGFloat alpha = (CGFloat)a / 255.0;
        CGFloat r = MIN(1.0, (CGFloat)pixels[i * 4] / 255.0 / alpha);
        CGFloat g = MIN(1.0, (CGFloat)pixels[i * 4 + 1] / 255.0 / alpha);
        CGFloat b = MIN(1.0, (CGFloat)pixels[i * 4 + 2] / 255.0 / alpha);
        CGFloat maxC = MAX(r, MAX(g, b)), minC = MIN(r, MIN(g, b));
        CGFloat sat = maxC > 0.001 ? (maxC - minC) / maxC : 0.0;
        if (maxC < 0.16 || (sat < 0.08 && maxC > 0.90)) continue;
        CGFloat weight = sat * sat + 0.04;
        sumR += r * weight; sumG += g * weight; sumB += b * weight; totalWeight += weight;
    }
    UIColor *result = fallback;
    if (totalWeight > 0.01) {
        UIColor *raw = [UIColor colorWithRed:sumR / totalWeight green:sumG / totalWeight blue:sumB / totalWeight alpha:1.0];
        CGFloat h = 0, s = 0, v = 0, a = 0;
        if ([raw getHue:&h saturation:&s brightness:&v alpha:&a] && s >= 0.14) {
            result = [UIColor colorWithHue:h saturation:MAX(0.45, MIN(s, 0.85)) brightness:MAX(0.76, MIN(v, 0.96)) alpha:1.0];
        } else {
            result = [UIColor colorWithWhite:0.78 alpha:1.0];
        }
    }
    if (bundle.length) {
        if (cache.count >= 64) [cache removeAllObjects];
        cache[bundle] = result;
    }
    return result;
}
/** 构造图标视图，统一连续圆角与回退符号衬底。 */
static UIView *DNIconContainer(UIImage *image, BOOL isFallback, CGRect frame, CGFloat radius) {
    UIImageView *icon = [[UIImageView alloc] initWithFrame:frame];
    icon.image = image;
    icon.contentMode = isFallback ? UIViewContentModeCenter : UIViewContentModeScaleAspectFill;
    icon.tintColor = UIColor.whiteColor;
    icon.backgroundColor = isFallback ? [UIColor colorWithWhite:1.0 alpha:0.12] : UIColor.clearColor;
    icon.layer.cornerRadius = radius;
    icon.layer.cornerCurve = kCACornerCurveContinuous;
    icon.clipsToBounds = YES;
    icon.userInteractionEnabled = NO;
    return icon;
}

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
/** 绑定来源标识，外层承载柔和阴影，内层承载 OLED 卡片与微光描边。 */
@interface DNCard : UIControl
@property (nonatomic, copy) NSString *bundle;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic) BOOL secondary;
@property (nonatomic) BOOL minimal;
@property (nonatomic) BOOL codeOnly;
@property (nonatomic, strong) DNNotice *notice;
@property (nonatomic, strong) UIView *surfaceView;
@property (nonatomic, strong) UIColor *accentColor;
- (void)configureSurfaceWithRadius:(CGFloat)radius accent:(UIColor *)accent subtleGlow:(BOOL)subtleGlow;
- (void)pulseAccentBorder;
@end
@implementation DNCard
- (void)configureSurfaceWithRadius:(CGFloat)radius accent:(UIColor *)accent subtleGlow:(BOOL)subtleGlow {
    self.backgroundColor = UIColor.clearColor;
    self.clipsToBounds = NO;
    self.accentColor = accent;
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = 0.44f;
    self.layer.shadowRadius = subtleGlow ? 15.0 : 10.0;
    self.layer.shadowOffset = CGSizeMake(0, subtleGlow ? 7.0 : 4.0);
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:radius].CGPath;

    UIView *surface = [[UIView alloc] initWithFrame:self.bounds];
    surface.backgroundColor = UIColor.blackColor;
    surface.layer.cornerRadius = radius;
    surface.layer.cornerCurve = kCACornerCurveContinuous;
    surface.layer.borderWidth = subtleGlow ? 0.85 : 0.65;
    surface.layer.borderColor = [accent colorWithAlphaComponent:subtleGlow ? 0.42 : 0.32].CGColor;
    surface.clipsToBounds = YES;
    surface.userInteractionEnabled = NO;
    if (subtleGlow) {
        // 顶部保持纯黑融合硬件挖孔，底部透出极轻的应用主色调微光。
        CAGradientLayer *sheen = [CAGradientLayer layer];
        sheen.frame = surface.bounds;
        sheen.colors = @[
            (id)UIColor.clearColor.CGColor,
            (id)UIColor.clearColor.CGColor,
            (id)[accent colorWithAlphaComponent:0.09].CGColor
        ];
        sheen.locations = @[@0.0, @0.46, @1.0];
        [surface.layer addSublayer:sheen];
    }
    self.surfaceView = surface;
    [self addSubview:surface];
}
- (void)pulseAccentBorder {
    if (!self.surfaceView || !self.accentColor) return;
    CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"borderColor"];
    pulse.fromValue = (id)[self.accentColor colorWithAlphaComponent:0.86].CGColor;
    pulse.toValue = (id)[self.accentColor colorWithAlphaComponent:0.42].CGColor;
    pulse.duration = 0.65;
    pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [self.surfaceView.layer addAnimation:pulse forKey:@"oneUIBorderPulse"];
}
@end

@interface DNOverlay ()
@property (nonatomic, strong) DNWindow *window;
@property (nonatomic, strong) DNCard *mainCard;
@property (nonatomic, strong) DNCard *secondaryCard;
@property (nonatomic, strong) NSMutableArray<DNNotice *> *waiting;
@property (nonatomic, strong) NSMutableArray<DNCard *> *lanes;
@property (nonatomic, strong) NSMutableSet<NSString *> *danmakuIDs;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIColor *> *accentCache;
@property (nonatomic, readwrite) BOOL landscape;
@property (nonatomic) NSUInteger generation;
@end
@implementation DNOverlay
- (instancetype)init {
    if ((self = [super init])) {
        _waiting = [NSMutableArray array];
        _lanes = [NSMutableArray array];
        _danmakuIDs = [NSMutableSet set];
        _accentCache = [NSMutableDictionary dictionary];
    }
    return self;
}

/** 找到主屏幕的可见场景后才创建或唤醒窗口，场景失效时自动重建，失败时保留系统横幅。 */
- (BOOL)ensureWindow {
    if (self.window) {
        UIWindowScene *scene = self.window.windowScene;
        if (scene && scene.activationState == UISceneActivationStateForegroundActive && scene.screen == UIScreen.mainScreen) {
            self.window.frame = scene.coordinateSpace.bounds;
            self.window.windowLevel = UIWindowLevelAlert + 1;
            if (self.window.hidden) self.window.hidden = NO;
            return !self.window.hidden && self.window.rootViewController.view.window != nil;
        }
        self.window.hidden = YES;
        self.window = nil;
    }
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

/** 绑定点击、按压反馈与上滑/下拉手势。 */
- (void)attachInteractionsToCard:(DNCard *)card allowPull:(BOOL)allowPull {
    [card addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
    [card addTarget:self action:@selector(pressDown:) forControlEvents:UIControlEventTouchDown];
    [card addTarget:self action:@selector(pressEnd:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    UISwipeGestureRecognizer *up = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
    up.direction = UISwipeGestureRecognizerDirectionUp;
    [card addGestureRecognizer:up];
    if (allowPull) {
        UISwipeGestureRecognizer *down = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(pulled:)];
        down.direction = UISwipeGestureRecognizerDirectionDown;
        [card addGestureRecognizer:down];
    }
}
/** 在标准卡片内排版短信验证码与右侧「复制」胶囊按钮，不展示短信正文。 */
- (void)layoutVerificationContentInCard:(DNCard *)card notice:(DNNotice *)notice accent:(UIColor *)accent textX:(CGFloat)textX {
    CGFloat width = card.bounds.size.width;
    CGFloat copyW = 52.0, copyH = 28.0;
    UIView *copyPill = [[UIView alloc] initWithFrame:CGRectMake(width - 16.0 - copyW, 48.0, copyW, copyH)];
    copyPill.backgroundColor = [accent colorWithAlphaComponent:0.24];
    copyPill.layer.cornerRadius = copyH / 2.0;
    copyPill.layer.borderWidth = 0.65;
    copyPill.layer.borderColor = [accent colorWithAlphaComponent:0.48].CGColor;
    copyPill.userInteractionEnabled = NO;
    UILabel *copyLabel = [[UILabel alloc] initWithFrame:copyPill.bounds];
    copyLabel.text = @"复制";
    copyLabel.textAlignment = NSTextAlignmentCenter;
    copyLabel.textColor = UIColor.whiteColor;
    copyLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    [copyPill addSubview:copyLabel];
    [card.surfaceView addSubview:copyPill];

    CGFloat textWidth = MAX(60.0, CGRectGetMinX(copyPill.frame) - textX - 10.0);
    UILabel *caption = [[UILabel alloc] initWithFrame:CGRectMake(textX, 43.0, textWidth, 16.0)];
    caption.text = @"验证码";
    caption.textColor = [UIColor colorWithWhite:1.0 alpha:0.58];
    caption.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    [card.surfaceView addSubview:caption];

    // 验证码在独立裁剪区横向平滑滚动，锁屏由运行时立即清空。
    UIView *clip = [[UIView alloc] initWithFrame:CGRectMake(textX, 59.0, textWidth, 24.0)];
    clip.clipsToBounds = YES;
    clip.userInteractionEnabled = NO;
    UILabel *codeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    codeLabel.attributedText = [[NSAttributedString alloc] initWithString:notice.code attributes:@{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:18.5 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: UIColor.whiteColor,
        NSKernAttributeName: @1.2
    }];
    [codeLabel sizeToFit];
    codeLabel.frame = CGRectMake(0, (clip.bounds.size.height - codeLabel.bounds.size.height) / 2.0,
                                 codeLabel.bounds.size.width, codeLabel.bounds.size.height);
    [clip addSubview:codeLabel];
    [card.surfaceView addSubview:clip];

    CGFloat overflow = codeLabel.bounds.size.width - textWidth;
    CABasicAnimation *scroll = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
    if (overflow > 0) {
        scroll.fromValue = @4;
        scroll.toValue = @(-(overflow + 6.0));
    } else {
        scroll.fromValue = @0;
        scroll.toValue = @(MIN(22.0, MAX(10.0, textWidth - codeLabel.bounds.size.width)));
    }
    scroll.duration = 2.5;
    scroll.autoreverses = YES;
    scroll.repeatCount = HUGE_VALF;
    scroll.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [codeLabel.layer addAnimation:scroll forKey:@"verificationScroll"];
    card.accessibilityValue = notice.code;
}
/** 构造 One UI 简洁风格标准卡片：左图标、顶部标题、下方正文，多条未读时右侧胶囊角标。 */
- (DNCard *)standardCardForNotice:(DNNotice *)notice frame:(CGRect)frame {
    DNCard *card = [[DNCard alloc] initWithFrame:frame];
    card.bundle = notice.bundle; card.identifier = notice.identifier; card.notice = notice;
    card.accessibilityLabel = notice.code.length ? @"复制验证码" : (notice.title.length ? notice.title : notice.body);
    BOOL isFallback = NO;
    UIImage *iconImage = DNIconForBundle(notice.bundle, &isFallback);
    UIColor *accent = DNAccentColorForImage(iconImage, notice.bundle, isFallback, self.accentCache);
    [card configureSurfaceWithRadius:DNStandardRadius accent:accent subtleGlow:YES];

    UIView *icon = DNIconContainer(iconImage, isFallback, CGRectMake(16.0, 44.0, 36.0, 36.0), 10.0);
    [card.surfaceView addSubview:icon];
    CGFloat textX = CGRectGetMaxX(icon.frame) + 11.0;

    if (notice.code.length) {
        [self layoutVerificationContentInCard:card notice:notice accent:accent textX:textX];
    } else {
        CGFloat rightEdge = frame.size.width - 16.0;
        NSUInteger count = notice.identifiers.count;
        if (count > 1) {
            NSString *badgeText = count > 99 ? @"99+" : [NSString stringWithFormat:@"%lu", (unsigned long)count];
            CGFloat badgeW = MAX(22.0, badgeText.length * 7.5 + 11.0);
            UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(rightEdge - badgeW, 52.0, badgeW, 20.0)];
            badge.text = badgeText;
            badge.textAlignment = NSTextAlignmentCenter;
            badge.textColor = UIColor.whiteColor;
            badge.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightBold];
            badge.backgroundColor = [accent colorWithAlphaComponent:0.24];
            badge.layer.cornerRadius = 10.0;
            badge.layer.borderWidth = 0.5;
            badge.layer.borderColor = [accent colorWithAlphaComponent:0.42].CGColor;
            badge.clipsToBounds = YES;
            [card.surfaceView addSubview:badge];
            rightEdge = CGRectGetMinX(badge.frame) - 8.0;
        }
        CGFloat textWidth = MAX(40.0, rightEdge - textX);
        BOOL hasTitle = notice.title.length > 0, hasBody = notice.body.length > 0;
        if (hasTitle && hasBody) {
            UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(textX, 43.0, textWidth, 19.0)];
            title.text = notice.title; title.textColor = UIColor.whiteColor;
            title.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
            title.lineBreakMode = NSLineBreakByTruncatingTail;
            [card.surfaceView addSubview:title];
            UILabel *body = [[UILabel alloc] initWithFrame:CGRectMake(textX, 63.0, textWidth, 18.0)];
            body.text = notice.body; body.textColor = [UIColor colorWithWhite:1.0 alpha:0.68];
            body.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
            body.lineBreakMode = NSLineBreakByTruncatingTail;
            [card.surfaceView addSubview:body];
        } else {
            UILabel *single = [[UILabel alloc] initWithFrame:CGRectMake(textX, 52.0, textWidth, 20.0)];
            single.text = hasTitle ? notice.title : notice.body;
            single.textColor = UIColor.whiteColor;
            single.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
            single.lineBreakMode = NSLineBreakByTruncatingTail;
            [card.surfaceView addSubview:single];
        }
    }

    UIView *grabber = [[UIView alloc] initWithFrame:CGRectMake((frame.size.width - 26.0) / 2.0, frame.size.height - 7.0, 26.0, 3.0)];
    grabber.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.18];
    grabber.layer.cornerRadius = 1.5;
    grabber.userInteractionEnabled = NO;
    [card.surfaceView addSubview:grabber];

    [self attachInteractionsToCard:card allowPull:YES];
    return card;
}
/** 构造极简主胶囊或圆形副岛；左右两侧避开中间硬件挖孔区域。 */
- (DNCard *)minimalCardForNotice:(DNNotice *)notice frame:(CGRect)frame secondary:(BOOL)secondary {
    DNCard *card = [[DNCard alloc] initWithFrame:frame];
    card.bundle = notice.bundle; card.identifier = notice.identifier; card.secondary = secondary; card.minimal = YES; card.notice = notice;
    card.accessibilityLabel = secondary ? @"切换副岛" : notice.title;
    BOOL isFallback = NO;
    UIImage *iconImage = DNIconForBundle(notice.bundle, &isFallback);
    UIColor *accent = DNAccentColorForImage(iconImage, notice.bundle, isFallback, self.accentCache);
    [card configureSurfaceWithRadius:frame.size.height / 2.0 accent:accent subtleGlow:NO];

    CGFloat iconSize = 24.0;
    CGFloat iconX = secondary ? (frame.size.width - iconSize) / 2.0 : 10.0;
    UIView *icon = DNIconContainer(iconImage, isFallback, CGRectMake(iconX, (frame.size.height - iconSize) / 2.0, iconSize, iconSize), 7.0);
    [card.surfaceView addSubview:icon];
    if (!secondary) {
        UILabel *count = [[UILabel alloc] initWithFrame:CGRectMake(frame.size.width - 36.0, (frame.size.height - 20.0) / 2.0, 26.0, 20.0)];
        count.text = notice.identifiers.count > 99 ? @"99+" : [NSString stringWithFormat:@"%lu", (unsigned long)notice.identifiers.count];
        count.textAlignment = NSTextAlignmentRight;
        count.textColor = UIColor.whiteColor;
        count.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightBold];
        [card.surfaceView addSubview:count];
    }
    [self attachInteractionsToCard:card allowPull:NO];
    return card;
}
/** 构造横屏弹幕卡片：普通弹幕触摸透传，验证码弹幕置顶可点击复制。 */
- (DNCard *)danmakuCardForNotice:(DNNotice *)notice frame:(CGRect)frame codeOnly:(BOOL)codeOnly {
    DNCard *card = [[DNCard alloc] initWithFrame:frame];
    card.bundle = notice.bundle; card.identifier = notice.identifier; card.codeOnly = codeOnly; card.notice = notice;
    card.accessibilityLabel = codeOnly ? @"复制验证码" : notice.title;
    BOOL isFallback = NO;
    UIImage *iconImage = DNIconForBundle(notice.bundle, &isFallback);
    UIColor *accent = DNAccentColorForImage(iconImage, notice.bundle, isFallback, self.accentCache);
    [card configureSurfaceWithRadius:frame.size.height / 2.0 accent:accent subtleGlow:NO];

    UIView *icon = DNIconContainer(iconImage, isFallback, CGRectMake(8.0, 8.0, 24.0, 24.0), 7.0);
    [card.surfaceView addSubview:icon];
    if (codeOnly) {
        UILabel *code = [[UILabel alloc] initWithFrame:CGRectMake(40.0, 9.0, frame.size.width - 102.0, 22.0)];
        code.text = notice.code; code.textColor = UIColor.whiteColor;
        code.font = [UIFont monospacedDigitSystemFontOfSize:15.0 weight:UIFontWeightBold];
        [card.surfaceView addSubview:code];
        UILabel *copy = [[UILabel alloc] initWithFrame:CGRectMake(frame.size.width - 54.0, 8.0, 44.0, 24.0)];
        copy.text = @"复制"; copy.textAlignment = NSTextAlignmentCenter; copy.textColor = UIColor.whiteColor;
        copy.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
        copy.backgroundColor = [accent colorWithAlphaComponent:0.26];
        copy.layer.cornerRadius = 12.0; copy.clipsToBounds = YES;
        [card.surfaceView addSubview:copy];
        card.accessibilityValue = notice.code;
        [self attachInteractionsToCard:card allowPull:NO];
    } else {
        UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(40.0, 8.0, frame.size.width - 52.0, 24.0)];
        label.text = [NSString stringWithFormat:@"%@  %@", notice.title, notice.body];
        label.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
        label.textColor = UIColor.whiteColor;
        [card.surfaceView addSubview:label];
        card.userInteractionEnabled = NO;
    }
    return card;
}

/** 返回视图去除仿射变换后的基础区域，避免动画或按压中途读取到缩放后的 frame。 */
static CGRect DNBaseFrame(UIView *view) {
    return CGRectMake(view.center.x - view.bounds.size.width / 2.0,
                      view.center.y - view.bounds.size.height / 2.0,
                      view.bounds.size.width, view.bounds.size.height);
}
/** 计算卡片向物理灵动岛收拢的仿射变换，用于弹性展开与收起。 */
static CGAffineTransform DNPillCollapseTransform(CGRect cardFrame, CGRect pillRect) {
    CGFloat sx = MAX(0.25, pillRect.size.width / MAX(1.0, cardFrame.size.width));
    CGFloat sy = MAX(0.25, pillRect.size.height / MAX(1.0, cardFrame.size.height));
    CGFloat dx = CGRectGetMidX(pillRect) - CGRectGetMidX(cardFrame);
    CGFloat dy = CGRectGetMidY(pillRect) - CGRectGetMidY(cardFrame);
    return CGAffineTransformConcat(CGAffineTransformMakeScale(sx, sy), CGAffineTransformMakeTranslation(dx, dy));
}
- (void)dismissCard:(DNCard *)card toPill:(CGRect)pillRect {
    if (!card) return;
    [self.window.touchTargets removeObject:card];
    card.userInteractionEnabled = NO;
    CGRect baseFrame = DNBaseFrame(card);
    NSUInteger generation = self.generation;
    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState animations:^{
        card.transform = DNPillCollapseTransform(baseFrame, pillRect);
        card.alpha = 0.0;
    } completion:^(__unused BOOL finished) {
        [card removeFromSuperview];
        if (generation == self.generation && !self.mainCard && !self.secondaryCard && !self.lanes.count && !self.waiting.count) {
            self.window.hidden = YES;
        }
    }];
}
- (BOOL)showState:(DNState *)state config:(NSDictionary *)config expanded:(BOOL)expanded {
    if (!state.main) {
        if (!self.mainCard && !self.secondaryCard) return YES;
        CGRect pill = DNPillFrameForWidth(self.window.rootViewController.view.bounds.size.width);
        DNCard *oldMain = self.mainCard, *oldSecondary = self.secondaryCard;
        self.mainCard = nil; self.secondaryCard = nil;
        [self dismissCard:oldMain toPill:pill];
        [self dismissCard:oldSecondary toPill:pill];
        return YES;
    }
    if (![self prepare]) return NO;
    if (self.landscape) return NO;
    UIView *root = self.window.rootViewController.view;
    CGFloat width = root.bounds.size.width;
    CGRect pill = DNPillFrameForWidth(width);
    BOOL minimal = [config[@"mode"] isEqual:@"minimal"] && !expanded && !state.main.code.length;

    CGRect mainFrame, secondaryFrame = CGRectZero;
    if (minimal) {
        CGFloat cardW = MIN(224.0, width - 100.0);
        mainFrame = CGRectMake((width - cardW) / 2.0, DNIslandTop, cardW, DNMinimalHeight);
        if (state.secondary) secondaryFrame = CGRectMake(CGRectGetMaxX(mainFrame) + 8.0, DNIslandTop, DNSecondarySize, DNSecondarySize);
    } else if (state.secondary) {
        CGFloat maxGroup = MIN(width - 28.0, 398.0);
        CGFloat groupX = (width - maxGroup) / 2.0;
        CGFloat mainW = maxGroup - DNSecondarySize - 8.0;
        mainFrame = CGRectMake(groupX, DNIslandTop, mainW, DNStandardHeight);
        secondaryFrame = CGRectMake(CGRectGetMaxX(mainFrame) + 8.0, DNIslandTop, DNSecondarySize, DNSecondarySize);
    } else {
        CGFloat cardW = MIN(width - 28.0, 398.0);
        mainFrame = CGRectMake((width - cardW) / 2.0, DNIslandTop, cardW, DNStandardHeight);
    }

    DNCard *main = minimal ? [self minimalCardForNotice:state.main frame:mainFrame secondary:NO]
                           : [self standardCardForNotice:state.main frame:mainFrame];
    DNCard *secondary = state.secondary ? [self minimalCardForNotice:state.secondary frame:secondaryFrame secondary:YES] : nil;
    if (!main) return NO;

    DNCard *oldMain = self.mainCard, *oldSecondary = self.secondaryCard;
    BOOL appearing = (oldMain == nil);
    BOOL expanding = (oldMain != nil && oldMain.minimal && !minimal);
    [self.window.touchTargets removeObject:oldMain]; [self.window.touchTargets removeObject:oldSecondary];
    [oldMain removeFromSuperview]; [oldSecondary removeFromSuperview];

    self.mainCard = main; self.secondaryCard = secondary;
    [root addSubview:main]; [self.window.touchTargets addObject:main];
    if (secondary) { [root addSubview:secondary]; [self.window.touchTargets addObject:secondary]; }

    if (appearing || expanding) {
        CGRect sourceRect = expanding ? DNBaseFrame(oldMain) : pill;
        main.transform = DNPillCollapseTransform(mainFrame, sourceRect);
        main.alpha = appearing ? 0.0 : 0.88;
        [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.80 initialSpringVelocity:0.5
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{ main.transform = CGAffineTransformIdentity; main.alpha = 1.0; } completion:nil];
        if (!minimal) [main pulseAccentBorder];
    } else {
        main.transform = CGAffineTransformMakeScale(0.97, 0.97);
        main.alpha = 0.85;
        [UIView animateWithDuration:0.28 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.4
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{ main.transform = CGAffineTransformIdentity; main.alpha = 1.0; } completion:nil];
        if (!minimal) [main pulseAccentBorder];
    }
    if (secondary && (!oldSecondary || ![oldSecondary.bundle isEqual:secondary.bundle])) {
        secondary.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.65, 0.65), CGAffineTransformMakeTranslation(-14.0, 0));
        secondary.alpha = 0.0;
        [UIView animateWithDuration:0.38 delay:0.03 usingSpringWithDamping:0.78 initialSpringVelocity:0.4
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{ secondary.transform = CGAffineTransformIdentity; secondary.alpha = 1.0; } completion:nil];
    }
    return main.window != nil;
}

- (void)pressDown:(DNCard *)card {
    [UIView animateWithDuration:0.12 delay:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        card.transform = CGAffineTransformMakeScale(0.97, 0.97);
    } completion:nil];
}
- (void)pressEnd:(DNCard *)card {
    if ((card != self.mainCard && card != self.secondaryCard) || !card.userInteractionEnabled) return;
    [UIView animateWithDuration:0.26 delay:0 usingSpringWithDamping:0.76 initialSpringVelocity:0.4
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        card.transform = CGAffineTransformIdentity;
    } completion:nil];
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
        DNCard *card = [self danmakuCardForNotice:notice frame:CGRectMake(code ? (screenWidth - width) / 2 : screenWidth, 8 + row * 48, width, 40) codeOnly:code];
        card.tag = (NSInteger)row;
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
            } completion:^(__unused BOOL finished) { finish(); }];
        }
    }
}
- (void)withdrawIdentifier:(NSString *)identifier {
    NSIndexSet *indexes = [self.waiting indexesOfObjectsPassingTest:^BOOL(DNNotice *notice, __unused NSUInteger index, __unused BOOL *stop) { return [notice.identifier isEqual:identifier]; }];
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
