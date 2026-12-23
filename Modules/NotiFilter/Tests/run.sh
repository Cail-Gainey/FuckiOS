#!/usr/bin/env bash
# 本机行为测试仅用系统框架，不构建安装包、不写用户偏好。
set -euo pipefail
NF_TEST_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NF_TEST_OUTPUT="$(mktemp -d "${TMPDIR:-/tmp}/fuckios-notifilter-tests.XXXXXX")"
trap 'rm -rf "$NF_TEST_OUTPUT"' EXIT
clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    -include "$NF_TEST_ROOT/Tests/NFPreferencesShim.h" \
    "$NF_TEST_ROOT/Shared/NFConfigStore.m" "$NF_TEST_ROOT/Shared/NFRuleEngine.m" \
    "$NF_TEST_ROOT/SpringBoard/NFBulletinParser.m" "$NF_TEST_ROOT/SpringBoard/NFRuntime.m" \
    "$NF_TEST_ROOT/Tests/NFBehaviorTests.m" \
    -framework Foundation -framework CoreFoundation -framework UserNotifications \
    -o "$NF_TEST_OUTPUT/notifilter-tests"
"$NF_TEST_OUTPUT/notifilter-tests"
# CI 已安装 Theos；无 Theos 的本机仍执行全部业务测试，显式提供路径可补测 Logos。
NF_LOGOS_PATH="${NF_LOGOS_PATH:-${THEOS:-}/bin/logos.pl}"
if [[ -f "$NF_LOGOS_PATH" ]]; then
    perl "$NF_LOGOS_PATH" -c generator=internal "$NF_TEST_ROOT/SpringBoard/Tweak.xm" > "$NF_TEST_OUTPUT/NFTweak.generated.mm"
    clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
        -I "$NF_TEST_OUTPUT" -I "$NF_TEST_ROOT/SpringBoard" \
        -include "$NF_TEST_ROOT/Tests/NFPreferencesShim.h" \
        "$NF_TEST_ROOT/Shared/NFConfigStore.m" "$NF_TEST_ROOT/Shared/NFRuleEngine.m" \
        "$NF_TEST_ROOT/SpringBoard/NFBulletinParser.m" \
        "$NF_TEST_ROOT/Tests/NFHookTests.mm" \
        -framework Foundation -framework CoreFoundation -lc++ -o "$NF_TEST_OUTPUT/hook-tests"
    "$NF_TEST_OUTPUT/hook-tests"
else
    echo 'SKIP: production Logos hook test (Theos/Logos unavailable)'
fi

# 用 Foundation 界面替身编译完整生产首页，检查 Preferences 导航参数与真实路由。
mkdir -p "$NF_TEST_OUTPUT/UIKit"
cat > "$NF_TEST_OUTPUT/UIKit/UIKit.h" <<'UIKIT'
// 导航测试专用 UIKit 替身，不参与 iOS 插件构建。
#import <Foundation/Foundation.h>
@protocol UITableViewDelegate <NSObject>
@end
@protocol UITableViewDataSource <NSObject>
@end
@class UIViewController;
@interface UINavigationController : NSObject
@property (nonatomic, strong) UIViewController *lastController;
@property (nonatomic, assign) NSUInteger pushCount;
- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated;
@end
@interface UIViewController : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) UINavigationController *navigationController;
@property (nonatomic, assign) NSUInteger defaultSelectionCount;
- (void)viewDidLoad;
- (void)viewWillAppear:(BOOL)animated;
@end
@interface UITableViewController : UIViewController
@end
@interface UITableView : NSObject
@property (nonatomic, assign) NSUInteger deselectionCount;
- (void)deselectRowAtIndexPath:(NSIndexPath *)indexPath animated:(BOOL)animated;
@end
@interface UIImage : NSObject
@end
UIKIT
# PSListController 必须先由真实 Preferences 头声明，再补充测试选择方法。
cat > "$NF_TEST_OUTPUT/NavigationDeclarations.h" <<'DECLARATIONS'
#import "FIPreferencesHeaders.h"
@interface PSListController (NFTestSelection)
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath;
@end
DECLARATIONS
clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    -I "$NF_TEST_OUTPUT" -I "$NF_TEST_ROOT/../../Prefs" -include "$NF_TEST_OUTPUT/NavigationDeclarations.h" \
    -include "$NF_TEST_ROOT/Tests/NFPreferencesShim.h" \
    "$NF_TEST_ROOT/Settings/NFRootListController.m" "$NF_TEST_ROOT/Shared/NFConfigStore.m" \
    "$NF_TEST_ROOT/Shared/NFRuleEngine.m" "$NF_TEST_ROOT/Tests/NFPreferencesNavigationTests.m" \
    -framework Foundation -framework CoreFoundation -o "$NF_TEST_OUTPUT/navigation-tests"
"$NF_TEST_OUTPUT/navigation-tests"
