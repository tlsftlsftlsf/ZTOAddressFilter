#import "ZTOConfigUI.h"
#import "ZTOFilterManager.h"
#import <UIKit/UIKit.h>

static NSString * const kZTOFloatPosXKey = @"ZTOAddressFilter_FloatPosX";
static NSString * const kZTOFloatPosYKey = @"ZTOAddressFilter_FloatPosY";
static NSString * const kZTOFloatCollapsedKey = @"ZTOAddressFilter_FloatCollapsed";

static UIWindow *ZTOActiveKeyWindow(void) {
    UIWindow *keyWin = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] &&
            scene.activationState == UISceneActivationStateForegroundActive) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow && !w.hidden && w.alpha > 0.01) {
                    keyWin = w;
                    break;
                }
            }
            if (!keyWin) {
                for (UIWindow *w in ws.windows) {
                    if (!w.hidden && w.alpha > 0.01 && w.windowLevel == UIWindowLevelNormal) {
                        keyWin = w;
                        break;
                    }
                }
            }
            if (keyWin) break;
        }
    }
    if (!keyWin) {
        keyWin = [UIApplication sharedApplication].keyWindow;
    }
    return keyWin;
}

static UIViewController *ZTOTopViewController(UIWindow *window) {
    UIViewController *vc = window.rootViewController;
    while (vc) {
        if (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) {
            vc = vc.presentedViewController;
        } else if ([vc isKindOfClass:[UINavigationController class]]) {
            UIViewController *vis = [(UINavigationController *)vc visibleViewController];
            if (!vis || vis == vc) break;
            vc = vis;
        } else if ([vc isKindOfClass:[UITabBarController class]]) {
            UIViewController *sel = [(UITabBarController *)vc selectedViewController];
            if (!sel || sel == vc) break;
            vc = sel;
        } else {
            break;
        }
    }
    return vc;
}

#pragma mark - Config View Controller

@interface ZTOConfigViewController : UIViewController <UITextFieldDelegate, UITextViewDelegate>
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIStackView *mainStack;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) UISwitch *enabledSwitch;
@property (nonatomic, strong) UISwitch *pinUnmatchedSwitch;
@property (nonatomic, strong) UISwitch *sortPrioritySwitch;
@property (nonatomic, strong) UISwitch *highlightListSwitch;
@property (nonatomic, strong) UISwitch *enableBarkSwitch;
@property (nonatomic, strong) UISwitch *enableToastSwitch;
@property (nonatomic, strong) UITextField *heavyThresholdField;
@property (nonatomic, strong) UITextField *barkKeyField;
@property (nonatomic, strong) UILabel *keywordCountLabel;
@property (nonatomic, strong) UITextField *quickAddField;
@property (nonatomic, strong) UITextView *keywordsTextView;
@property (nonatomic, copy, nullable) void (^onDismiss)(void);
@end

@implementation ZTOConfigViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"有发未派配置";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(closeTapped)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(saveTapped)];

    [self setupLayout];
    [self loadConfigIntoUI];

    UITapGestureRecognizer *bgTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissKeyboard)];
    bgTap.cancelsTouchesInView = NO;
    [self.scrollView addGestureRecognizer:bgTap];
}

- (void)dismissKeyboard {
    [self.view endEditing:YES];
}

- (UIView *)makeCardContainerWithTitle:(NSString *)title subtitle:(nullable NSString *)subtitle contentStack:(UIStackView * __autoreleasing *)outStack {
    UIView *wrapper = [[UIView alloc] init];
    wrapper.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *header = [[UILabel alloc] init];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    header.text = title;
    header.font = [UIFont boldSystemFontOfSize:13.5];
    header.textColor = [UIColor secondaryLabelColor];
    [wrapper addSubview:header];

    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 12.0;
    card.layer.masksToBounds = YES;
    [wrapper addSubview:card];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10.0;
    [card addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:wrapper.topAnchor],
        [header.leadingAnchor constraintEqualToAnchor:wrapper.leadingAnchor constant:6.0],
        [header.trailingAnchor constraintEqualToAnchor:wrapper.trailingAnchor constant:-6.0],

        [card.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:6.0],
        [card.leadingAnchor constraintEqualToAnchor:wrapper.leadingAnchor],
        [card.trailingAnchor constraintEqualToAnchor:wrapper.trailingAnchor],
        [card.bottomAnchor constraintEqualToAnchor:wrapper.bottomAnchor],

        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:12.0],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14.0],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14.0],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12.0],
    ]];

    if (subtitle.length > 0) {
        UILabel *sub = [[UILabel alloc] init];
        sub.text = subtitle;
        sub.font = [UIFont systemFontOfSize:12.0];
        sub.textColor = [UIColor secondaryLabelColor];
        sub.numberOfLines = 0;
        [stack addArrangedSubview:sub];
    }

    if (outStack) *outStack = stack;
    return wrapper;
}

- (UIView *)makeSwitchRowWithTitle:(NSString *)title detail:(nullable NSString *)detail outSwitch:(UISwitch * __autoreleasing *)outSwitch {
    UIView *row = [[UIView alloc] init];
    row.translatesAutoresizingMaskIntoConstraints = NO;

    UIStackView *leftStack = [[UIStackView alloc] init];
    leftStack.translatesAutoresizingMaskIntoConstraints = NO;
    leftStack.axis = UILayoutConstraintAxisVertical;
    leftStack.spacing = 2.0;

    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = title;
    lbl.font = [UIFont systemFontOfSize:15.0];
    lbl.textColor = [UIColor labelColor];
    [leftStack addArrangedSubview:lbl];

    if (detail.length > 0) {
        UILabel *sub = [[UILabel alloc] init];
        sub.text = detail;
        sub.font = [UIFont systemFontOfSize:11.5];
        sub.textColor = [UIColor secondaryLabelColor];
        sub.numberOfLines = 0;
        [leftStack addArrangedSubview:sub];
    }

    UISwitch *sw = [[UISwitch alloc] init];
    sw.translatesAutoresizingMaskIntoConstraints = NO;
    [sw setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [sw setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    [row addSubview:leftStack];
    [row addSubview:sw];

    [NSLayoutConstraint activateConstraints:@[
        [leftStack.topAnchor constraintEqualToAnchor:row.topAnchor constant:2.0],
        [leftStack.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [leftStack.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-2.0],
        [leftStack.trailingAnchor constraintLessThanOrEqualToAnchor:sw.leadingAnchor constant:-12.0],

        [sw.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [sw.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [row.heightAnchor constraintGreaterThanOrEqualToConstant:34.0],
    ]];

    if (outSwitch) *outSwitch = sw;
    return row;
}

- (UIView *)makeDivider {
    UIView *line = [[UIView alloc] init];
    line.translatesAutoresizingMaskIntoConstraints = NO;
    line.backgroundColor = [UIColor separatorColor];
    [line.heightAnchor constraintEqualToConstant:0.5].active = YES;
    return line;
}

- (UIView *)makeTextFieldRowWithTitle:(NSString *)title placeholder:(NSString *)placeholder keyboardType:(UIKeyboardType)kbType outField:(UITextField * __autoreleasing *)outField {
    UIStackView *row = [[UIStackView alloc] init];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 10.0;
    row.alignment = UIStackViewAlignmentCenter;

    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = title;
    lbl.font = [UIFont systemFontOfSize:14.5];
    lbl.textColor = [UIColor labelColor];
    [lbl setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UITextField *tf = [[UITextField alloc] init];
    tf.placeholder = placeholder;
    tf.font = [UIFont systemFontOfSize:14.0];
    tf.textColor = [UIColor labelColor];
    tf.borderStyle = UITextBorderStyleRoundedRect;
    tf.keyboardType = kbType;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    tf.delegate = self;

    [row addArrangedSubview:lbl];
    [row addArrangedSubview:tf];

    if (outField) *outField = tf;
    return row;
}

- (UIButton *)makePillButtonWithTitle:(NSString *)title color:(UIColor *)color action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
    btn.backgroundColor = color;
    btn.layer.cornerRadius = 8.0;
    btn.contentEdgeInsets = UIEdgeInsetsMake(7.0, 10.0, 7.0, 10.0);
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIToolbar *)makeKeyboardDoneToolbar {
    UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, 320, 40)];
    UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:@"收起键盘" style:UIBarButtonItemStyleDone target:self action:@selector(dismissKeyboard)];
    bar.items = @[flex, done];
    return bar;
}

- (void)setupLayout {
    self.scrollView = [[UIScrollView alloc] init];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.alwaysBounceVertical = YES;
    self.scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:self.scrollView];

    self.mainStack = [[UIStackView alloc] init];
    self.mainStack.translatesAutoresizingMaskIntoConstraints = NO;
    self.mainStack.axis = UILayoutConstraintAxisVertical;
    self.mainStack.spacing = 14.0;
    [self.scrollView addSubview:self.mainStack];

    [NSLayoutConstraint activateConstraints:@[
        [self.scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [self.mainStack.topAnchor constraintEqualToAnchor:self.scrollView.topAnchor constant:12.0],
        [self.mainStack.leadingAnchor constraintEqualToAnchor:self.scrollView.leadingAnchor constant:14.0],
        [self.mainStack.trailingAnchor constraintEqualToAnchor:self.scrollView.trailingAnchor constant:-14.0],
        [self.mainStack.bottomAnchor constraintEqualToAnchor:self.scrollView.bottomAnchor constant:-36.0],
        [self.mainStack.widthAnchor constraintEqualToAnchor:self.scrollView.widthAnchor constant:-28.0],
    ]];

    // 1. 状态卡片
    UIStackView *statusStack = nil;
    UIView *statusCard = [self makeCardContainerWithTitle:@"运行状态 (v2.3.1)" subtitle:nil contentStack:&statusStack];
    self.summaryLabel = [[UILabel alloc] init];
    self.summaryLabel.font = [UIFont systemFontOfSize:13.0];
    self.summaryLabel.textColor = [UIColor labelColor];
    self.summaryLabel.numberOfLines = 0;
    [statusStack addArrangedSubview:self.summaryLabel];

    UIButton *logBtn = [self makePillButtonWithTitle:@"查看最近运行日志" color:[UIColor systemIndigoColor] action:@selector(showLogsTapped)];
    [statusStack addArrangedSubview:logBtn];
    [self.mainStack addArrangedSubview:statusCard];

    // 2. 核心开关卡片（精简清晰）
    UIStackView *switchStack = nil;
    UIView *switchCard = [self makeCardContainerWithTitle:@"列表增强开关"
                                                 subtitle:@"全部包裹完整保留不过滤，优先把不在关键词列表里的包裹置顶，方便一眼排查非本片区件。"
                                             contentStack:&switchStack];
    UISwitch *sw1 = nil, *sw2 = nil, *sw3 = nil, *sw4 = nil, *sw5 = nil, *sw6 = nil;
    [switchStack addArrangedSubview:[self makeSwitchRowWithTitle:@"启用有发未派增强" detail:@"总开关，关闭后完全保持官方原始列表" outSwitch:&sw1]];
    [switchStack addArrangedSubview:[self makeDivider]];
    [switchStack addArrangedSubview:[self makeSwitchRowWithTitle:@"非关键词包裹置顶" detail:@"不在关键词列表里的包裹排在最上方（不过滤）" outSwitch:&sw2]];
    [switchStack addArrangedSubview:[self makeDivider]];
    [switchStack addArrangedSubview:[self makeSwitchRowWithTitle:@"时效 / 增值 / 重件自动排序" detail:@"组内按 时效件 → 增值件 → 重件 → 重量降序" outSwitch:&sw3]];
    [switchStack addArrangedSubview:[self makeDivider]];
    [switchStack addArrangedSubview:[self makeSwitchRowWithTitle:@"列表高亮标记" detail:@"高亮显示 ⚠️非片区 / ⚖️重件（时效/增值保持原始显示）" outSwitch:&sw4]];
    [switchStack addArrangedSubview:[self makeDivider]];
    [switchStack addArrangedSubview:[self makeSwitchRowWithTitle:@"Bark 推送通知" detail:@"异步推送非关键词件与重件/时效/增值明细" outSwitch:&sw5]];
    [switchStack addArrangedSubview:[self makeDivider]];
    [switchStack addArrangedSubview:[self makeSwitchRowWithTitle:@"顶部统计提示条" detail:@"刷新后在顶部简要提示统计数量" outSwitch:&sw6]];

    self.enabledSwitch = sw1;
    self.pinUnmatchedSwitch = sw2;
    self.sortPrioritySwitch = sw3;
    self.highlightListSwitch = sw4;
    self.enableBarkSwitch = sw5;
    self.enableToastSwitch = sw6;
    [self.mainStack addArrangedSubview:switchCard];

    // 3. 参数设置卡片
    UIStackView *paramStack = nil;
    UIView *paramCard = [self makeCardContainerWithTitle:@"重件阈值与 Bark" subtitle:nil contentStack:&paramStack];
    UITextField *wtField = nil, *bkField = nil;
    [paramStack addArrangedSubview:[self makeTextFieldRowWithTitle:@"重件阈值 (kg)" placeholder:@"默认 3" keyboardType:UIKeyboardTypeDecimalPad outField:&wtField]];
    [paramStack addArrangedSubview:[self makeTextFieldRowWithTitle:@"Bark Key" placeholder:@"留空则不推送" keyboardType:UIKeyboardTypeASCIICapable outField:&bkField]];
    wtField.inputAccessoryView = [self makeKeyboardDoneToolbar];
    bkField.inputAccessoryView = [self makeKeyboardDoneToolbar];
    self.heavyThresholdField = wtField;
    self.barkKeyField = bkField;
    [self.mainStack addArrangedSubview:paramCard];

    // 4. 关键词编辑卡片
    UIStackView *kwStack = nil;
    UIView *kwCard = [self makeCardContainerWithTitle:@"本片区关键词列表（实时热生效）"
                                             subtitle:@"每行一个关键词（支持 # 注释）。不在本列表中的包裹将自动置顶高亮，保存后下拉刷新即生效。"
                                         contentStack:&kwStack];

    self.keywordCountLabel = [[UILabel alloc] init];
    self.keywordCountLabel.font = [UIFont boldSystemFontOfSize:13.5];
    self.keywordCountLabel.textColor = [UIColor systemBlueColor];
    [kwStack addArrangedSubview:self.keywordCountLabel];

    UIStackView *addRow = [[UIStackView alloc] init];
    addRow.axis = UILayoutConstraintAxisHorizontal;
    addRow.spacing = 8.0;

    self.quickAddField = [[UITextField alloc] init];
    self.quickAddField.placeholder = @"输入新关键词快速添加...";
    self.quickAddField.font = [UIFont systemFontOfSize:14.0];
    self.quickAddField.borderStyle = UITextBorderStyleRoundedRect;
    self.quickAddField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.quickAddField.returnKeyType = UIReturnKeyDone;
    self.quickAddField.delegate = self;
    self.quickAddField.inputAccessoryView = [self makeKeyboardDoneToolbar];

    UIButton *addBtn = [self makePillButtonWithTitle:@"+ 添加" color:[UIColor systemBlueColor] action:@selector(quickAddTapped)];
    [addBtn setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [addRow addArrangedSubview:self.quickAddField];
    [addRow addArrangedSubview:addBtn];
    [kwStack addArrangedSubview:addRow];

    self.keywordsTextView = [[UITextView alloc] init];
    self.keywordsTextView.translatesAutoresizingMaskIntoConstraints = NO;
    self.keywordsTextView.font = [UIFont monospacedSystemFontOfSize:13.5 weight:UIFontWeightRegular];
    self.keywordsTextView.textColor = [UIColor labelColor];
    self.keywordsTextView.backgroundColor = [UIColor tertiarySystemGroupedBackgroundColor];
    self.keywordsTextView.layer.cornerRadius = 8.0;
    self.keywordsTextView.layer.borderWidth = 0.5;
    self.keywordsTextView.layer.borderColor = [UIColor separatorColor].CGColor;
    self.keywordsTextView.delegate = self;
    self.keywordsTextView.inputAccessoryView = [self makeKeyboardDoneToolbar];
    [self.keywordsTextView.heightAnchor constraintEqualToConstant:220.0].active = YES;
    [kwStack addArrangedSubview:self.keywordsTextView];

    UIStackView *btnRow = [[UIStackView alloc] init];
    btnRow.axis = UILayoutConstraintAxisHorizontal;
    btnRow.distribution = UIStackViewDistributionFillEqually;
    btnRow.spacing = 8.0;
    [btnRow addArrangedSubview:[self makePillButtonWithTitle:@"复制全部" color:[UIColor systemTealColor] action:@selector(copyKeywordsTapped)]];
    [btnRow addArrangedSubview:[self makePillButtonWithTitle:@"剪贴板导入" color:[UIColor systemOrangeColor] action:@selector(importKeywordsTapped)]];
    [btnRow addArrangedSubview:[self makePillButtonWithTitle:@"恢复默认" color:[UIColor systemRedColor] action:@selector(resetDefaultsTapped)]];
    [kwStack addArrangedSubview:btnRow];

    [self.mainStack addArrangedSubview:kwCard];
}

- (void)loadConfigIntoUI {
    ZTOFilterManager *mgr = [ZTOFilterManager sharedManager];
    NSDictionary *cfg = [mgr currentConfig];

    self.summaryLabel.text = [NSString stringWithFormat:@"最近统计：%@", mgr.lastSummaryText];
    self.enabledSwitch.on = [cfg[@"enabled"] boolValue];
    self.pinUnmatchedSwitch.on = (cfg[@"pinUnmatchedToTop"] == nil) ? YES : [cfg[@"pinUnmatchedToTop"] boolValue];
    self.sortPrioritySwitch.on = [cfg[@"sortByPriority"] boolValue];
    self.highlightListSwitch.on = [cfg[@"highlightInList"] boolValue];
    self.enableBarkSwitch.on = [cfg[@"enableBark"] boolValue];
    self.enableToastSwitch.on = [cfg[@"enableInAppToast"] boolValue];

    double wt = [cfg[@"heavyWeightThreshold"] doubleValue];
    self.heavyThresholdField.text = [NSString stringWithFormat:@"%g", wt > 0 ? wt : 3.0];
    self.barkKeyField.text = [cfg[@"barkKey"] isKindOfClass:[NSString class]] ? cfg[@"barkKey"] : @"";

    NSArray<NSString *> *words = [mgr activeIncludeWords];
    self.keywordsTextView.text = [words componentsJoinedByString:@"\n"];
    [self refreshKeywordCountLabel];
}

- (NSArray<NSString *> *)parsedKeywordsFromTextView {
    NSString *raw = self.keywordsTextView.text ?: @"";
    NSArray<NSString *> *lines = [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    for (NSString *line in lines) {
        NSString *w = [line stringByTrimmingCharactersInSet:ws];
        if (w.length > 0 && ![w hasPrefix:@"#"] && ![seen containsObject:w]) {
            [seen addObject:w];
            [result addObject:w];
        }
    }
    return result;
}

- (void)refreshKeywordCountLabel {
    NSUInteger count = [self parsedKeywordsFromTextView].count;
    self.keywordCountLabel.text = [NSString stringWithFormat:@"当前有效关键词：%lu 个", (unsigned long)count];
}

- (void)textViewDidChange:(UITextView *)textView {
    if (textView == self.keywordsTextView) {
        [self refreshKeywordCountLabel];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == self.quickAddField) {
        [self quickAddTapped];
        return NO;
    }
    [textField resignFirstResponder];
    return YES;
}

- (void)quickAddTapped {
    NSString *word = [self.quickAddField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (word.length == 0) return;

    NSMutableArray<NSString *> *words = [[self parsedKeywordsFromTextView] mutableCopy];
    if (![words containsObject:word]) {
        [words insertObject:word atIndex:0];
        self.keywordsTextView.text = [words componentsJoinedByString:@"\n"];
        [self refreshKeywordCountLabel];
    }
    self.quickAddField.text = @"";
    [self.quickAddField resignFirstResponder];
}

- (void)copyKeywordsTapped {
    NSArray<NSString *> *words = [self parsedKeywordsFromTextView];
    [UIPasteboard generalPasteboard].string = [words componentsJoinedByString:@"\n"];
    [self showSimpleAlertTitle:@"已复制" message:[NSString stringWithFormat:@"已复制 %lu 个关键词到剪贴板。", (unsigned long)words.count]];
}

- (void)importKeywordsTapped {
    NSString *clip = [UIPasteboard generalPasteboard].string;
    if (!clip.length) {
        [self showSimpleAlertTitle:@"剪贴板为空" message:@"请先复制关键词列表（每行一个）再导入。"];
        return;
    }
    self.keywordsTextView.text = clip;
    [self refreshKeywordCountLabel];
    NSUInteger count = [self parsedKeywordsFromTextView].count;
    [self showSimpleAlertTitle:@"已导入到编辑框" message:[NSString stringWithFormat:@"解析到 %lu 个有效关键词，点击右上角「保存」生效。", (unsigned long)count]];
}

- (void)resetDefaultsTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"恢复默认关键词"
                                                                   message:@"将用内置默认关键词替换当前编辑框内容（需点保存生效），确定吗？"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"恢复默认" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSArray<NSString *> *defaults = [[ZTOFilterManager sharedManager] defaultKeywords];
        self.keywordsTextView.text = [defaults componentsJoinedByString:@"\n"];
        [self refreshKeywordCountLabel];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showLogsTapped {
    NSString *logs = [[ZTOFilterManager sharedManager] recentLogTextWithMaxLines:60];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"ZTOAddressFilter 运行日志"
                                                                   message:logs.length ? logs : @"暂无日志记录"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"复制日志" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [UIPasteboard generalPasteboard].string = logs ?: @"";
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showSimpleAlertTitle:(NSString *)title message:(NSString *)msg {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)saveTapped {
    [self.view endEditing:YES];

    double wt = [self.heavyThresholdField.text doubleValue];
    if (wt <= 0.0 || isnan(wt) || isinf(wt)) wt = 3.0;
    NSString *barkKey = [self.barkKeyField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    NSArray<NSString *> *words = [self parsedKeywordsFromTextView];

    NSMutableDictionary *cfg = [[[ZTOFilterManager sharedManager] currentConfig] mutableCopy];
    cfg[@"enabled"] = @(self.enabledSwitch.on);
    cfg[@"pinUnmatchedToTop"] = @(self.pinUnmatchedSwitch.on);
    cfg[@"sortByPriority"] = @(self.sortPrioritySwitch.on);
    cfg[@"highlightInList"] = @(self.highlightListSwitch.on);
    cfg[@"enableBark"] = @(self.enableBarkSwitch.on);
    cfg[@"enableInAppToast"] = @(self.enableToastSwitch.on);
    cfg[@"heavyWeightThreshold"] = @(wt);
    cfg[@"barkKey"] = barkKey;
    cfg[@"keywords"] = words;

    [[ZTOFilterManager sharedManager] saveConfig:cfg];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"配置已保存"
                                                                   message:[NSString stringWithFormat:@"已生效 %lu 个关键词。下拉刷新「有发未派」列表即可看到最新效果。", (unsigned long)words.count]
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"完成" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self closeTapped];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)closeTapped {
    void (^cb)(void) = self.onDismiss;
    [self dismissViewControllerAnimated:YES completion:^{
        if (cb) cb();
    }];
}

@end

#pragma mark - Floating Icon Entry (Only Visible on 有发未派 Page)

@interface ZTOFloatingEntryManager : NSObject
@property (nonatomic, strong) UIButton *iconButton;
@property (nonatomic, assign) BOOL isCollapsed;
@property (nonatomic, assign) BOOL isPresentingConfig;
@property (nonatomic, assign) BOOL isOnNotDispatchPage;
@property (nonatomic, weak) UIViewController *notDispatchVC;
@property (nonatomic, assign) CGPoint dragStartCenter;
@end

@implementation ZTOFloatingEntryManager

+ (instancetype)shared {
    static ZTOFloatingEntryManager *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[self alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _isCollapsed = [[NSUserDefaults standardUserDefaults] boolForKey:kZTOFloatCollapsedKey];
        _isOnNotDispatchPage = NO;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleNotDispatchTriggered)
                                                     name:kZTONotDispatchTriggeredNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(updateVisibility)
                                                     name:kZTOFilterConfigDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(updateVisibility)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
    }
    return self;
}

- (void)buildButtonIfNeeded {
    if (self.iconButton) return;

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.backgroundColor = [[UIColor colorWithRed:0.04 green:0.48 blue:1.0 alpha:1.0] colorWithAlphaComponent:0.86];
    btn.layer.cornerRadius = 18.0;
    btn.layer.shadowColor = [UIColor blackColor].CGColor;
    btn.layer.shadowOpacity = 0.25;
    btn.layer.shadowRadius = 5.0;
    btn.layer.shadowOffset = CGSizeMake(0, 2);
    btn.tintColor = [UIColor whiteColor];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [btn addTarget:self action:@selector(buttonTapped) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [btn addGestureRecognizer:pan];

    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    lp.minimumPressDuration = 0.55;
    [btn addGestureRecognizer:lp];

    self.iconButton = btn;
    [self applyAppearanceForCollapsedState:self.isCollapsed animated:NO];
}

- (void)handleNotDispatchTriggered {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = ZTOActiveKeyWindow();
        UIViewController *topVC = win ? ZTOTopViewController(win) : nil;
        if (topVC &&
            ![topVC isKindOfClass:[ZTOConfigViewController class]] &&
            ![topVC isKindOfClass:[UIAlertController class]]) {
            self.notDispatchVC = topVC;
        }
        self.isOnNotDispatchPage = YES;
        [self updateVisibility];
    });
}

- (BOOL)shouldIgnoreViewController:(UIViewController *)vc {
    if (!vc) return YES;
    if ([vc isKindOfClass:[ZTOConfigViewController class]] ||
        [vc isKindOfClass:[UIAlertController class]] ||
        [vc isKindOfClass:[UINavigationController class]] ||
        [vc isKindOfClass:[UITabBarController class]]) {
        return YES;
    }
    NSString *clsName = NSStringFromClass([vc class]);
    if ([clsName hasPrefix:@"UI"] || [clsName hasPrefix:@"_UI"] || [clsName hasPrefix:@"AV"] || [clsName hasPrefix:@"SF"]) {
        return YES;
    }
    // 忽略被嵌在父 VC 中的子容器（仅关注页面级 VC）
    if (vc.parentViewController &&
        ![vc.parentViewController isKindOfClass:[UINavigationController class]] &&
        ![vc.parentViewController isKindOfClass:[UITabBarController class]]) {
        return YES;
    }
    return NO;
}

- (void)handleViewControllerDidAppear:(UIViewController *)vc {
    if ([self shouldIgnoreViewController:vc]) return;
    if (self.isPresentingConfig) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.notDispatchVC && vc == self.notDispatchVC) {
            self.isOnNotDispatchPage = YES;
        } else {
            self.isOnNotDispatchPage = NO;
        }
        [self updateVisibility];
    });
}

- (void)updateVisibility {
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL shouldShow = self.isOnNotDispatchPage && !self.isPresentingConfig;
        if (!shouldShow) {
            self.iconButton.hidden = YES;
            return;
        }

        UIWindow *win = ZTOActiveKeyWindow();
        if (!win || CGRectIsEmpty(win.bounds)) return;

        [self buildButtonIfNeeded];
        if (self.iconButton.superview != win) {
            [self.iconButton removeFromSuperview];
            [win addSubview:self.iconButton];
            [self restoreOrInitPositionInWindow:win];
        }
        self.iconButton.hidden = NO;
        [win bringSubviewToFront:self.iconButton];
    });
}

- (void)restoreOrInitPositionInWindow:(UIWindow *)win {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    CGSize sz = self.isCollapsed ? CGSizeMake(16.0, 42.0) : CGSizeMake(36.0, 36.0);
    CGFloat w = win.bounds.size.width;
    CGFloat h = win.bounds.size.height;
    CGFloat topLimit = MAX(win.safeAreaInsets.top + 44.0, 90.0);
    CGFloat bottomLimit = MAX(topLimit + 40.0, h - win.safeAreaInsets.bottom - 90.0);

    CGFloat x = w - sz.width - 8.0;
    CGFloat y = MIN(MAX(260.0, topLimit), bottomLimit);

    if ([ud objectForKey:kZTOFloatPosXKey] && [ud objectForKey:kZTOFloatPosYKey]) {
        CGFloat savedX = [ud doubleForKey:kZTOFloatPosXKey];
        CGFloat savedY = [ud doubleForKey:kZTOFloatPosYKey];
        x = (savedX < w * 0.5) ? (self.isCollapsed ? 0.0 : 8.0) : (self.isCollapsed ? (w - sz.width) : (w - sz.width - 8.0));
        y = MIN(MAX(savedY, topLimit), bottomLimit);
    }
    self.iconButton.frame = CGRectMake(x, y, sz.width, sz.height);
}

- (void)applyAppearanceForCollapsedState:(BOOL)collapsed animated:(BOOL)animated {
    self.isCollapsed = collapsed;
    [[NSUserDefaults standardUserDefaults] setBool:collapsed forKey:kZTOFloatCollapsedKey];

    UIWindow *win = self.iconButton.superview ? (UIWindow *)self.iconButton.superview : ZTOActiveKeyWindow();
    CGFloat w = win ? win.bounds.size.width : 390.0;
    CGFloat curY = self.iconButton.frame.origin.y;
    BOOL onLeft = CGRectGetMidX(self.iconButton.frame) < w * 0.5;

    void (^updateBlock)(void) = ^{
        if (collapsed) {
            [self.iconButton setImage:nil forState:UIControlStateNormal];
            [self.iconButton setTitle:(onLeft ? @"›" : @"‹") forState:UIControlStateNormal];
            self.iconButton.titleLabel.font = [UIFont boldSystemFontOfSize:14.0];
            self.iconButton.alpha = 0.55;
            self.iconButton.layer.cornerRadius = 8.0;
            CGFloat targetX = onLeft ? 0.0 : (w - 16.0);
            self.iconButton.frame = CGRectMake(targetX, curY, 16.0, 42.0);
        } else {
            UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:17.0 weight:UIImageSymbolWeightSemibold];
            UIImage *gearImg = [UIImage systemImageNamed:@"gearshape.fill" withConfiguration:symCfg];
            if (gearImg) {
                [self.iconButton setTitle:nil forState:UIControlStateNormal];
                [self.iconButton setImage:gearImg forState:UIControlStateNormal];
            } else {
                [self.iconButton setImage:nil forState:UIControlStateNormal];
                [self.iconButton setTitle:@"⚙" forState:UIControlStateNormal];
                self.iconButton.titleLabel.font = [UIFont systemFontOfSize:18.0];
            }
            self.iconButton.alpha = 0.88;
            self.iconButton.layer.cornerRadius = 18.0;
            CGFloat targetX = onLeft ? 8.0 : (w - 36.0 - 8.0);
            self.iconButton.frame = CGRectMake(targetX, curY, 36.0, 36.0);
        }
    };

    if (animated) {
        [UIView animateWithDuration:0.22 animations:updateBlock];
    } else {
        updateBlock();
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIWindow *win = (UIWindow *)self.iconButton.superview;
    if (!win) return;

    if (pan.state == UIGestureRecognizerStateBegan) {
        self.dragStartCenter = self.iconButton.center;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint delta = [pan translationInView:win];
        CGFloat nx = self.dragStartCenter.x + delta.x;
        CGFloat ny = self.dragStartCenter.y + delta.y;
        CGFloat topLimit = MAX(win.safeAreaInsets.top + 24.0, 60.0);
        CGFloat bottomLimit = win.bounds.size.height - win.safeAreaInsets.bottom - 50.0;
        nx = MIN(MAX(nx, self.iconButton.bounds.size.width * 0.5), win.bounds.size.width - self.iconButton.bounds.size.width * 0.5);
        ny = MIN(MAX(ny, topLimit), bottomLimit);
        self.iconButton.center = CGPointMake(nx, ny);
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGFloat w = win.bounds.size.width;
        BOOL onLeft = self.iconButton.center.x < w * 0.5;
        CGFloat margin = self.isCollapsed ? 0.0 : 8.0;
        CGFloat targetX = onLeft ? margin : (w - self.iconButton.bounds.size.width - margin);
        CGFloat targetY = self.iconButton.frame.origin.y;
        [UIView animateWithDuration:0.22 animations:^{
            CGRect f = self.iconButton.frame;
            f.origin.x = targetX;
            self.iconButton.frame = f;
        }];
        if (self.isCollapsed) {
            [self.iconButton setTitle:(onLeft ? @"›" : @"‹") forState:UIControlStateNormal];
        }
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        [ud setDouble:targetX forKey:kZTOFloatPosXKey];
        [ud setDouble:targetY forKey:kZTOFloatPosYKey];
    }
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)lp {
    if (lp.state == UIGestureRecognizerStateBegan) {
        UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [gen impactOccurred];
        [self applyAppearanceForCollapsedState:!self.isCollapsed animated:YES];
    }
}

- (void)buttonTapped {
    if (self.isCollapsed) {
        [self applyAppearanceForCollapsedState:NO animated:YES];
        return;
    }
    [self presentConfigPanel];
}

- (void)presentConfigPanel {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.isPresentingConfig) return;
        UIWindow *win = ZTOActiveKeyWindow();
        UIViewController *topVC = ZTOTopViewController(win);
        if (!topVC) return;

        self.isPresentingConfig = YES;
        self.iconButton.hidden = YES;

        ZTOConfigViewController *cfgVC = [[ZTOConfigViewController alloc] init];
        __weak typeof(self) weakSelf = self;
        cfgVC.onDismiss = ^{
            weakSelf.isPresentingConfig = NO;
            [weakSelf updateVisibility];
        };

        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:cfgVC];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        [topVC presentViewController:nav animated:YES completion:nil];
    });
}

@end

@implementation ZTOConfigUI

+ (void)installFloatingEntry {
    dispatch_async(dispatch_get_main_queue(), ^{
        [ZTOFloatingEntryManager shared];
    });
}

+ (void)handleViewControllerDidAppear:(UIViewController *)vc {
    [[ZTOFloatingEntryManager shared] handleViewControllerDidAppear:vc];
}

+ (void)presentConfigPanel {
    [[ZTOFloatingEntryManager shared] presentConfigPanel];
}

@end
