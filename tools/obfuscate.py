#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""obfuscate.py · xloy 内置基础混淆打包器 (无第三方依赖)

用法:
    python3 tools/obfuscate.py in.lua out.lua [--seed 12345]

输出为一个 Lua 自解码外壳: 源码 UTF-8 -> 随机 XOR -> base64 -> 解码后 loadstring() 执行。
作用是防止直接打开文件读到明文/顺手复制; 想上强混淆可在 build_secure.py 里设置
环境变量 XLOY_OBFUSCATOR_CMD (格式见 README_SECURE.md), 本文件保留作离线兜底。
"""

import argparse
import base64
import os
import random
import sys


def _rng_names(rng):
    first = "abcdefghijklmnopqrstuvwxyz"
    chars = first + "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
    used = set()

    def name():
        while True:
            n = rng.choice(first) + "".join(rng.choice(chars) for _ in range(rng.randint(6, 10)))
            if n not in used:
                used.add(n)
                return n

    return name


def protect(source: str, seed=None) -> str:
    """把 Lua 源码打包成自解码外壳。seed=None 时每次随机密钥/随机变量名。"""
    rng = random.Random(seed) if seed is not None else random.SystemRandom()
    raw = source.encode("utf-8")
    keylen = rng.randint(24, 40)
    key = [rng.randint(1, 255) for _ in range(keylen)]
    xored = bytes(b ^ key[i % keylen] for i, b in enumerate(raw))
    b64 = base64.b64encode(xored).decode("ascii")

    nm = _rng_names(rng)
    C, K, F, B, X = nm(), nm(), nm(), nm(), nm()
    a, b, r, p = nm(), nm(), nm(), nm()
    x, y = nm(), nm()
    M, A, O, V, N, i, d = nm(), nm(), nm(), nm(), nm(), nm(), nm()
    S, FN, byte, ki = nm(), nm(), nm(), nm()

    lines = [
        "-- xloy protected chunk (do not edit)",
        "local %s = [==[%s]==]" % (C, b64),
        "local %s = {%s}" % (K, ",".join(str(n) for n in key)),
        "local %s = loadstring or load" % F,
        "local %s = bit32 and bit32.bxor" % B,
        "local function %s(%s, %s)" % (X, a, b),
        "  if %s then return %s(%s, %s) end" % (B, B, a, b),
        "  local %s, %s = 0, 1" % (r, p),
        "  while %s > 0 or %s > 0 do" % (a, b),
        "    local %s, %s = %s %% 2, %s %% 2" % (x, y, a, b),
        "    if %s ~= %s then %s = %s + %s end" % (x, y, r, r, p),
        "    %s = (%s - %s) / 2" % (a, a, x),
        "    %s = (%s - %s) / 2" % (b, b, y),
        "    %s = %s * 2" % (p, p),
        "  end",
        "  return %s" % r,
        "end",
        "local %s = {}" % M,
        'local %s = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"' % A,
        "for %s = 1, 64 do %s[%s:sub(%s, %s)] = %s - 1 end" % (i, M, A, i, i, i),
        "local %s, %s, %s = {}, 0, 0" % (O, V, N),
        "for %s = 1, #%s do" % (i, C),
        "  local %s = %s[%s:sub(%s, %s)]" % (d, M, C, i, i),
        "  if %s then" % d,
        "    %s = %s * 64 + %s" % (V, V, d),
        "    %s = %s + 6" % (N, N),
        "    if %s >= 8 then" % N,
        "      %s = %s - 8" % (N, N),
        "      local %s = 2 ^ %s" % (p, N),
        "      local %s = math.floor(%s / %s) %% 256" % (byte, V, p),
        "      %s = %s %% %s" % (V, V, p),
        "      local %s = (#%s %% #%s) + 1" % (ki, O, K),
        "      %s[#%s + 1] = string.char(%s(%s, %s[%s]))" % (O, O, X, byte, K, ki),
        "    end",
        "  end",
        "end",
        "local %s = table.concat(%s)" % (S, O),
        'local %s = %s(%s, "=xloy")' % (FN, F, S),
        'if not %s then error("xloy: chunk corrupted") end' % FN,
        "return %s()" % FN,
    ]
    return "\n".join(lines) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--seed", type=int, default=None)
    args = ap.parse_args()
    with open(args.src, "r", encoding="utf-8") as f:
        src = f.read()
    out = protect(src, args.seed)
    os.makedirs(os.path.dirname(os.path.abspath(args.dst)), exist_ok=True)
    with open(args.dst, "w", encoding="utf-8", newline="\n") as f:
        f.write(out)
    print("obfuscated %s -> %s (%d -> %d bytes)" % (args.src, args.dst, len(src.encode("utf-8")), len(out.encode("utf-8"))))


if __name__ == "__main__":
    sys.exit(main())
