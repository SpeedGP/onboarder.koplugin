#!/usr/bin/env python3
"""Run Onboarder's screens against KOReader's real layout and gesture code.

    pip install lupa
    python3 spec/run.py

The first run fetches KOReader's frontend/ui widgets (sparse, ~2 MB) into
spec/.koreader/. Text, images and the screen buffer are stubbed (spec/stubs.lua);
the buffer fails loudly on anything drawn off-screen.
"""
import os, shutil, subprocess, sys
from lupa import LuaRuntime

here = os.path.dirname(os.path.abspath(__file__))
plugin = os.path.dirname(here)
ko = os.path.join(here, ".koreader")
if not os.path.isdir(os.path.join(ko, "frontend", "ui", "widget")):
    shutil.rmtree(ko, ignore_errors=True)
    subprocess.run(["git", "clone", "--depth", "1", "--filter=blob:none", "--sparse",
                    "https://github.com/koreader/koreader.git", ko], check=True)
    subprocess.run(["git", "-C", ko, "sparse-checkout", "set", "--no-cone", "/frontend/ui/widget/*",
                    "/frontend/ui/geometry.lua", "/frontend/ui/gesturerange.lua", "/frontend/ui/event.lua",
                    "/frontend/ui/size.lua", "/frontend/optmath.lua"], check=True)

data = os.path.join(here, ".testdata")
shutil.rmtree(data, ignore_errors=True)
os.makedirs(data)
lua = LuaRuntime()
g = lua.globals()
g.KO_FRONTEND = os.path.join(ko, "frontend")
g.PLUGIN_DIR = sys.argv[1] if len(sys.argv) > 1 else plugin
g.STUBS = os.path.join(here, "stubs.lua")
g.TEST_DATA = data
g.TEST_attr = lambda p: ("directory" if os.path.isdir(p) else "file") if os.path.exists(p) else None
g.TEST_mkdir = lambda p: os.makedirs(p, exist_ok=True)
g.TEST_ls = lambda p: lua.table_from([".", ".."] + sorted(os.listdir(p)))
try:
    lua.execute(open(os.environ.get('DRIVER', os.path.join(here, 'ui_test.lua'))).read())
except Exception as e:
    print("FAILED:", e)
    sys.exit(1)
finally:
    shutil.rmtree(data, ignore_errors=True)
