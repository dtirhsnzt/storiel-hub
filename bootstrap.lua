-- StOriel 一行启动模板
-- 把 <USER>/<REPO> 换成 GitHub 用户名 / 仓库名（公开库）
-- 先登录游戏、进入圣奥里，再在执行器里执行本文件
getgenv().StOrielLoaderCfg = { github = "<USER>/<REPO>" }
loadstring(game:HttpGet("https://raw.githubusercontent.com/<USER>/<REPO>/main/loader/StOriel_Loader.lua"))()
