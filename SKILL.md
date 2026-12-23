---
name: clash-ai-static-ip
description: 在 Windows + Clash Verge Rev 上为 Claude（可选其他 AI 服务）配置固定静态出口 IP，并安装防直连开关（Kill Switch）时使用。覆盖只读环境检查、备份、静态代理体检、Clash 扩展脚本、Windows 防火墙 / hosts / WebRTC 防泄露、Claude Code 代理、验收、分流范围变更与回滚、故障排查。触发场景：静态 IP、静态出口、出口 IP 不固定、防直连、Kill Switch、WebRTC 或 DNS 泄露、Clash Verge 配置、Claude 连接失败或反复重连。
---

# AI 静态 IP 出口与防直连工具箱（Windows + Clash Verge Rev）

## 目标

为选定域名配置固定出口，用实测核对 IP。Windows 防直连为可选项，需单独确认。此项只覆盖列出的程序、IP 段和域名，应用升级后需重新检查。

## 适用范围

以下组合经过实机验证：Windows、Clash Verge Rev（mihomo 内核）、机场订阅、Windows PowerShell 5.1。其他系统或代理客户端未经本流程验证，遇到时明确告知使用者"未验证"，不要凭推测操作。

## 必须遵守的规则

1. **先检查，后改动。** 任何改动之前先运行只读体检，把体检结果与方案假设不一致的地方列给使用者，等确认后再继续。
2. **先备份。** 修改任何文件之前，复制到带时间戳的备份目录，并记录还原方法。
3. **不暴露代理凭据。** 不打印扩展脚本的内容，不把静态代理的账号、密码写进对话总结、日志或备忘。由使用者自己填写凭据；凭据一旦出现在对话记录中，提醒使用者到服务商后台更换。本版自检不输出设置文件。原始连接日志、命令历史和节点名称仍可能含有敏感信息。
4. **不重启 Clash，不切换节点，不关闭 TUN。** 这些操作会切断当前会话的网络。需要重新加载配置时，请使用者在 Clash 界面对订阅点「重新加载」，等使用者回复确认后再验收。
5. **静态出口不允许降级。** 静态出口组里不能有 DIRECT 或普通节点；静态域名的 UDP 必须拒绝；不设置 `proxy-server-nameserver`。
6. **扩大范围前先讲代价。** 把任何域名加入静态出口之前，先说明影响并取得使用者的明确同意。通用登录域名（如 `accounts.google.com`）和通用下载域名（如 `storage.googleapis.com`）影响面大，必须先讲清代价再动手，不要先改后说。使用者改变主意时原样还原。
7. **提权操作要留日志。** 需要管理员权限的脚本一律通过 `scripts/run-elevated.ps1` 运行。

## 流程

按顺序执行。每一步的细节见对应的参考文件。脚本路径相对于本技能目录。

### 第 1 步：只读体检

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/preflight.ps1
```

按 `references/preflight.md` 解读结果，列出"方案假设 / 本机实际"对照表和需要使用者决定的事项，等使用者确认。

### 第 2 步：备份

按 `references/backup-and-rollback.md` 备份扩展脚本、Clash 配置、`~/.claude/settings.json`、hosts，以及代理相关环境变量的原值。

### 第 3 步：配置 Clash 扩展脚本

1. 把 `scripts/clash-script-template.js` 复制到仓库外，只运行可信脚本，由使用者填写顶部的 `staticProxy`。
2. 与使用者确认哪些服务走静态出口（默认只有 Claude），按需填写 `extraStaticDomains`。
3. 加载前先做干跑校验：

```
node scripts/check-routing.js --script <填好的脚本路径> --expect "claude.ai=static,api.anthropic.com=static,www.youtube.com=normal"
```

4. 校验通过后，把内容写入 Clash Verge 的全局扩展脚本（`%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\profiles\Script.js`），请使用者在界面重新加载订阅。
5. 使用者确认已重载后，不带参数再运行一次 `node scripts/check-routing.js`，确认已加载的脚本与预期一致。

细节和与原模板的差异见 `references/clash-script.md`。

### 第 4 步：静态代理体检

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/proxy-qualify.ps1 -ExpectedIp 192.0.2.30
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/chain-health.ps1
```

把示例地址换成用户确认的实际出口。未提供预期地址时不要声称匹配指定 IP。WARN 或 FAIL 时按 `references/proxy-qualification.md` 分析。不要在本机直接连接 443 端口的代理做测试，开着 sniffer 时结果无效。

### 第 5 步：安装 Windows 防直连

先确认使用者是否要安装。说明本机的同组防火墙规则会被重建，hosts 和浏览器策略会被修改，卸载会删除相关策略值。已有策略须事先备份。拒绝安装则跳过本步。再确认是否需要严格模式（`-LockEdge`、`-LockChrome`、`-LockDevTools`），默认使用普通模式。然后：

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/run-elevated.ps1 -Script scripts/killswitch/enable-claude-killswitch.ps1
```

运行时会弹出管理员授权窗口，需要使用者点击允许。完成后查看日志末尾是否出现 `script finished normally`，再运行自检：

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/killswitch/verify-claude-killswitch.ps1
```

默认自检不发起直连。只有使用者明确接受拦截失效时可能暴露本机 IP 的风险，才考虑 `-ProbeDirect`。三个脚本的来源和许可见 `scripts/killswitch/UPSTREAM.md`。

### 第 6 步：配置命令行工具代理

把 `HTTP_PROXY`、`HTTPS_PROXY`、`NO_PROXY` 合并进 `~/.claude/settings.json` 的 `env`，保留原有字段。同时确认用户级环境变量里的代理端口有程序在监听（体检第 3 节）。具体以工具对代理变量的支持情况为准。

### 第 7 步：验收

按 `references/verification.md` 逐项核对，区分已通过、未通过、跳过和尚未验证的项目，不把分流成功当作账号可用的证明。需要使用者在浏览器完成的项目，明确告知操作步骤和预期结果。

### 第 8 步：交付说明

向使用者报告：做了哪些改动、备份位置、还原方法、未通过的项、需要使用者后续做的事（如 Claude Desktop 升级后重新运行启用脚本、在浏览器重新加载策略）。

## 后续变更

- **调整分流范围**（让某个服务走或不走静态出口）、**还原或卸载**：按 `references/backup-and-rollback.md` 执行。
- **出现连接失败、反复重连等问题**：查 `references/troubleshooting.md` 的对照表。

## 脚本一览

| 脚本 | 作用 | 是否改动系统 |
|---|---|---|
| `scripts/preflight.ps1` | 只读体检 | 否 |
| `scripts/check-routing.js` | 分流干跑校验 | 否 |
| `scripts/proxy-qualify.ps1` | 静态代理体检（经 Clash 发真实请求） | 否 |
| `scripts/chain-health.ps1` | 读取各条静态链路的健康检查结果 | 否 |
| `scripts/watch-routing.ps1` | 观察域名实际走的出口 | 否 |
| `scripts/run-elevated.ps1` | 提权运行脚本并保留日志 | 否（由被运行的脚本决定） |
| `scripts/killswitch/enable-claude-killswitch.ps1` | 防火墙、hosts、浏览器策略 | 是，需管理员权限 |
| `scripts/killswitch/verify-claude-killswitch.ps1` | 防直连自检 | 否 |
| `scripts/killswitch/disable-claude-killswitch.ps1` | 还原 | 是，需管理员权限 |
| `scripts/clash-script-template.js` | Clash 扩展脚本模板 | 否（由使用者加载） |
