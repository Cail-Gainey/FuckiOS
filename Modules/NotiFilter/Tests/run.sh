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
