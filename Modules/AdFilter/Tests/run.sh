#!/usr/bin/env bash
# 本地行为测试使用系统 Foundation 与内存偏好；不安装 Theos、不生成 deb。
set -euo pipefail
AF_TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AF_ROOT="$(cd "$AF_TEST_DIR/.." && pwd)"
AF_OUTPUT="$(mktemp -d "${TMPDIR:-/tmp}/fuckios-adfilter-tests.XXXXXX")"
trap 'rm -rf "$AF_OUTPUT"' EXIT
AF_FLAGS=(-fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter -include "$AF_TEST_DIR/AFPreferencesShim.h")
clang "${AF_FLAGS[@]}" "$AF_ROOT/Shared/AFRuleEngine.m" "$AF_ROOT/Shared/AFConfigStore.m" \
    "$AF_TEST_DIR/AFPreferencesShim.m" "$AF_TEST_DIR/AFSharedTests.m" \
    -framework Foundation -framework CoreFoundation -o "$AF_OUTPUT/shared-tests"
"$AF_OUTPUT/shared-tests"
clang "${AF_FLAGS[@]}" "$AF_ROOT/Shared/AFRuleEngine.m" "$AF_ROOT/Shared/AFConfigStore.m" \
    "$AF_TEST_DIR/AFPreferencesShim.m" "$AF_TEST_DIR/AFDownloadTests.m" \
    -framework Foundation -framework CoreFoundation -o "$AF_OUTPUT/download-tests"
"$AF_OUTPUT/download-tests"
clang "${AF_FLAGS[@]}" "$AF_ROOT/Shared/AFRuleEngine.m" "$AF_ROOT/Shared/AFConfigStore.m" \
    "$AF_ROOT/Runtime/AFBlockingProtocol.m" "$AF_ROOT/Runtime/AFSDKHooks.m" \
    "$AF_ROOT/Runtime/Tweak.m" -DAF_RUNTIME_TESTING=1 \
    "$AF_TEST_DIR/AFPreferencesShim.m" "$AF_TEST_DIR/AFRuntimeTests.m" \
    -framework Foundation -framework CoreFoundation -o "$AF_OUTPUT/runtime-tests"
"$AF_OUTPUT/runtime-tests"
clang "${AF_FLAGS[@]}" -I "$AF_TEST_DIR" \
    "$AF_ROOT/Shared/AFRuleEngine.m" "$AF_ROOT/Shared/AFConfigStore.m" \
    "$AF_ROOT/Settings/AFRootListController.m" "$AF_ROOT/Settings/AFRulesListController.m" \
    "$AF_TEST_DIR/AFPreferencesShim.m" "$AF_TEST_DIR/AFSettingsTests.m" \
    -framework Foundation -framework CoreFoundation -o "$AF_OUTPUT/settings-tests"
"$AF_OUTPUT/settings-tests"
