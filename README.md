# PocketLink

**把你的安卓手机，变成 AI 的工位机。**

PocketLink 是一个面向普通用户的 KernelSU / Magisk / APatch 模块：一包刷入，自动装好三件套，让你的 AI 助手（Muse、Claude Code、Codex 等）能通过 Tailscale 私有网络远程操作这台手机——读屏、点击、输入、开应用、跑命令、盯消息，不占主屏的 VPN 槽位，不用公网 IP，不用端口转发。

超轻联网版仅约 30KB，组件全部从官方 GitHub Release 下载并校验 SHA-256，已有组件自动跳过。

## 它能干什么

- **远程操控**：AI 通过 SSH 开应用、跑系统命令，通过 droid-mcp 无障碍桥读屏、找控件、点击、输入
- **不占 VPN**：Tailscale 以 Root 守护进程运行，与你手机上的代理 VPN 共存
- **断线自愈**：真数据面探活（不只看控制面在线），通道僵死约 60 秒自动重启恢复
- **一键重连**：WebUI 状态面板 + 一键重连，物理 IP、节点状态、守护进程一目了然
- **安全收紧**：一键关闭 SSH 密码认证（语法校验 + 失败回滚），只留公钥登录
- **开机自启**：重启后自动拉起 sshd 与守护进程，无人值守

## 三件套（官方来源，刷入后 WebUI 一键下载）

| 组件 | 版本 | 作用 |
|---|---|---|
| Magisk-Tailscaled | v2.0.0.1 | 私有组网，不占 VPN 槽位 |
| Termux | v0.118.3 arm64 | sshd 远程终端（8022） |
| droid-mcp | v0.23.0 arm64 | 无障碍 MCP 桥（8080，Bearer 令牌） |

## 安装

1. 手机已 Root（KernelSU / Magisk / APatch），arm64
2. 下载 Release 里的 zip，在管理器里刷入
3. 重启后打开模块 WebUI，点一键补装三件套（需能访问 GitHub，建议先开代理）
4. 按 WebUI 引导：登录 Tailscale、设置 SSH 公钥、开启 droid-mcp 无障碍并复制令牌
5. 把 WebUI 显示的 Tailscale 地址和令牌给你的 AI，即可开始远程操控

## 使用建议（真机实测）

- 打开/切换应用走 SSH monkey，不受后台启动限制
- 读屏、点击、输入走 droid-mcp；微信等自绘界面无障碍树为空时，改截图 + 坐标
- droid-mcp 默认监听 *:8080，靠 Bearer 令牌鉴权，请配合 Tailscale ACL 并定期轮换令牌
- SSH 建议尽快用 WebUI 一键关闭密码认证，只留公钥

## 自测

```sh
su -c 'sh /data/adb/modules/pocketlink/tools/selftest.sh'
```

## 免责声明

本模块需要 Root 权限。远程操控、自动化操作第三方应用可能违反其服务条款，风险自担。请勿用于批量骚扰、刷量等滥用行为。支付和不可撤销操作请始终由机主本人确认。

## License

MIT
