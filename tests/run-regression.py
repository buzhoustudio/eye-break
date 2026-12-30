#!/usr/bin/env python3
"""Run EyeBreak macOS regression suites inside an isolated temporary data directory."""
from pathlib import Path
import os
import subprocess
import tempfile

here = Path(__file__).resolve().parent
source = (here.parent / "EyeBreak.swift").read_text(encoding="utf-8")
main = source.split("// MARK: - 入口", 1)[0]

with tempfile.TemporaryDirectory(prefix="eyebreak-regression-") as directory:
    temp = Path(directory)
    swift = temp / "regression.swift"
    env = os.environ.copy()
    env["CLANG_MODULE_CACHE_PATH"] = str(temp / "clang-cache")
    binary = temp / "regression"

    # 1. Core workflow, custom records directory, timeline editing, and crash/restart recovery
    swift.write_text(main + "\n" + (here / "regression-tests.swift").read_text(encoding="utf-8"), encoding="utf-8")
    subprocess.run(["swiftc", "-module-cache-path", str(temp / "swift-cache"), str(swift), "-o", str(binary)], check=True, env=env)
    subprocess.run([str(binary)], check=True, env=env)

    # 2. Virtual-clock idle pause & away reset boundary tests
    start = main.index("func hidIdleSeconds() -> Double {")
    end = main.index("// MARK: - 遮罩界面", start)
    idle_main = main[:start] + "var mockIdle: Double = 0\nfunc hidIdleSeconds() -> Double { mockIdle }\n\n" + main[end:]
    swift.write_text(idle_main + "\n" + (here / "idle-timing-tests.swift").read_text(encoding="utf-8"), encoding="utf-8")
    subprocess.run(["swiftc", "-module-cache-path", str(temp / "swift-cache"), str(swift), "-o", str(binary)], check=True, env=env)
    subprocess.run([str(binary)], check=True, env=env)

    # 3. Work-block editor dialog hit-test & focus verification
    swift.write_text(main + "\n" + (here / "dialog-layout-tests.swift").read_text(encoding="utf-8"), encoding="utf-8")
    subprocess.run(["swiftc", "-module-cache-path", str(temp / "swift-cache"), str(swift), "-o", str(binary)], check=True, env=env)
    subprocess.run([str(binary)], check=True, env=env)

    # 4. Fullscreen overlay geometry, zero horizontal overflow, and custom rest input box verification
    swift.write_text(main + "\n" + (here / "overlay-layout-tests.swift").read_text(encoding="utf-8"), encoding="utf-8")
    subprocess.run(["swiftc", "-module-cache-path", str(temp / "swift-cache"), str(swift), "-o", str(binary)], check=True, env=env)
    subprocess.run([str(binary)], check=True, env=env)
