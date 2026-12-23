# Clash-AI-Static-IP

[![Offline checks](https://github.com/Myh730/Clash-AI-Static-IP/actions/workflows/test.yml/badge.svg)](https://github.com/Myh730/Clash-AI-Static-IP/actions/workflows/test.yml)
[![MIT](https://img.shields.io/badge/license-MIT-246b50)](LICENSE)

**AI 静态 IP 出口与防直连工具箱**

在 Windows 上通过 Clash Verge Rev 为 Claude 配置固定出口，也可按需加入 ChatGPT、Gemini 等服务。即使切换前置节点，最后一跳仍使用你指定的静态代理。

[中文操作手册](docs/静态IP出口操作手册.md) · [分流规则](references/clash-script.md) · [验收清单](references/verification.md) · [故障排查](references/troubleshooting.md) · [回滚](references/backup-and-rollback.md)

```text
Claude 请求  ──→  Clash  ──→  前置节点 A 或 B  ──→  同一静态代理  ──→  目标服务
YouTube 请求 ──→  Clash  ──→  普通节点        ──────────────────→  目标服务
其他请求     ──→  Clash  ──→  订阅规则或普通组
```

可以分别检查三个问题。

| 要确认什么 | 怎么看 |
| --- | --- |
| 配置写对了吗？ | 加载前离线检查域名、规则顺序、UDP、DNS 和静态组成员。静态组里不能有直连或普通节点。 |
| 请求真的走了指定 IP 吗？ | 通过 Clash 发 10 次请求，和预期 IP 比对，再用普通线路做 3 次对照。默认隐藏 IP。 |
| 应用更新后，防火墙还管用吗？ | 检查程序路径、当前 Claude Desktop 主程序、hosts 和浏览器策略注册表值。发现过期路径时返回失败。 |

## 先试一下

只需 Git 和 Node.js 22 或 24。测试使用虚构的节点和保留地址，下载代码后可以断网运行。无需购买代理、安装依赖或以管理员身份运行。

```powershell
git clone https://github.com/Myh730/Clash-AI-Static-IP.git
cd Clash-AI-Static-IP
node --test
```

Windows 会额外执行 PowerShell 语法检查和模拟出口测试。其他系统只运行分流测试。离线测试通过后，还要验证你自己的线路。

## 在 Windows 上使用

需要 Clash Verge Rev（mihomo 内核）、包含可用节点的订阅、独立的 SOCKS5 或 HTTP 静态代理、Windows PowerShell 5.1 和 `curl.exe`。本项目不提供代理服务。

1. 运行只读检查，核对端口、规则模式、TUN 和系统代理。按[手册第 2 步](docs/静态IP出口操作手册.md)备份原配置。
2. 把[模板](scripts/clash-script-template.js)复制到仓库外，填入静态代理信息。默认包含 Claude 和部分共享登录域名。OpenAI、Google AI、Cursor、xAI 可按需添加。
3. 校验通过后，将副本加载到 Clash 全局扩展脚本并重新加载订阅。在验收前，不要关闭原有网络保护。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/preflight.ps1

# 假设已把模板副本保存在用户目录并在本地填好
node scripts/check-routing.js --script "$HOME\Script.js" --expect "claude.ai=static,api.anthropic.com=static,www.youtube.com=normal"

# 重新加载后，将示例地址替换成服务商提供的预期出口 IP
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/proxy-qualify.ps1 -ExpectedIp 192.0.2.30
```

混合端口默认为 `7897`，可以用 `-ProxyPort` 指定其他端口。线路测试返回 `0` 表示通过，`2` 表示警告，`1` 表示失败。[查看判定标准](references/proxy-qualification.md)。能收到 HTTP 响应与能够登录服务是两项独立的检查。

### 作为 Agent Skill 使用

将仓库放到助手的技能目录，文件夹名使用小写的 `clash-ai-static-ip`，与 [SKILL.md](SKILL.md) 中的名称保持一致。以 Claude Code 为例。

```powershell
git clone https://github.com/Myh730/Clash-AI-Static-IP.git "$HOME/.claude/skills/clash-ai-static-ip"
```

安装后可以这样开始。

> 请用 clash-ai-static-ip 检查当前配置。先报告分流、出口和防火墙状态，等我确认后再修改系统设置。

## 使用边界

- **保护凭据。** 请勿在仓库内填写真实凭据，也不要提交订阅、运行时 YAML、日志或备份。分流检查会执行指定的 JavaScript，只使用自己审核过的文件。
- **留意分流范围。** 模板优先处理 YouTube、静态域名和相关 DNS，并调整部分订阅兜底规则。共享登录域名可能影响其他应用。未匹配到附近节点时，会从其他有效节点中选前置，静态代理保持不变。
- **防直连是可选步骤。** 安装脚本需要管理员权限，会重建同组规则、修改 hosts 和系统范围的浏览器策略。卸载会删除这些策略值。若已有组织策略，先咨询管理员。应用升级、域名变化都可能影响覆盖范围。可选直连探针在拦截失效时可能暴露本机 IP。
- 固定出口不能保证登录成功或账号状态。请遵守当地法律、网络管理要求和目标服务的使用条款。

## 贡献和许可

反馈问题时请附上系统、Clash 版本、复现步骤和脱敏后的检查结果。提交修改前运行 `node --test`。

由 [Myh730](https://github.com/Myh730) 维护，采用 [MIT 许可](LICENSE)。防直连脚本和 Clash 模板基于 [Asuna 的项目](https://github.com/LoveAsuna07/Claude-)。感谢原作者，详见[来源与修改记录](scripts/killswitch/UPSTREAM.md)。
