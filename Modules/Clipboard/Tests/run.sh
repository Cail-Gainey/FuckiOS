#!/usr/bin/env bash
# 在内存偏好替身上运行行为测试，不安装 Theos，也不改写用户配置。
set -euo pipefail

FC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FC_TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/fuckclip-tests.XXXXXX")"
trap 'rm -rf "$FC_TEST_DIR"' EXIT

clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    -include "$FC_ROOT/Tests/PreferencesShim.h" \
    -include "$FC_ROOT/Tests/NotificationStateShim.h" \
    "$FC_ROOT/Tests/SharedBehaviorTests.m" "$FC_ROOT/Tests/PreferencesShim.m" "$FC_ROOT/Tests/NotificationStateShim.m" \
    "$FC_ROOT/Shared/FCConfigStore.m" "$FC_ROOT/Shared/FCIPCProtocol.m" \
    -framework Foundation -framework CoreFoundation \
    -o "$FC_TEST_DIR/shared-tests"
"$FC_TEST_DIR/shared-tests"

clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    -include "$FC_ROOT/Tests/NotifyShim.h" \
    -include "$FC_ROOT/Tests/PreferencesShim.h" \
    "$FC_ROOT/Tests/DaemonRegressionTests.m" \
    "$FC_ROOT/Tests/PreferencesShim.m" \
    "$FC_ROOT/Daemon/FCDaemonIPC.m" \
    "$FC_ROOT/Daemon/FCBlockHelper.m" \
    "$FC_ROOT/Shared/FCConfigStore.m" \
    "$FC_ROOT/Shared/FCIPCProtocol.m" \
    -framework Foundation -framework CoreFoundation \
    -o "$FC_TEST_DIR/daemon-tests"
"$FC_TEST_DIR/daemon-tests"

clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    -include "$FC_ROOT/Tests/LoggingShim.h" \
    "$FC_ROOT/Tests/CompatibilityTests.m" \
    -framework Foundation -o "$FC_TEST_DIR/compatibility-tests"
"$FC_TEST_DIR/compatibility-tests"

clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    "$FC_ROOT/Tests/ConnectionContextTests.m" \
    -framework Foundation -o "$FC_TEST_DIR/connection-tests"
"$FC_TEST_DIR/connection-tests"

# 提取生产说明项工厂和点击方法，在 Foundation 替身上执行原方法，避免测试复写业务逻辑。
python3 - "$FC_ROOT" "$FC_TEST_DIR" <<'PY'
from pathlib import Path
import sys

root, output = map(Path, sys.argv[1:])
headers = (root / 'Settings/FCPreferencesHeaders.h').read_text()
declarations = headers.split('typedef NS_ENUM(NSInteger, PSCellType)', 1)[1].split('@interface PSListController', 1)[0]
(output / 'PreferencesDeclarations.h').write_text(
    '#import <Foundation/Foundation.h>\nNS_ASSUME_NONNULL_BEGIN\n'
    + 'typedef NS_ENUM(NSInteger, PSCellType)' + declarations + '\nNS_ASSUME_NONNULL_END\n')
source = (root / 'Settings/FCRootListController.m').read_text()
factories = source.split('#pragma mark - Specifiers', 1)[1].split('#pragma mark - Read / Write Backed by FCConfigStore', 1)[0]
navigation = source.split('#pragma mark - Navigation & Actions', 1)[1].split('- (void)triggerTestPopup', 1)[0]
preferences = source.split('#pragma mark - Read / Write Backed by FCConfigStore', 1)[1].split('#pragma mark - Navigation & Actions', 1)[0]
dismissal = source.split('- (void)dismissTestPrompts:', 1)[1].split('#pragma mark - Specifiers', 1)[0]
(output / 'RootPreferencesFixture.m').write_text(
    '#import "PreferencesFixture.h"\n#import "../Shared/FCConfigStore.h"\n'
    + '@implementation FCRootListController\n' + factories + preferences + navigation
    + '- (void)dismissTestPrompts:' + dismissal + '\n@end\n')
manager = (root / 'SpringBoard/FCPromptManager.m').read_text()
ack = manager.split('- (void)sendAckForRequest:', 1)[1].split('- (void)sendResponse:', 1)[0]
discard = manager.split('- (void)discardTestPrompts', 1)[1].split('- (void)handleIncomingPromptRequest:', 1)[0]
dispatch = manager.split('- (void)handleIncomingPromptRequest:', 1)[1].split('- (nullable UIWindowScene *)activeWindowScene', 1)[0]
(output / 'PromptDispatchFixture.m').write_text(
    '#import "PromptDispatchFixture.h"\n#import "../Shared/FCConfigStore.h"\n'
    + '@implementation FCPromptManager\n- (void)sendAckForRequest:' + ack
    + '- (void)discardTestPrompts' + discard
    + '- (void)handleIncomingPromptRequest:' + dispatch + '\n@end\n')
daemon = (root / 'Daemon/Tweak.xm').read_text()
(output / 'HookInstallationTypes.inc').write_text(
    'typedef NS_ENUM(NSInteger, FCHookKind)' + daemon.split('typedef NS_ENUM(NSInteger, FCHookKind)', 1)[1]
    .split('#pragma mark - Caller Identity Resolution', 1)[0]
    + 'static const NSUInteger FCMaxHookArgs' + daemon.split('static const NSUInteger FCMaxHookArgs', 1)[1]
    .split('static BOOL FCIsBlockObject', 1)[0])
(output / 'HookInstallationProduction.inc').write_text(
    'static IMP FCCreateTrampolineIMP' + daemon.split('static IMP FCCreateTrampolineIMP', 1)[1]
    .split('static void FCHookIOS16NativeAuthMethodIfPresent', 1)[0]
    + 'static void FCHookPasteboardServerClass' + daemon.split('static void FCHookPasteboardServerClass', 1)[1]
    .split('static BOOL FCClassImplementsPasteboardServer', 1)[0])
probe = source.split('- (void)triggerTestPopup', 1)[1].split('- (void)confirmResetAllRules', 1)[0]
(output / 'RootProbeFixture.m').write_text(
    '#import "ProbeDispatchFixture.h"\n@implementation FCRootListController\n'
    + '- (void)triggerTestPopup' + probe + '\n@end\n')
PY
clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    -I "$FC_ROOT/Tests" -I "$FC_TEST_DIR" \
    -include "$FC_ROOT/Tests/PreferencesShim.h" \
    "$FC_TEST_DIR/RootPreferencesFixture.m" "$FC_ROOT/Tests/PreferencesNavigationTests.m" \
    "$FC_ROOT/Tests/PreferencesShim.m" "$FC_ROOT/Shared/FCConfigStore.m" \
    -framework Foundation -framework CoreFoundation -o "$FC_TEST_DIR/preferences-tests"
"$FC_TEST_DIR/preferences-tests"

clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    -I "$FC_ROOT/Tests" -I "$FC_TEST_DIR" \
    -include "$FC_ROOT/Tests/PreferencesShim.h" -include "$FC_ROOT/Tests/NotifyShim.h" \
    "$FC_TEST_DIR/PromptDispatchFixture.m" "$FC_ROOT/Tests/PromptDispatchTests.m" \
    "$FC_ROOT/Tests/PreferencesShim.m" "$FC_ROOT/Shared/FCConfigStore.m" "$FC_ROOT/Shared/FCIPCProtocol.m" \
    -framework Foundation -framework CoreFoundation -o "$FC_TEST_DIR/prompt-dispatch-tests"
"$FC_TEST_DIR/prompt-dispatch-tests"

# Logos 的生产文件按 Objective-C++ 编译，测试提取代码使用相同常量与 ABI 规则。
clang -x objective-c++ -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    -I "$FC_TEST_DIR" "$FC_ROOT/Tests/HookInstallationTests.m" \
    -framework Foundation -lc++ -o "$FC_TEST_DIR/hook-installation-tests"
"$FC_TEST_DIR/hook-installation-tests"

clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    -I "$FC_ROOT/Tests" -I "$FC_TEST_DIR" -include "$FC_ROOT/Tests/PreferencesShim.h" \
    "$FC_TEST_DIR/RootProbeFixture.m" "$FC_ROOT/Tests/ProbeDispatchTests.m" \
    "$FC_ROOT/Tests/PreferencesShim.m" "$FC_ROOT/Shared/FCConfigStore.m" "$FC_ROOT/Shared/FCIPCProtocol.m" \
    -framework Foundation -framework CoreFoundation -o "$FC_TEST_DIR/probe-dispatch-tests"
"$FC_TEST_DIR/probe-dispatch-tests"
