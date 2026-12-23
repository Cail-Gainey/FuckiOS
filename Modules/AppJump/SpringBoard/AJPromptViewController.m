// 应用跳转模块：SpringBoard 毛玻璃确认卡片实现。
#import "AJPromptViewController.h"
#import <QuartzCore/QuartzCore.h>

@interface AJPromptViewController ()
@property (nonatomic, strong) AJJumpRequest *request;
@property (nonatomic, copy) NSString *sourceAppName;
@property (nonatomic, strong, nullable) UIImage *sourceAppIcon;
@property (nonatomic, copy) NSString *targetAppName;
@property (nonatomic, strong, nullable) UIImage *targetAppIcon;
@property (nonatomic, copy, nullable) AJPromptCompletion completion;

@property (nonatomic, strong) UIView *dimView;
@property (nonatomic, strong) UIView *cardContainer;
@property (nonatomic, strong) UILabel *countdownLabel;
@property (nonatomic, strong, nullable) NSTimer *countdownTimer;
@property (nonatomic, assign) NSInteger remainingSeconds;
@property (nonatomic, assign) BOOL didFinish;
@end

@implementation AJPromptViewController

- (instancetype)initWithRequest:(AJJumpRequest *)request
                  sourceAppName:(NSString *)sourceAppName
                  sourceAppIcon:(nullable UIImage *)sourceAppIcon
                  targetAppName:(NSString *)targetAppName
                  targetAppIcon:(nullable UIImage *)targetAppIcon
                     completion:(AJPromptCompletion)completion {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _request          = request;
        _sourceAppName    = sourceAppName.length > 0 ? sourceAppName : (request.sourceBundleID ?: @"未知应用");
        _sourceAppIcon    = sourceAppIcon;
        _targetAppName    = targetAppName.length > 0 ? targetAppName : (request.targetBundleID ?: @"未知应用");
        _targetAppIcon    = targetAppIcon;
        _completion       = [completion copy];
        NSInteger timeout = request.timeoutSeconds > 0 ? request.timeoutSeconds : AJDefaultPromptTimeoutSeconds;
        _remainingSeconds = MAX(AJMinimumPromptTimeoutSeconds, MIN(AJMaximumPromptTimeoutSeconds, timeout));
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

- (UIColor *)tintColorForJumpKind {
    switch (self.request.jumpKind) {
        case AJJumpKindAppStore:      return [UIColor systemOrangeColor];
        case AJJumpKindUniversalLink: return [UIColor systemTealColor];
        case AJJumpKindDirectLaunch:  return [UIColor systemPurpleColor];
        case AJJumpKindURLScheme:     return [UIColor systemBlueColor];
    }
    return [UIColor systemBlueColor];
}

- (UIView *)makeAppBadgeColumnWithName:(NSString *)name icon:(nullable UIImage *)icon tint:(UIColor *)tint {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 6.0;

    UIImageView *iconView = [[UIImageView alloc] init];
    iconView.translatesAutoresizingMaskIntoConstraints = NO;
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    iconView.layer.cornerRadius = 11.0;
    iconView.layer.cornerCurve = kCACornerCurveContinuous;
    iconView.layer.masksToBounds = YES;
    iconView.layer.borderWidth = 0.5;
    iconView.layer.borderColor = [[UIColor separatorColor] colorWithAlphaComponent:0.35].CGColor;
    iconView.backgroundColor = [UIColor secondarySystemFillColor];
    if (icon) {
        iconView.image = icon;
    } else if (@available(iOS 13.0, *)) {
        iconView.image = [UIImage systemImageNamed:@"app.fill"];
        iconView.tintColor = tint;
    }
    [iconView.widthAnchor constraintEqualToConstant:44.0].active = YES;
    [iconView.heightAnchor constraintEqualToConstant:44.0].active = YES;

    UILabel *label = [[UILabel alloc] init];
    label.text = name;
    label.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    label.textColor = [UIColor labelColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.lineBreakMode = NSLineBreakByTruncatingTail;

    [stack addArrangedSubview:iconView];
    [stack addArrangedSubview:label];
    return stack;
}

- (UIView *)buildHeaderSectionWithTint:(UIColor *)tint {
    UIStackView *row = [[UIStackView alloc] init];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    row.distribution = UIStackViewDistributionFill;
    row.spacing = 10.0;

    UIView *sourceCol = [self makeAppBadgeColumnWithName:self.sourceAppName icon:self.sourceAppIcon tint:tint];
    UIView *targetCol = [self makeAppBadgeColumnWithName:self.targetAppName icon:self.targetAppIcon tint:tint];

    UIStackView *centerStack = [[UIStackView alloc] init];
    centerStack.axis = UILayoutConstraintAxisVertical;
    centerStack.alignment = UIStackViewAlignmentCenter;
    centerStack.spacing = 4.0;
    [centerStack setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIImageView *arrowView = [[UIImageView alloc] init];
    arrowView.translatesAutoresizingMaskIntoConstraints = NO;
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIImageSymbolWeightBold];
        arrowView.image = [UIImage systemImageNamed:@"arrow.right" withConfiguration:cfg];
    }
    arrowView.tintColor = tint;

    UIView *pill = [[UIView alloc] init];
    pill.backgroundColor = [tint colorWithAlphaComponent:0.15];
    pill.layer.cornerRadius = 9.0;
    pill.layer.cornerCurve = kCACornerCurveContinuous;

    UILabel *pillLabel = [[UILabel alloc] init];
    pillLabel.translatesAutoresizingMaskIntoConstraints = NO;
    pillLabel.text = AJJumpKindDisplayName(self.request.jumpKind);
    pillLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
    pillLabel.textColor = tint;
    [pill addSubview:pillLabel];
    [NSLayoutConstraint activateConstraints:@[
        [pillLabel.topAnchor constraintEqualToAnchor:pill.topAnchor constant:3.0],
        [pillLabel.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor constant:-3.0],
        [pillLabel.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:8.0],
        [pillLabel.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-8.0],
    ]];

    [centerStack addArrangedSubview:arrowView];
    [centerStack addArrangedSubview:pill];

    [row addArrangedSubview:sourceCol];
    [row addArrangedSubview:centerStack];
    [row addArrangedSubview:targetCol];
    [sourceCol.widthAnchor constraintEqualToAnchor:targetCol.widthAnchor].active = YES;
    return row;
}

- (UIView *)buildLinkBox {
    UIView *box = [[UIView alloc] init];
    box.backgroundColor = [[UIColor secondarySystemBackgroundColor] colorWithAlphaComponent:0.75];
    box.layer.cornerRadius = 12.0;
    box.layer.cornerCurve = kCACornerCurveContinuous;

    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 4.0;
    [box addSubview:stack];

    UILabel *bundleLine = [[UILabel alloc] init];
    bundleLine.text = [NSString stringWithFormat:@"目标：%@", self.request.targetBundleID];
    bundleLine.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightMedium];
    bundleLine.textColor = [UIColor secondaryLabelColor];
    bundleLine.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [stack addArrangedSubview:bundleLine];

    UILabel *urlLabel = [[UILabel alloc] init];
    urlLabel.text = AJTruncatedURLPreview(self.request.urlString, 160) ?: @"无链接（直接拉起应用）";
    urlLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular];
    urlLabel.textColor = [UIColor labelColor];
    urlLabel.numberOfLines = 3;
    urlLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [stack addArrangedSubview:urlLabel];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:box.topAnchor constant:10.0],
        [stack.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-10.0],
        [stack.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:12.0],
        [stack.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-12.0],
    ]];
    return box;
}

- (UIButton *)makeActionButtonWithTitle:(NSString *)title
                             symbolName:(NSString *)symbolName
                             titleColor:(UIColor *)titleColor
                        backgroundColor:(UIColor *)bgColor
                                    tag:(AJPromptDecision)decision {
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
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:14.0 weight:UIImageSymbolWeightSemibold];
        UIImage *img = [UIImage systemImageNamed:symbolName withConfiguration:cfg];
        if (img) [btn setImage:img forState:UIControlStateNormal];
    }

    [btn.heightAnchor constraintEqualToConstant:44.0].active = YES;
    [btn addTarget:self action:@selector(handleButtonTap:) forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIView *)buildButtonsSection {
    UIStackView *row1 = [[UIStackView alloc] init];
    row1.axis = UILayoutConstraintAxisHorizontal;
    row1.distribution = UIStackViewDistributionFillEqually;
    row1.spacing = 10.0;
    [row1 addArrangedSubview:[self makeActionButtonWithTitle:@"允许一次" symbolName:@"checkmark"
                                                  titleColor:[UIColor whiteColor]
                                             backgroundColor:[UIColor systemBlueColor]
                                                         tag:AJPromptDecisionAllowOnce]];
    [row1 addArrangedSubview:[self makeActionButtonWithTitle:@"拦截" symbolName:@"xmark"
                                                  titleColor:[UIColor labelColor]
                                             backgroundColor:[UIColor secondarySystemFillColor]
                                                         tag:AJPromptDecisionBlockOnce]];

    UIStackView *row2 = [[UIStackView alloc] init];
    row2.axis = UILayoutConstraintAxisHorizontal;
    row2.distribution = UIStackViewDistributionFillEqually;
    row2.spacing = 10.0;
    [row2 addArrangedSubview:[self makeActionButtonWithTitle:@"始终允许" symbolName:@"checkmark.shield.fill"
                                                  titleColor:[UIColor systemGreenColor]
                                             backgroundColor:[[UIColor systemGreenColor] colorWithAlphaComponent:0.15]
                                                         tag:AJPromptDecisionAlwaysAllow]];
    [row2 addArrangedSubview:[self makeActionButtonWithTitle:@"始终拦截" symbolName:@"hand.raised.fill"
                                                  titleColor:[UIColor systemRedColor]
                                             backgroundColor:[[UIColor systemRedColor] colorWithAlphaComponent:0.15]
                                                         tag:AJPromptDecisionAlwaysBlock]];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10.0;
    [stack addArrangedSubview:row1];
    [stack addArrangedSubview:row2];
    return stack;
}

- (void)setupCardUI {
    UIColor *tint = [self tintColorForJumpKind];

    self.cardContainer = [[UIView alloc] init];
    self.cardContainer.translatesAutoresizingMaskIntoConstraints = NO;
    self.cardContainer.layer.shadowColor = [UIColor blackColor].CGColor;
    self.cardContainer.layer.shadowOpacity = 0.24;
    self.cardContainer.layer.shadowRadius = 24.0;
    self.cardContainer.layer.shadowOffset = CGSizeMake(0, 10);
    self.cardContainer.alpha = 0.0;
    self.cardContainer.transform = CGAffineTransformMakeScale(0.90, 0.90);
    [self.view addSubview:self.cardContainer];

    UIVisualEffectView *blurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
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

    [mainStack addArrangedSubview:[self buildHeaderSectionWithTint:tint]];

    UILabel *descLabel = [[UILabel alloc] init];
    NSString *prefix = self.request.isTestPrompt ? @"[测试弹窗] " : @"";
    descLabel.text = [NSString stringWithFormat:@"%@「%@」正在请求跳转到「%@」", prefix, self.sourceAppName, self.targetAppName];
    descLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
    descLabel.textColor = [UIColor labelColor];
    descLabel.numberOfLines = 0;
    [mainStack addArrangedSubview:descLabel];

    [mainStack addArrangedSubview:[self buildLinkBox]];
    [mainStack addArrangedSubview:[self buildButtonsSection]];

    self.countdownLabel = [[UILabel alloc] init];
    self.countdownLabel.textAlignment = NSTextAlignmentCenter;
    self.countdownLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
    self.countdownLabel.textColor = [UIColor tertiaryLabelColor];
    [self updateCountdownText];
    [mainStack addArrangedSubview:self.countdownLabel];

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
    [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.84 initialSpringVelocity:0.5
                        options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.dimView.alpha = 1.0;
        self.cardContainer.alpha = 1.0;
        self.cardContainer.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)cancelTestPrompt {
    if (self.request.isTestPrompt) [self finishWithDecision:AJPromptDecisionTimeout];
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
            [self finishWithDecision:AJPromptDecisionTimeout];
        } else {
            [self updateCountdownText];
        }
    }];
}

- (void)updateCountdownText {
    self.countdownLabel.text = [NSString stringWithFormat:@"FuckiOS · %ld 秒后自动拦截", (long)self.remainingSeconds];
}

- (void)handleButtonTap:(UIButton *)sender {
    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [haptic impactOccurred];
    [self finishWithDecision:(AJPromptDecision)sender.tag];
}

- (void)finishWithDecision:(AJPromptDecision)decision {
    if (self.didFinish) return;
    self.didFinish = YES;
    [self.countdownTimer invalidate];
    self.countdownTimer = nil;

    [UIView animateWithDuration:0.18 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        self.dimView.alpha = 0.0;
        self.cardContainer.alpha = 0.0;
        self.cardContainer.transform = CGAffineTransformMakeScale(0.93, 0.93);
    } completion:^(BOOL finished) {
        AJPromptCompletion cb = self.completion;
        self.completion = nil;
        if (cb) cb(decision);
    }];
}

@end
