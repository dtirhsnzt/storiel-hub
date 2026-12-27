#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""license_admin.py · xloy 卡密管理 CLI (只依赖 Python 标准库)

用法:
    export XLOY_API="https://xloy-license.你的子域.workers.dev"
    export XLOY_ADMIN_SECRET="部署时设的 ADMIN_SECRET"

    python3 tools/license_admin.py genkey --days 30 --count 1
    python3 tools/license_admin.py genkey --days 0 --count 5 --plan vip   # 0=永久
    python3 tools/license_admin.py info XLOY-XXXX-XXXX-XXXX-XXXX-XXXX
    python3 tools/license_admin.py revoke XLOY-...
    python3 tools/license_admin.py revoke XLOY-... --unban
    python3 tools/license_admin.py reset-hwid XLOY-...
    python3 tools/license_admin.py list
    python3 tools/license_admin.py delete XLOY-...
"""

import argparse
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request


def call(api, secret, path, params=None):
    url = api.rstrip("/") + path
    data = None
    if params is not None:
        url += "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, data=data, method="POST" if params is not None else "GET")
    req.add_header("x-admin-secret", secret)
    req.add_header("content-type", "application/json")
    if params is not None:
        req.data = json.dumps(params).encode("utf-8")
    try:
        with urllib.request.urlopen(req, timeout=20) as res:
            raw = res.read().decode("utf-8", "replace")
            status = res.status
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", "replace")
        status = e.code
    except Exception as e:
        raise SystemExit("请求失败: %s" % e)
    try:
        data = json.loads(raw)
    except Exception:
        data = {"ok": False, "error": raw[:300], "status": status}
    return status, data


def main():
    ap = argparse.ArgumentParser(description="xloy 卡密管理")
    ap.add_argument("--api", default=os.environ.get("XLOY_API", ""), help="Worker 地址，或设 XLOY_API")
    ap.add_argument("--secret", default=os.environ.get("XLOY_ADMIN_SECRET", ""), help="ADMIN_SECRET，或设 XLOY_ADMIN_SECRET")
    sub = ap.add_subparsers(dest="cmd", required=True)

    g = sub.add_parser("genkey", help="生成卡密")
    g.add_argument("--days", type=int, default=30, help="有效天数，0=永久 (默认 30)")
    g.add_argument("--count", type=int, default=1, help="生成数量 1~50")
    g.add_argument("--plan", default="pro", help="套餐标签")

    r = sub.add_parser("revoke", help="封禁/解封卡密")
    r.add_argument("key")
    r.add_argument("--unban", action="store_true", help="解除封禁")

    h = sub.add_parser("reset-hwid", help="重置设备绑定")
    h.add_argument("key")

    i = sub.add_parser("info", help="查卡密")
    i.add_argument("key")

    sub.add_parser("list", help="列出全部卡密")

    d = sub.add_parser("delete", help="删除卡密")
    d.add_argument("key")

    args = ap.parse_args()
    if not args.api:
        raise SystemExit("缺少 --api 或环境变量 XLOY_API")
    if not args.secret:
        raise SystemExit("缺少 --secret 或环境变量 XLOY_ADMIN_SECRET")

    if args.cmd == "genkey":
        status, data = call(args.api, args.secret, "/admin/genkey", {"days": args.days, "count": args.count, "plan": args.plan})
        print(json.dumps(data, ensure_ascii=False, indent=2))
        if data.get("ok"):
            print("\n卡密列表:")
            for item in data.get("keys", []):
                print("  " + item["key"])
    elif args.cmd == "revoke":
        status, data = call(args.api, args.secret, "/admin/revoke", {"key": args.key, "ban": (not args.unban)})
        print(json.dumps(data, ensure_ascii=False, indent=2))
    elif args.cmd == "reset-hwid":
        status, data = call(args.api, args.secret, "/admin/reset-hwid", {"key": args.key})
        print(json.dumps(data, ensure_ascii=False, indent=2))
    elif args.cmd == "info":
        status, data = call(args.api, args.secret, "/admin/info", {"key": args.key})
        print(json.dumps(data, ensure_ascii=False, indent=2))
    elif args.cmd == "list":
        status, data = call(args.api, args.secret, "/admin/list")
        print(json.dumps(data, ensure_ascii=False, indent=2))
    elif args.cmd == "delete":
        status, data = call(args.api, args.secret, "/admin/delete", {"key": args.key})
        print(json.dumps(data, ensure_ascii=False, indent=2))
    if status >= 400 or not data.get("ok"):
        sys.exit(1)


if __name__ == "__main__":
    main()
