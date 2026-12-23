"""在命令替身上执行安装脚本，验证 daemon 重启与命令缺失回退，不终止真实进程。"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def check_restart(name, *, killall_present=True, pasted_status=0, preferences_status=0, pkill_status=0):
    """Args:
        name (str): 当前重启场景。
        killall_present (bool): 是否提供 killall 命令。
        pasted_status (int): killall 重启 pasted 的返回值。
        preferences_status (int): killall 结束设置进程的返回值。
        pkill_status (int): pkill 回退的返回值。
    Returns:
        None: 失败时抛出断言。
    """
    script = Path(__file__).resolve().parents[1] / "layout/DEBIAN/postinst"
    with tempfile.TemporaryDirectory(prefix="fuckios-postinstall-tests-") as temporary:
        temporary = Path(temporary)
        commands = temporary / "bin"
        commands.mkdir()
        events = temporary / "events.jsonl"
        stub = f"#!{sys.executable}\n" + '''import json, os, sys
from pathlib import Path
command = Path(sys.argv[0]).name
with open(os.environ["FC_TEST_EVENTS"], "a") as output:
    output.write(json.dumps([command, *sys.argv[1:]]) + "\\n")
if command == "pkill":
    raise SystemExit(int(os.environ["FC_TEST_PKILL_STATUS"]))
key = "FC_TEST_PASTED_STATUS" if sys.argv[-1] == "pasted" else "FC_TEST_PREFERENCES_STATUS"
raise SystemExit(int(os.environ[key]))
'''
        for command in (["killall", "pkill"] if killall_present else ["pkill"]):
            executable = commands / command
            executable.write_text(stub)
            executable.chmod(0o755)
        environment = dict(os.environ, PATH=str(commands), FC_TEST_EVENTS=str(events),
                           FC_TEST_PASTED_STATUS=str(pasted_status),
                           FC_TEST_PREFERENCES_STATUS=str(preferences_status),
                           FC_TEST_PKILL_STATUS=str(pkill_status))
        result = subprocess.run(["/bin/sh", str(script)], env=environment, capture_output=True, text=True)
        assert result.returncode == 0, (name, result.stderr)
        calls = [json.loads(line) for line in events.read_text().splitlines()]
        expected = []
        if killall_present:
            expected.append(["killall", "-9", "pasted"])
        if not killall_present or pasted_status:
            expected.append(["pkill", "-9", "-x", "pasted"])
        if killall_present:
            expected.append(["killall", "Preferences"])
        if not killall_present or preferences_status:
            expected.append(["pkill", "-x", "Preferences"])
        assert calls == expected, (name, calls, expected)


if __name__ == "__main__":
    check_restart("killall succeeds")
    check_restart("pasted needs pkill", pasted_status=1)
    check_restart("settings needs pkill", preferences_status=1)
    check_restart("both need pkill", pasted_status=1, preferences_status=1)
    check_restart("killall unavailable", killall_present=False)
    check_restart("processes already absent", pasted_status=1, preferences_status=1, pkill_status=1)
    print("PASS: postinst force-restarts pasted, falls back to exact pkill, tolerates absent processes")
