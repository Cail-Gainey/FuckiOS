#!/usr/bin/env bash
# 本机只验证行为与接口，不打包、不安装、不读取用户通知。
set -euo pipefail
DN_TEST_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DN_TEST_OUTPUT="$(mktemp -d "${TMPDIR:-/tmp}/fuckios-dynamic-tests.XXXXXX")"
trap 'rm -rf "$DN_TEST_OUTPUT"' EXIT
clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    "$DN_TEST_ROOT/Shared/DNState.m" "$DN_TEST_ROOT/SpringBoard/DNPrivate.m" "$DN_TEST_ROOT/Tests/DNBehaviorTests.m" \
    -framework Foundation -framework CoreFoundation -o "$DN_TEST_OUTPUT/behavior"
"$DN_TEST_OUTPUT/behavior"
mkdir -p "$DN_TEST_OUTPUT/UIKit"
cat > "$DN_TEST_OUTPUT/UIKit/UIKit.h" <<'UIKIT'
// 测试专用剪贴板替身；不参与 iOS 构建。
#import <Foundation/Foundation.h>
extern NSString *const UIPasteboardOptionLocalOnly;
extern NSString *const UIPasteboardOptionExpirationDate;
@interface UIPasteboard : NSObject
+ (instancetype)generalPasteboard;
- (void)setItems:(NSArray *)items options:(NSDictionary *)options;
@end
UIKIT
clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    -I "$DN_TEST_OUTPUT" -include "$DN_TEST_ROOT/Tests/DNRuntimeShim.h" \
    "$DN_TEST_ROOT/Shared/DNState.m" "$DN_TEST_ROOT/Shared/DNConfigStore.m" \
    "$DN_TEST_ROOT/SpringBoard/DNPrivate.m" "$DN_TEST_ROOT/SpringBoard/DNRuntime.m" "$DN_TEST_ROOT/Tests/DNRuntimeTests.m" \
    -framework Foundation -framework CoreFoundation -o "$DN_TEST_OUTPUT/runtime"
"$DN_TEST_OUTPUT/runtime"
DN_LOGOS_PATH="${DN_LOGOS_PATH:-${THEOS:-}/bin/logos.pl}"
if [[ -f "$DN_LOGOS_PATH" ]]; then
    perl "$DN_LOGOS_PATH" -c generator=internal "$DN_TEST_ROOT/SpringBoard/Tweak.xm" > "$DN_TEST_OUTPUT/DNTweak.generated.mm"
    clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
        -I "$DN_TEST_OUTPUT" -I "$DN_TEST_ROOT/SpringBoard" \
        "$DN_TEST_ROOT/SpringBoard/DNPrivate.m" "$DN_TEST_ROOT/Shared/DNState.m" "$DN_TEST_ROOT/Tests/DNHookTests.mm" \
        -framework Foundation -framework CoreFoundation -lc++ -o "$DN_TEST_OUTPUT/hooks"
    "$DN_TEST_OUTPUT/hooks"
else
    echo 'SKIP: production Dynamic Logos hook tests (Theos/Logos unavailable)'
fi
