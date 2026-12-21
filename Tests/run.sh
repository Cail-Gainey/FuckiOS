#!/usr/bin/env bash
# 公共行为检查与模块原有回归测试；不安装 Theos、不改用户偏好。
set -euo pipefail
FI_TEST_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bash "$FI_TEST_ROOT/Modules/Clipboard/Tests/run.sh"
FI_TEST_OUTPUT="$(mktemp -d "${TMPDIR:-/tmp}/fuckios-tests.XXXXXX")"
trap 'rm -rf "$FI_TEST_OUTPUT"' EXIT
for feature_enabled in 0 1; do
    clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
        -DFI_HAS_CLIPBOARD="$feature_enabled" "$FI_TEST_ROOT/Tests/FeatureAndPreviewTests.m" \
        -framework Foundation -framework CoreFoundation -o "$FI_TEST_OUTPUT/features-$feature_enabled"
    "$FI_TEST_OUTPUT/features-$feature_enabled"
done
