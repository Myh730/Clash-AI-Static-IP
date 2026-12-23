# Clash 扩展脚本说明

`scripts/clash-script-template.js` 是 Clash Verge Rev 的全局扩展脚本模板，来源于 [LoveAsuna07/Claude-](https://github.com/LoveAsuna07/Claude-)（MIT 许可）。本版本修正了原模板的一处兼容性问题，并把分流范围改成可配置。

## 工作原理

- **静态出口链**：本机 → 机场的近邻节点（前置）→ 静态代理 → 目标网站。Clash 通过 `dialer-proxy` 实现这种两跳连接。
- **静态出口组**：由所有静态链路组成，用自动测速选择可用的一条。组内没有 DIRECT，也没有普通节点。静态代理不可用时连接直接失败，不会退回到本地直连。
- **普通组**：其他国外网站使用机场节点单跳连接，不经过静态代理。
- **UDP 拒绝**：静态域名的 UDP 流量（包括 QUIC）一律拒绝，避免绕开代理。
- **DNS**：静态域名通过静态出口做加密解析；国内域名用国内加密解析并直连；不读取系统 hosts，这样 hosts 黑洞在 Clash 开着时不会影响访问，Clash 关闭时才起作用。

## 需要填写的部分

只有脚本顶部的两个区块需要修改。

| 项目 | 说明 |
|---|---|
| `staticProxy` | 静态代理的协议、IP、端口、账号、密码。协议支持 `socks5` 和 `http`。 |
| `staticDomains` | 走静态出口的域名，默认只有 Claude 和它的登录鉴权链路。 |
| `extraStaticDomains` | 需要加入其他 AI 服务时，在这里追加 `optionalStaticDomains` 中的域名。 |
| `nearRelayPattern` | 前置节点的筛选条件，默认日本和新加坡。 |

## 加入其他 AI 服务之前要说明的影响

`optionalStaticDomains` 提供四组可选域名：OpenAI、Google AI、Cursor、xAI。加入之前向使用者说明：

- 这些服务的全部流量都会经过静态 IP，受静态代理的速度和稳定性影响。
- 静态代理不可用时，这些服务会同时无法访问。
- 静态 IP 如果被服务方判定为机房 IP，风控可能比住宅 IP 严格。

以下类型的域名影响面大，加入之前必须单独说明并取得明确同意：

| 域名类型 | 例子 | 代价 |
|---|---|---|
| 通用登录 | `accounts.google.com`、`oauth2.googleapis.com` | 所有网站用该账号登录都会经过静态 IP，可能触发额外的安全验证 |
| 通用下载 | `storage.googleapis.com` | 放在该域名上的所有下载都被限制到静态代理的速度 |

没有列在 `optionalStaticDomains` 里的域名，先确认它确实由目标服务使用，再决定是否加入。无法确认时标注"待核"。

## 与原模板的差异

| 项目 | 原模板 | 本版本 | 原因 |
|---|---|---|---|
| `proxy-server-nameserver` | 设置为公共 DNS | 不设置 | 设置后，节点域名只由它解析，机场用私有 DNS 解析节点域名的配置会失效，结果是全部节点不可用 |
| 默认分流范围 | Claude、OpenAI、Gemini、Cursor、Grok 全部走静态出口 | 默认只有 Claude，其余可选 | 静态代理质量不佳时，所有服务会同时受影响；范围应由使用者决定 |
| 前置节点范围 | 日本、香港、台湾、新加坡、韩国 | 日本、新加坡 | 减少对静态代理的并发探测压力 |
| 静态组测速 | 间隔 180 秒 | 间隔 600 秒，仅在使用时探测 | 同上 |

## 加载前校验

`scripts/check-routing.js` 用当前订阅的节点名执行脚本的 `main` 函数，不接触 Clash 进程，也不输出凭据。它检查：

- 静态出口组不含 DIRECT 或普通节点，每条链路都设置了前置节点。
- 静态域名的 UDP 被拒绝，DNS 经静态出口解析。
- `use-hosts`、`use-system-hosts` 为 `false`，没有设置 `proxy-server-nameserver`。
- 兜底规则不指向 DIRECT。
- `--expect` 中列出的每个域名，首个命中的规则是否指向预期的出口。

`--expect` 的取值：

| 取值 | 含义 |
|---|---|
| `static` | 由扩展脚本指向静态出口组 |
| `normal` | 由扩展脚本指向普通组 |
| `reject` | 被扩展脚本拒绝 |
| `subscription` | 扩展脚本不决定，交给订阅自带的规则 |

脚本默认自动读取 Clash 当前使用的订阅。找不到时，`subscription` 会显示为 `normal`，这时需要用 `--profile` 指定订阅文件。

## 加载与确认

1. 校验通过后，把填好的脚本内容写入 `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\profiles\Script.js`。
2. 请使用者在 Clash Verge 的订阅页面对当前订阅点「重新加载」。
3. 使用者回复确认后，运行 `node scripts/check-routing.js`，确认已加载的脚本仍然通过全部检查。
4. 不要用重启 Clash 的方式加载配置。
