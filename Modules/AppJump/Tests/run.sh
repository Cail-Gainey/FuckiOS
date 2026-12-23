#!/usr/bin/env bash
# 应用跳转拦截模块本机回归测试（不依赖 Theos，不修改宿主机偏好）。
set -euo pipefail

AJ_TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AJ_MOD_ROOT="$(cd "$AJ_TEST_DIR/.." && pwd)"
AJ_OUT="$(mktemp -d "${TMPDIR:-/tmp}/fuckios-appjump-tests.XXXXXX")"
trap 'rm -rf "$AJ_OUT"' EXIT

COMMON_FLAGS=(-fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter)

clang "${COMMON_FLAGS[@]}" \
    -DAJ_PREFS_OVERRIDDEN=1 \
    -include "$AJ_TEST_DIR/AJPrefsTestShim.h" \
    "$AJ_MOD_ROOT/Shared/AJConfigStore.m" \
    "$AJ_MOD_ROOT/Shared/AJRuleEngine.m" \
    "$AJ_TEST_DIR/AJRuleEngineTests.m" \
    -framework Foundation -framework CoreFoundation \
    -o "$AJ_OUT/rule-engine-tests"
"$AJ_OUT/rule-engine-tests"

clang "${COMMON_FLAGS[@]}" \
    "$AJ_MOD_ROOT/SpringBoard/AJRequestParser.m" \
    "$AJ_MOD_ROOT/Shared/AJConfigStore.m" \
    "$AJ_TEST_DIR/AJRequestParserTests.m" \
    -DAJ_PREFS_OVERRIDDEN=1 \
    -include "$AJ_TEST_DIR/AJPrefsTestShim.h" \
    -framework Foundation -framework CoreFoundation \
    -o "$AJ_OUT/request-parser-tests"
"$AJ_OUT/request-parser-tests"
