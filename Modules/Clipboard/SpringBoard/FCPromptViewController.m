// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "FCPromptViewController.h"
#import "../Shared/FCTextPreview.h"
#import <QuartzCore/QuartzCore.h>

@interface FCPromptViewController ()
@property (nonatomic, strong) FCPromptRequest *request;
@property (nonatomic, copy) NSString *appName;
@property (nonatomic, strong, nullable) UIImage *appIcon;
@property (nonatomic, copy) FCPromptCompletion completion;

@property (nonatomic, strong) UIView *dimView;
@property (nonatomic, strong) UIView *cardContainer;
@property (nonatomic, strong) UILabel *countdownLabel;
@property (nonatomic, strong, nullable) NSTimer *countdownTimer;
@property (nonatomic, assign) NSInteger remainingSeconds;
@property (nonatomic, assign) BOOL didFinish;
@end

@implementation FCPromptViewController

- (instancetype)initWithRequest:(FCPromptRequest *)request
                        appName:(NSString *)appName
                        appIcon:(nullable UIImage *)appIcon
                     completion:(FCPromptCompletion)completion {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _request = request;
        _appName = appName.length > 0 ? appName : (request.bundleID ?: @"未知应用");
        _appIcon = appIcon;
        _completion = [completion copy];
        _remainingSeconds = MAX(FCMinimumPromptTimeoutSeconds,
                                request.timeoutSeconds > 0 ? request.timeoutSeconds : FCDefaultPromptTimeoutSeconds);
    }
    return self;
}

- (void)dealloc {
    [_countdownTimer invalidate];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    [self setupDimView];
    [self setupCardUI];
    [self startCountdownTimer];
}

- (void)setupDimView {
    self.dimView = [[UIView alloc] initWithFrame:self.view.bounds];
    self.dimView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.dimView.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.42];
    self.dimView.alpha = 0.0;
    [self.view addSubview:self.dimView];
}

- (UIButton *)makeActionButtonWithTitle:(NSString *)title
                             symbolName:(NSString *)symbolName
                             titleColor:(UIColor *)titleColor
                        backgroundColor:(UIColor *)bgColor
                                    tag:(FCPromptDecision)decision {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    btn.tag = (NSInteger)decision;
    btn.backgroundColor = bgColor;
    btn.tintColor = titleColor;
    [btn setTitleColor:titleColor forState:UIControlStateNormal];
    [btn setTitle:[NSString stringWithFormat:@" %@", title] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    btn.layer.cornerRadius = 12.0;
    btn.layer.cornerCurve = kCACornerCurveContinuous;

    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:14.0 weight:UIImageSymbolWeightSemibold];
        UIImage *img = [UIImage systemImageNamed:symbolName withConfiguration:symCfg];
        if (img) {
            [btn setImage:img forState:UIControlStateNormal];
        }
    }

    [btn.heightAnchor constraintEqualToConstant:44.0].active = YES;
    [btn addTarget:self action:@selector(handleButtonTap:) forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)setupCardUI {
    BOOL isWrite = (self.request.operation == FCOperationWrite);
    UIColor *opTint = isWrite ? [UIColor systemOrangeColor] : [UIColor systemBlueColor];

    // Outer container (for drop shadow)
    self.cardContainer = [[UIView alloc] init];
    self.cardContainer.translatesAutoresizingMaskIntoConstraints = NO;
    self.cardContainer.layer.shadowColor = [UIColor blackColor].CGColor;
    self.cardContainer.layer.shadowOpacity = 0.24;
    self.cardContainer.layer.shadowRadius = 24.0;
    self.cardContainer.layer.shadowOffset = CGSizeMake(0, 10);
    self.cardContainer.alpha = 0.0;
    self.cardContainer.transform = CGAffineTransformMakeScale(0.90, 0.90);
    [self.view addSubview:self.cardContainer];

    // Frosted glass card
    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial];
    UIVisualEffectView *blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
    blurView.translatesAutoresizingMaskIntoConstraints = NO;
    blurView.layer.cornerRadius = 22.0;
    blurView.layer.cornerCurve = kCACornerCurveContinuous;
    blurView.layer.masksToBounds = YES;
    blurView.layer.borderWidth = 0.5;
    blurView.layer.borderColor = [[UIColor separatorColor] colorWithAlphaComponent:0.45].CGColor;
    [self.cardContainer addSubview:blurView];

    UIStackView *mainStack = [[UIStackView alloc] init];
    mainStack.translatesAutoresizingMaskIntoConstraints = NO;
    mainStack.axis = UILayoutConstraintAxisVertical;
    mainStack.spacing = 14.0;
    [blurView.contentView addSubview:mainStack];

    // 1. Header Row: App Icon + Name/BundleID + Operation Pill
    UIStackView *headerRow = [[UIStackView alloc] init];
    headerRow.axis = UILayoutConstraintAxisHorizontal;
    headerRow.alignment = UIStackViewAlignmentCenter;
    headerRow.spacing = 12.0;

    UIImageView *iconView = [[UIImageView alloc] init];
    iconView.translatesAutoresizingMaskIntoConstraints = NO;
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    iconView.layer.cornerRadius = 10.5;
    iconView.layer.cornerCurve = kCACornerCurveContinuous;
    iconView.layer.masksToBounds = YES;
    iconView.layer.borderWidth = 0.5;
    iconView.layer.borderColor = [[UIColor separatorColor] colorWithAlphaComponent:0.35].CGColor;
    iconView.backgroundColor = [UIColor secondarySystemFillColor];
    if (self.appIcon) {
        iconView.image = self.appIcon;
    } else if (@available(iOS 13.0, *)) {
        iconView.image = [UIImage systemImageNamed:@"app.fill"];
        iconView.tintColor = opTint;
    }
    [iconView.widthAnchor constraintEqualToConstant:44.0].active = YES;
    [iconView.heightAnchor constraintEqualToConstant:44.0].active = YES;

    UIStackView *titleStack = [[UIStackView alloc] init];
    titleStack.axis = UILayoutConstraintAxisVertical;
    titleStack.spacing = 2.0;

    UILabel *appLabel = [[UILabel alloc] init];
    appLabel.text = self.appName;
    appLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    appLabel.textColor = [UIColor labelColor];
    appLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    UILabel *bundleLabel = [[UILabel alloc] init];
    bundleLabel.text = self.request.bundleID;
    bundleLabel.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    bundleLabel.textColor = [UIColor secondaryLabelColor];
    bundleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;

    [titleStack addArrangedSubview:appLabel];
    [titleStack addArrangedSubview:bundleLabel];

    // Operation pill badge
    UIView *badgePill = [[UIView alloc] init];
    badgePill.translatesAutoresizingMaskIntoConstraints = NO;
    badgePill.backgroundColor = [opTint colorWithAlphaComponent:0.15];
    badgePill.layer.cornerRadius = 11.0;
    badgePill.layer.cornerCurve = kCACornerCurveContinuous;

    UILabel *badgeLabel = [[UILabel alloc] init];
    badgeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    badgeLabel.text = isWrite ? @"写入" : @"读取";
    badgeLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold];
    badgeLabel.textColor = opTint;
    [badgePill addSubview:badgeLabel];
    [NSLayoutConstraint activateConstraints:@[
        [badgeLabel.topAnchor constraintEqualToAnchor:badgePill.topAnchor constant:4.0],
        [badgeLabel.bottomAnchor constraintEqualToAnchor:badgePill.bottomAnchor constant:-4.0],
        [badgeLabel.leadingAnchor constraintEqualToAnchor:badgePill.leadingAnchor constant:10.0],
        [badgeLabel.trailingAnchor constraintEqualToAnchor:badgePill.trailingAnchor constant:-10.0],
    ]];
    [badgePill setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [badgePill setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    [headerRow addArrangedSubview:iconView];
    [headerRow addArrangedSubview:titleStack];
    [headerRow addArrangedSubview:badgePill];
    [mainStack addArrangedSubview:headerRow];

    // 2. Description message
    NSString *opDesc = isWrite ? @"写入系统剪贴板" : @"读取系统剪贴板";
    NSString *prefix = self.request.isTestPrompt ? @"[测试弹窗] " : @"";
    UILabel *descLabel = [[UILabel alloc] init];
    descLabel.text = [NSString stringWithFormat:@"%@「%@」正在请求%@", prefix, self.appName, opDesc];
    descLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
    descLabel.textColor = [UIColor labelColor];
    descLabel.numberOfLines = 0;
    [mainStack addArrangedSubview:descLabel];

    // 3. Info / Content Preview Box
    UIView *infoBox = [[UIView alloc] init];
    infoBox.backgroundColor = [[UIColor secondarySystemBackgroundColor] colorWithAlphaComponent:0.75];
    infoBox.layer.cornerRadius = 12.0;
    infoBox.layer.cornerCurve = kCACornerCurveContinuous;

    UIStackView *infoStack = [[UIStackView alloc] init];
    infoStack.translatesAutoresizingMaskIntoConstraints = NO;
    infoStack.axis = UILayoutConstraintAxisVertical;
    infoStack.spacing = 4.0;
    [infoBox addSubview:infoStack];

    UILabel *typeLabel = [[UILabel alloc] init];
    typeLabel.text = [NSString stringWithFormat:@"数据类型：%@", self.request.dataType.length > 0 ? self.request.dataType : @"剪贴板数据"];
    typeLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    typeLabel.textColor = [UIColor secondaryLabelColor];
    [infoStack addArrangedSubview:typeLabel];

    {
        UILabel *previewLabel = [[UILabel alloc] init];
        previewLabel.text = FCTruncatedTextPreview(self.request.preview) ?: @"无可用文本预览";
        previewLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
        previewLabel.textColor = [UIColor labelColor];
        previewLabel.numberOfLines = 2;
        previewLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [infoStack addArrangedSubview:previewLabel];
    }

    [NSLayoutConstraint activateConstraints:@[
        [infoStack.topAnchor constraintEqualToAnchor:infoBox.topAnchor constant:10.0],
        [infoStack.bottomAnchor constraintEqualToAnchor:infoBox.bottomAnchor constant:-10.0],
        [infoStack.leadingAnchor constraintEqualToAnchor:infoBox.leadingAnchor constant:12.0],
        [infoStack.trailingAnchor constraintEqualToAnchor:infoBox.trailingAnchor constant:-12.0],
    ]];
    [mainStack addArrangedSubview:infoBox];

    // 4. Action Buttons (2x2 Grid: Allow Once / Block, Always Allow / Always Block)
    UIStackView *row1 = [[UIStackView alloc] init];
    row1.axis = UILayoutConstraintAxisHorizontal;
    row1.distribution = UIStackViewDistributionFillEqually;
    row1.spacing = 10.0;

    UIButton *allowOnceBtn = [self makeActionButtonWithTitle:@"允许一次"
                                                  symbolName:@"checkmark"
                                                  titleColor:[UIColor whiteColor]
                                             backgroundColor:[UIColor systemBlueColor]
                                                         tag:FCPromptDecisionAllowOnce];

    UIButton *blockOnceBtn = [self makeActionButtonWithTitle:@"拦截"
                                                  symbolName:@"xmark"
                                                  titleColor:[UIColor labelColor]
                                             backgroundColor:[UIColor secondarySystemFillColor]
                                                         tag:FCPromptDecisionBlockOnce];
    [row1 addArrangedSubview:allowOnceBtn];
    [row1 addArrangedSubview:blockOnceBtn];

    UIStackView *row2 = [[UIStackView alloc] init];
    row2.axis = UILayoutConstraintAxisHorizontal;
    row2.distribution = UIStackViewDistributionFillEqually;
    row2.spacing = 10.0;

    UIButton *alwaysAllowBtn = [self makeActionButtonWithTitle:@"始终允许"
                                                    symbolName:@"checkmark.shield.fill"
                                                    titleColor:[UIColor systemGreenColor]
                                               backgroundColor:[[UIColor systemGreenColor] colorWithAlphaComponent:0.15]
                                                           tag:FCPromptDecisionAlwaysAllow];

    UIButton *alwaysBlockBtn = [self makeActionButtonWithTitle:@"始终拦截"
                                                    symbolName:@"hand.raised.fill"
                                                    titleColor:[UIColor systemRedColor]
                                               backgroundColor:[[UIColor systemRedColor] colorWithAlphaComponent:0.15]
                                                           tag:FCPromptDecisionAlwaysBlock];
    [row2 addArrangedSubview:alwaysAllowBtn];
    [row2 addArrangedSubview:alwaysBlockBtn];

    UIStackView *buttonsStack = [[UIStackView alloc] init];
    buttonsStack.axis = UILayoutConstraintAxisVertical;
    buttonsStack.spacing = 10.0;
    [buttonsStack addArrangedSubview:row1];
    [buttonsStack addArrangedSubview:row2];
    [mainStack addArrangedSubview:buttonsStack];

    // 5. Footer countdown & branding
    self.countdownLabel = [[UILabel alloc] init];
    self.countdownLabel.textAlignment = NSTextAlignmentCenter;
    self.countdownLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
    self.countdownLabel.textColor = [UIColor tertiaryLabelColor];
    [self updateCountdownText];
    [mainStack addArrangedSubview:self.countdownLabel];

    // Layout constraints
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *widthPref = [self.cardContainer.widthAnchor constraintEqualToConstant:334.0];
    widthPref.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [self.cardContainer.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.cardContainer.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        widthPref,
        [self.cardContainer.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:18.0],
        [self.cardContainer.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-18.0],

        [blurView.topAnchor constraintEqualToAnchor:self.cardContainer.topAnchor],
        [blurView.bottomAnchor constraintEqualToAnchor:self.cardContainer.bottomAnchor],
        [blurView.leadingAnchor constraintEqualToAnchor:self.cardContainer.leadingAnchor],
        [blurView.trailingAnchor constraintEqualToAnchor:self.cardContainer.trailingAnchor],

        [mainStack.topAnchor constraintEqualToAnchor:blurView.contentView.topAnchor constant:18.0],
        [mainStack.bottomAnchor constraintEqualToAnchor:blurView.contentView.bottomAnchor constant:-14.0],
        [mainStack.leadingAnchor constraintEqualToAnchor:blurView.contentView.leadingAnchor constant:18.0],
        [mainStack.trailingAnchor constraintEqualToAnchor:blurView.contentView.trailingAnchor constant:-18.0],
    ]];
}

- (void)presentAnimated {
    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [haptic impactOccurred];

    [UIView animateWithDuration:0.32
                          delay:0
         usingSpringWithDamping:0.84
          initialSpringVelocity:0.5
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.dimView.alpha = 1.0;
        self.cardContainer.alpha = 1.0;
        self.cardContainer.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)cancelTestPrompt {
    if (self.request.isTestPrompt) [self finishWithDecision:FCPromptDecisionTimeout];
}

- (void)startCountdownTimer {
    __weak typeof(self) weakSelf = self;
    self.countdownTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.didFinish) {
            [timer invalidate];
            return;
        }
        self.remainingSeconds -= 1;
        if (self.remainingSeconds <= 0) {
            [timer invalidate];
            [self finishWithDecision:FCPromptDecisionTimeout];
        } else {
            [self updateCountdownText];
        }
    }];
}

- (void)updateCountdownText {
    self.countdownLabel.text = [NSString stringWithFormat:@"FuckClip · %ld 秒后自动拦截", (long)self.remainingSeconds];
}

- (void)handleButtonTap:(UIButton *)sender {
    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [haptic impactOccurred];
    [self finishWithDecision:(FCPromptDecision)sender.tag];
}

- (void)finishWithDecision:(FCPromptDecision)decision {
    if (self.didFinish) return;
    self.didFinish = YES;
    [self.countdownTimer invalidate];
    self.countdownTimer = nil;

    [UIView animateWithDuration:0.18
                          delay:0
                        options:UIViewAnimationOptionCurveEaseIn
                     animations:^{
        self.dimView.alpha = 0.0;
        self.cardContainer.alpha = 0.0;
        self.cardContainer.transform = CGAffineTransformMakeScale(0.93, 0.93);
    } completion:^(BOOL finished) {
        if (self.completion) {
            FCPromptCompletion cb = self.completion;
            self.completion = nil;
            cb(decision);
        }
    }];
}

@end
