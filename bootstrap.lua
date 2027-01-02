-- StOriel 一行启动模板
-- 已填好本仓库; 换仓库时把 github 改成 "用户名/仓库名"（公开库）
-- 先登录游戏、进入圣奥里，再在执行器里执行本文件
getgenv().StOrielLoaderCfg = { github = "dtirhsnzt/storiel-hub" }
loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/loader/StOriel_Loader.lua"))()
