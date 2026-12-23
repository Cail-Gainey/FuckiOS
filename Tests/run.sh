#!/usr/bin/env bash
# 公共行为检查与各模块回归测试；不安装 Theos、不改用户偏好。
set -euo pipefail
FI_TEST_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
python3 "$FI_TEST_ROOT/Tests/PostInstallTests.py"
python3 "$FI_TEST_ROOT/Tests/RepositoryTests.py"
bash "$FI_TEST_ROOT/Modules/Clipboard/Tests/run.sh"
if [[ -f "$FI_TEST_ROOT/Modules/AppJump/Tests/run.sh" ]]; then
    bash "$FI_TEST_ROOT/Modules/AppJump/Tests/run.sh"
fi
bash "$FI_TEST_ROOT/Modules/NotiFilter/Tests/run.sh"
bash "$FI_TEST_ROOT/Modules/AdFilter/Tests/run.sh"
bash "$FI_TEST_ROOT/Modules/Dynamic/Tests/run.sh"
FI_TEST_OUTPUT="$(mktemp -d "${TMPDIR:-/tmp}/fuckios-tests.XXXXXX")"
trap 'rm -rf "$FI_TEST_OUTPUT"' EXIT
for clip_enabled in 0 1; do
    for jump_enabled in 0 1; do
        for noti_enabled in 0 1; do
            for ad_enabled in 0 1; do
              for dynamic_enabled in 0 1; do
                clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
                    -DFI_HAS_CLIPBOARD="$clip_enabled" -DFI_HAS_APPJUMP="$jump_enabled" \
                    -DFI_HAS_NOTIFILTER="$noti_enabled" -DFI_HAS_ADFILTER="$ad_enabled" \
                    -DFI_HAS_DYNAMIC="$dynamic_enabled" \
                    "$FI_TEST_ROOT/Tests/FeatureAndPreviewTests.m" \
                    -framework Foundation -framework CoreFoundation -o "$FI_TEST_OUTPUT/features-$clip_enabled-$jump_enabled-$noti_enabled-$ad_enabled-$dynamic_enabled"
                "$FI_TEST_OUTPUT/features-$clip_enabled-$jump_enabled-$noti_enabled-$ad_enabled-$dynamic_enabled"
              done
            done
        done
    done
done
mkdir -p "$FI_TEST_OUTPUT/UIKit"
cat <<'EOF' > "$FI_TEST_OUTPUT/UIKit/UIKit.h"
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@protocol UITableViewDelegate <NSObject>
@end
@protocol UITableViewDataSource <NSObject>
@end
@interface UITableView : NSObject
@end
@interface UIImage : NSObject
@end
@interface UIViewController : NSObject
@property (nonatomic, copy, nullable) NSString *title;
- (void)viewDidLoad;
- (void)viewWillAppear:(BOOL)animated;
@end
@interface UIPasteboard : NSObject
@property (nonatomic, readonly) BOOL hasStrings;
+ (instancetype)generalPasteboard;
@end
NS_ASSUME_NONNULL_END
EOF
cat <<'EOF' > "$FI_TEST_OUTPUT/RootPrefsShim.h"
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>
CFPropertyListRef FITestPreferencesCopyValue(CFStringRef key, CFStringRef domain, CFStringRef user, CFStringRef host) CF_RETURNS_RETAINED;
void FITestPreferencesSetValue(CFStringRef key, CFPropertyListRef value, CFStringRef domain, CFStringRef user, CFStringRef host);
Boolean FITestPreferencesSynchronize(CFStringRef domain, CFStringRef user, CFStringRef host);
uint32_t FITestNotifyPost(const char *name);
#define CFPreferencesCopyValue FITestPreferencesCopyValue
#define CFPreferencesSetValue FITestPreferencesSetValue
#define CFPreferencesSynchronize FITestPreferencesSynchronize
#define notify_post FITestNotifyPost
EOF
clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    -I "$FI_TEST_OUTPUT" \
    -include "$FI_TEST_OUTPUT/RootPrefsShim.h" \
    "$FI_TEST_ROOT/Prefs/FIRootListController.m" \
    "$FI_TEST_ROOT/Tests/RootSwitchTests.m" \
    -framework Foundation -framework CoreFoundation -o "$FI_TEST_OUTPUT/root-switch-tests"
"$FI_TEST_OUTPUT/root-switch-tests"
