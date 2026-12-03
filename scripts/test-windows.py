"""Run the Lua 5.1 suite with an installed lupa runtime on Windows."""
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# Reuse the workspace's existing Lua runtime without adding a shipped dependency.
runtime = ROOT.parent / ".tools" / "lua-test-runtime"
if runtime.exists():
    sys.path.insert(0, str(runtime))
from lupa.lua51 import LuaRuntime

os.chdir(ROOT)
for source in sorted(ROOT.glob("*.lua")):
    lua = LuaRuntime()
    lua.execute("assert(loadfile(...))", str(source))
for test in sorted((ROOT / "tests").glob("*.test.lua")):
    print(f"Running {test.name}", flush=True)
    LuaRuntime().execute(test.read_text(encoding="utf-8"))
