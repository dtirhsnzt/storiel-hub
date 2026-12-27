#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""build_allinone.py · 把 scripts/ 下三件套拼成 dist/StOriel_AllInOne.lua

用法:
    python3 tools/build_allinone.py

无第三方依赖, Python 3.6+。
每段源码各自包进一个 pcall(function() ... end), 一段报错不拖死其余两段;
文件末尾按全局表是否产出判定, 打印 "[AllInOne] 脚本加载成功" 或 "[AllInOne] 脚本加载失败"。
"""

import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC_DIR = os.path.join(ROOT, "scripts")
OUT_PATH = os.path.join(ROOT, "dist", "StOriel_AllInOne.lua")

# (文件名, 成功后必须出现的全局表名)
PARTS = [
    ("StOriel_Stealth.lua", "StOrielStealth"),
    ("StOriel_Hub.lua",     "StOrielHub"),
    ("StOriel_Probe.lua",   "StOrielProbe"),
]

HEADER = """--[[
    StOriel AllInOne v1 · 圣奥里 (StOriel) 三件套合并脚本 (单次粘贴 / 单次 loadstring)
    内置顺序: Stealth v4 (反作弊绕过) → Hub v5 (功能面板) → Probe v7 (抓包器)
    用法: 整段粘贴执行; 或 loadstring(game:HttpGet(".../dist/StOriel_AllInOne.lua"))()
    三段各自 pcall 包裹: 一段报错不拖死其余两段, 重跑先按栈顶到底卸旧三件套, 不叠 hook
    结束提示: "[AllInOne] 脚本加载成功" 或 "[AllInOne] 脚本加载失败 | Stealth=.. Hub=.. Probe=.."
    卸载: getgenv().StOrielProbe.destroy() / getgenv().StOrielHub.destroy() / getgenv().StOrielStealth.destroy()
    本文件由 tools/build_allinone.py 自动生成, 改代码请改 scripts/ 下对应文件后重新生成
]]
"""

PRELUDE = """
local function __upG()
    if type(getgenv) == "function" then
        local ok, g = pcall(getgenv)
        if ok and type(g) == "table" then return g end
    end
    return _G
end

-- 重跑先卸旧三件套: Probe → Hub → Stealth (按 hook 栈从上往下, 防止 __namecall 链越叠越长)
do
    local g = __upG()
    for _, tag in ipairs({ "StOrielProbe", "StOrielHub", "StOrielStealth" }) do
        local api = g[tag] or rawget(_G, tag)
        if type(api) == "table" and type(api.destroy) == "function" then
            pcall(api.destroy)
        end
    end
end
task.wait(0.3)
"""

FOOTER = """
-- ================= 结果汇总: 明确提示成功 / 失败 =================

local function __has(tag)
    local g = __upG()
    local api = g[tag] or rawget(_G, tag)
    return type(api) == "table"
end

local function __desc(ok, err, tag)
    if not ok then return "错误: " .. tostring(err) end
    if not __has(tag) then return "未产出 " .. tag end
    return "OK"
end

local __s1 = __desc(__ok1, __err1, "StOrielStealth")
local __s2 = __desc(__ok2, __err2, "StOrielHub")
local __s3 = __desc(__ok3, __err3, "StOrielProbe")
local __all = (__s1 == "OK") and (__s2 == "OK") and (__s3 == "OK")

_G.StOrielAllInOne = {
    ok = __all,
    stealth = __s1, hub = __s2, probe = __s3,
}

if __all then
    print("[AllInOne] 脚本加载成功 | Stealth=" .. __s1 .. " | Hub=" .. __s2 .. " | Probe=" .. __s3)
else
    warn("[AllInOne] 脚本加载失败 | Stealth=" .. __s1 .. " | Hub=" .. __s2 .. " | Probe=" .. __s3)
end
"""


def read_text(path):
    with open(path, "r", encoding="utf-8") as f:
        return f.read().replace("\r\n", "\n").rstrip("\n")


def build():
    pieces = [HEADER, PRELUDE]
    for idx, (fname, tag) in enumerate(PARTS, 1):
        path = os.path.join(SRC_DIR, fname)
        if not os.path.isfile(path):
            raise SystemExit("missing source: " + path)
        src = read_text(path)
        pieces.append("\n-- ======================= part %d/%d: %s (%s) =======================\n"
                      % (idx, len(PARTS), fname, tag))
        if idx > 1:
            pieces.append("task.wait(0.25)\n")
        pieces.append("local __ok%d, __err%d = pcall(function()\n" % (idx, idx))
        pieces.append(src)
        pieces.append("\nend)\n")
    pieces.append(FOOTER)

    text = "".join(pieces)
    os.makedirs(os.path.dirname(OUT_PATH), exist_ok=True)
    with open(OUT_PATH, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    print("built %s (%d lines, %d bytes)" % (
        os.path.relpath(OUT_PATH, ROOT), text.count("\n"), len(text.encode("utf-8"))))


if __name__ == "__main__":
    build()
