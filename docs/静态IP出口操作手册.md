# 让 AI 服务走固定静态 IP：操作手册

> **读者**：AI 助手，以及照着做的使用者。
> **用途**：一个没有任何对话背景的 AI 助手读完本手册，就能在符合条件的电脑上完成配置、验收和后续更换。
> **项目**：[Myh730/Clash-AI-Static-IP](https://github.com/Myh730/Clash-AI-Static-IP) · [验收清单](../references/verification.md) · [故障排查](../references/troubleshooting.md)
>
> 在仓库根目录运行命令。初次试用先执行 `node --test`，无需真实凭据。仓库内只保留空白模板，已填好的脚本必须另存到仓库外。

---

## 0. 给 AI 助手的执行规则

动手之前先读完这七条。它们每一条都对应一次实际出过的问题。

1. **先检查，后改动。** 任何改动之前先做只读检查（第 1 步），把本机情况与方案要求不一致的地方列给使用者，等确认后再继续。
2. **改之前先备份。** 修改任何文件之前，先复制到带时间戳的备份目录，并记下还原方法。
3. **不泄露代理凭据。** 静态代理的账号和密码只能写进 Clash 扩展脚本。不要在回复、日志、备忘里复述，不要打印扩展脚本的内容。如果使用者把账号密码发在了对话里，完工后提醒他：这些信息已经留在对话记录中，可以按需更换。
4. **不重启 Clash，不切换节点，不关闭 TUN。** 这些操作会切断当前会话的网络。需要让新配置生效时，请使用者在 Clash 界面对订阅点「重新加载」，等他回复确认后再验收。
5. **静态出口不设退路。** 静态出口组里不能有直连，也不能有普通节点。静态代理不可用时，连接应当直接失败，而不是改用本机网络连出去。
6. **扩大范围之前先讲代价。** 把任何域名加入静态出口之前，先说明影响，取得使用者的明确同意后再改。不要先改后说。
7. **需要管理员权限的操作要留日志。** 提权运行的脚本会弹出一个窗口，出错时窗口会立即关闭。必须用带日志的方式运行，否则查不到出错原因。

---

## 1. 适用范围与工作原理

### 1.1 适用的环境

以下组合经过实机验证：

| 项目 | 要求 |
|---|---|
| 操作系统 | Windows |
| 代理客户端 | Clash Verge Rev（mihomo 内核），已导入机场订阅 |
| 静态代理 | 一个独享的固定 IP 代理，协议为 socks5 或 http |
| 执行工具 | Windows PowerShell 5.1、Node.js |

其他操作系统和其他代理客户端（例如 macOS、FlClash）没有用本流程验证过。遇到时，要明确告诉使用者「未验证」，不要凭推测操作。

### 1.2 工作原理

整个方案由两部分组成。

**第一部分：让指定服务始终从静态 IP 出去。** 网络路径是：

```
本机 → 机场的近邻节点（前置） → 静态代理（固定 IP） → 目标网站
```

Clash 通过 `dialer-proxy` 设置实现这种两跳连接。指定的服务走这条路径，其他网站照常使用机场节点，不经过静态代理。

**第二部分：防止意外直连。** 用 Windows 防火墙规则、hosts 屏蔽和浏览器策略，在 Clash 退出或断开时尽量拦截已覆盖的程序和域名。这是可选保护。客户端更新、IP 段变化和浏览器策略未生效都可能留下缺口。

### 1.3 三个必须知道的限制

- **4 秒是本项目的经验警戒值。** 请求总耗时还包括 TLS 握手和服务端响应，不能直接视为代理建连时间。
- **sniffer 可能接管 443 端口的流量。** 启用 TUN 或流量嗅探时，本机直接测试可能失真，请通过 Clash 进行验收。
- **固定出口 IP 不能保证账号不受限制。** 账号是否受限由服务方判断。出口 IP 如果被认定为机房 IP，风控可能比家庭宽带 IP 严格。

---

## 2. 开工之前要向使用者确认的信息

开始之前，把下面的事项问清楚。信息不全时先问，不要猜。

| 需要确认的事项 | 说明 |
|---|---|
| 静态代理的连接信息 | 协议、IP、端口、账号、密码 |
| 哪些服务走静态出口 | 默认只有 Claude。其他 AI 服务是否加入，由使用者决定 |
| 静态链路用哪些地区的前置节点 | 默认日本、新加坡 |
| 是否安装防直连保护 | 推荐安装。需要管理员权限 |
| 是否启用严格模式 | 严格模式会把浏览器和开发者工具也限制为只能经代理访问，默认不启用 |
| 电脑上是否有其他代理客户端 | 有多个时，请使用者决定保留哪一个 |

把某个域名加入静态出口之前，先说明它会带来的影响：

| 域名类型 | 例子 | 代价 |
|---|---|---|
| 某个 AI 服务的域名 | `chatgpt.com`、`gemini.google.com` | 该服务的全部流量都受静态代理的速度和稳定性影响；静态代理不可用时，该服务同时无法访问 |
| 通用登录域名 | `accounts.google.com`、`oauth2.googleapis.com` | 所有网站用这个账号登录都会经过静态 IP，可能触发额外的安全验证 |
| 通用下载域名 | `storage.googleapis.com` | 放在这个域名上的所有下载都被限制到静态代理的速度 |

没有把握的域名，先确认它确实由目标服务使用，再决定是否加入；无法确认时标注「待核」。

---

## 3. 流程总览

| 步骤 | 做什么 | 是否改动电脑 | 是否需要使用者参与 |
|---|---|---|---|---|
| 1 | 只读检查 | 否 | 有不一致时需要确认 |
| 2 | 备份 | 只新增备份文件 | 否 |
| 3 | 编写 Clash 扩展脚本（先不加载） | 只写一个待用的文件 | 使用者确认分流范围 |
| 4 | 加载前校验 | 否 | 否 |
| 5 | 使用者重新加载 Clash | 是 | 使用者操作并回复确认 |
| 6 | 测试静态代理 | 否 | 否 |
| 7 | 安装 Windows 防直连保护 | 是，需要管理员权限 | 使用者点击授权窗口 |
| 8 | 设置命令行工具的代理 | 是 | 否 |
| 9 | 验收并交付说明 | 否 | 需要使用者在浏览器完成两项 |

首次配置按 1 到 9 的顺序做。之后每月更换代理 IP 时，只需要做第 5 节的短流程。

**关于配套技能包。** 本文的命令以技能包 `clash-ai-static-ip` 为准，命令里的 `scripts/` 指技能包目录下的 `scripts` 文件夹。没有技能包时，按每一步里「没有技能包时」的说明手工完成，所需的 Clash 脚本模板在附录 B。

---

## 4. 操作步骤

### 第 1 步：只读检查

**目的**：了解本机现状，找出与方案要求不一致的地方。这一步不改动任何设置。

**操作**：

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/preflight.ps1
```

**没有技能包时**，逐项检查下表的内容。

| 检查项 | 方案要求 | 不一致时怎么处理 |
|---|---|---|
| Clash Verge 是否在运行 | 能看到 Clash 界面进程和 mihomo 内核进程 | 请使用者先打开 Clash Verge |
| 运行模式 | 规则模式（rule） | 请使用者在界面上改为规则模式 |
| 混合端口 | 有端口号，并且内核正在监听 | 内核没有监听时，先排查 Clash 的状态 |
| TUN（虚拟网卡）模式 | 开启 | 请使用者在设置中开启 |
| 系统代理、系统代理守卫 | 开启 | 请使用者在设置中开启 |
| 界面上的 DNS 覆写 | 关闭 | 开启会覆盖扩展脚本里的 DNS 设置，请使用者关闭 |
| 现有扩展脚本 | 没有设置 `proxy-server-nameserver` | 设置了这一项会让使用私有 DNS 的机场节点全部失效，必须删除 |
| 其他代理客户端 | 没有其他客户端在运行 | 它可能在 Clash 关闭后接管系统代理，请使用者决定保留哪一个 |
| 代理环境变量 `HTTP_PROXY`、`HTTPS_PROXY` | 指向的端口上有程序在监听 | 指向的端口无人监听时，命令行工具会报连接被拒绝，按第 8 步处理 |
| 防直连规则是否过期 | 没有过期提示 | Claude 桌面版升级后，旧版本的防火墙规则会失效，需要重新运行启用脚本 |

**完成标准**：列出一张对照表，每一项写明方案要求什么、本机实际是什么、建议怎么处理。有不一致的地方，先向使用者说明并取得确认。

---

### 第 2 步：备份

**目的**：记录原有配置，明确撤销时需要恢复的内容。

**操作**：把下面的文件复制到一个带时间戳的目录。

| 文件 | 位置 |
|---|---|
| Clash 全局扩展脚本（如果已经有） | `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\profiles\Script.js` |
| Clash 界面设置 | 同一目录下的 `verge.yaml`、`config.yaml`、`profiles.yaml` |
| hosts 文件 | `%SystemRoot%\System32\drivers\etc\hosts` |
| Claude Code 设置 | `%USERPROFILE%\.claude\settings.json` |
| 代理环境变量的原值 | 用户级的 `HTTP_PROXY`、`HTTPS_PROXY`、`NO_PROXY`，把原值记在一个文本文件里 |

如果要安装防直连，先记录已有的同组防火墙规则和 Edge、Chrome 的 WebRTC、DoH 策略值。安装会重建同组规则，卸载会删除对应的策略值。受组织管理的电脑请先联系管理员。

以下命令仅备份文件。环境变量和已有规则、策略需单独记录：

```powershell
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$dst = "$env:USERPROFILE\clash-static-exit-backup\$stamp"
New-Item -ItemType Directory -Path $dst -Force | Out-Null
$base = "$env:APPDATA\io.github.clash-verge-rev.clash-verge-rev"
Copy-Item "$base\verge.yaml", "$base\config.yaml", "$base\profiles.yaml" $dst
if (Test-Path "$base\profiles\Script.js") { Copy-Item "$base\profiles\Script.js" $dst }
Copy-Item "$env:USERPROFILE\.claude\settings.json" $dst -ErrorAction SilentlyContinue
Copy-Item "$env:SystemRoot\System32\drivers\etc\hosts" $dst
Get-ChildItem $dst | Select-Object Name, Length
if (Test-Path "$dst\Script.js") { (Get-FileHash "$dst\Script.js" -Algorithm SHA256).Hash }
```

**完成标准**：

- 每个备份文件的大小都不为 0。
- 如有原始扩展脚本，记录其 SHA256 校验值，之后用它核对是否原样还原。
- 告知使用者：备份目录里有代理的账号密码，不要公开或上传。

---

### 第 3 步：编写 Clash 扩展脚本（先不加载）

**目的**：生成一份扩展脚本，用来规定哪些服务走静态出口。这一步只准备文件，不影响正在运行的 Clash。

**操作**：

1. 取得脚本模板。有技能包时，把 `scripts/clash-script-template.js` 复制到仓库外的 `$HOME\Script.js`；没有技能包时，使用附录 B 的模板。
2. 在模板顶部的「需要填写」部分，填入静态代理的协议、IP、端口、账号、密码。
3. 按使用者确认的分流范围，决定是否在「按需调整」部分追加其他 AI 服务的域名。
4. 模板里标注「以下通常不需要修改」的部分不要改动。

**注意**：模板里不要设置 `proxy-server-nameserver`。原版模板设置了这一项，结果机场的节点全部不可用。附录 B 的模板已经去掉了它，保持这个状态。

**完成标准**：脚本顶部的占位内容（`YOUR_` 开头的值）全部替换成了真实的连接信息。

---

### 第 4 步：加载前校验

**目的**：在脚本生效之前，确认分流结果符合预期。校验过程不接触 Clash 进程。

**操作**：

```
node --check "$HOME\Script.js"
node scripts/check-routing.js --script "$HOME\Script.js" --expect "claude.ai=static,api.anthropic.com=static,www.youtube.com=normal"
```

这两条命令假设副本位于用户目录。第二条会执行指定的 JavaScript，先审阅来源和代码。第一条命令检查语法。第二条命令用当前订阅的节点名单独运行一遍脚本，核对分流结果。它仅从常规分行 YAML 读取节点名和订阅规则，不模拟全部内核行为。若订阅自身设置了 `proxy-server-nameserver` 或有 DNS 覆写，另行核对实际配置。

`--expect` 里要同时写上两类域名：本次要走静态出口的域名，以及不应该受影响的域名。取值的含义：

| 取值 | 含义 |
|---|---|
| `static` | 走静态出口 |
| `normal` | 走普通机场节点 |
| `subscription` | 扩展脚本不决定，交给订阅自带的规则 |

**没有技能包时**，`check-routing.js` 不可用。逐项人工核对脚本内容：

- 静态出口组里只有静态链路，没有直连（`DIRECT`），也没有普通节点。
- 走静态出口的每个域名，都有对应的拒绝 UDP 的规则。
- DNS 设置里 `use-hosts` 和 `use-system-hosts` 都是 `false`，没有 `proxy-server-nameserver`。
- 兜底规则（`MATCH`）不指向 `DIRECT`。

**完成标准**：有技能包时，输出最后一行是 `ALL CHECKS PASSED`。没有技能包时，上面四项全部核对无误。

**不通过时**：修改脚本后重新校验。校验不通过的脚本不要加载。

---

### 第 5 步：使用者重新加载 Clash

**目的**：让新脚本生效。

**操作**：

1. 把校验通过的脚本内容写入 `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\profiles\Script.js`。
2. 请使用者在 Clash Verge 的订阅页面上，对当前使用的订阅点「重新加载」。
3. 等使用者回复确认。

**不要用重启 Clash 的方式加载配置。** 重启会断开当前会话的网络。

**确认已经加载**：使用者确认后，查看运行时配置文件 `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml` 的修改时间是否晚于写入脚本的时间。如果是更换代理，再分别统计新地址和旧地址在这个文件里出现的次数：

```powershell
$cfg = "$env:APPDATA\io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml"
(Select-String -Path $cfg -Pattern "<新地址>" -SimpleMatch).Count
(Select-String -Path $cfg -Pattern "<旧地址>" -SimpleMatch).Count
```

只输出次数，不要输出文件内容，因为文件里有代理的账号密码。新地址出现、旧地址为 0，才说明已经加载。

**完成标准**：有技能包时，不带参数再运行一次 `node scripts/check-routing.js`，输出最后一行是 `ALL CHECKS PASSED`。

---

### 第 6 步：测试静态代理

**目的**：确认静态代理足够稳定，并且出口 IP 就是使用者的静态 IP。

**操作**：

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/proxy-qualify.ps1 -ExpectedIp 192.0.2.30
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/chain-health.ps1
```

把示例地址 `192.0.2.30` 换成预期出口 IP，入口和出口可能不同。省略 `-ExpectedIp` 时不会核验具体地址。默认隐藏出口地址，本地核对时可加 `-ShowIp`，请勿公开输出或命令历史。

第一个脚本经 Clash 向 `https://claude.ai/cdn-cgi/trace` 发 10 次请求。这个地址会返回访问者的出口 IP。第二个脚本读取每条静态链路最近一次测速的结果。

**没有技能包时**，用 curl 发出同样的请求，重复 10 次，记录每次是否成功、耗时和出口 IP：

```
curl.exe -q -s --noproxy localhost -m 12 -w "\ntime=%{time_total}s\n" -x http://127.0.0.1:7897 https://claude.ai/cdn-cgi/trace
```

端口 `7897` 是 Clash 混合端口的默认值，以本机实际端口为准。返回内容里 `ip=` 后面是出口 IP，`loc=` 后面是出口所在的国家或地区。

**结果判读**：

| 结论 | 条件 | 处理 |
|---|---|---|
| 不通过 | 端口未监听、成功率低于 60% 或任一出口与指定 IP 不同 | 暂停使用，优先排查 |
| 警告 | 无失败条件，但成功率低于 90%、有成功请求耗时达到 4 秒、出口变化、对照失败或与对照共用出口 | 分别检查线路和规则后复测 |
| 通过 | 成功率不低于 90%，每次成功请求耗时均小于 4 秒，出口唯一且无上述问题 | 核对实际出口是否符合预期 |

**关于链路状态的说明**：自动测速的超时阈值是 6 秒。链路建立连接偏慢时，测速会显示不可用，但实际请求可以成功。遇到这种情况，以上面的请求测试结果为准。如果全部链路都不可用、实际请求也全部失败，说明静态代理本身不可用，可能已到期、被更换，或者账号密码有误。

**完成标准**：结论为「通过」，并且出口 IP 与使用者提供的静态代理 IP 一致。

**不通过时**：检查目标站是否支持 trace、前置节点、代理认证、出口配置及对照线路。详见[分级标准](../references/proxy-qualification.md)。

**可选**：取得使用者同意后，向第三方站点查询出口 IP 的运营商和网络编号，告知使用者它属于家庭宽带运营商，还是机房或带宽运营商。

---

### 第 7 步：安装 Windows 防直连保护

**目的**：Clash 退出或断开时，把目标服务拦在本机，防止它用使用者的本地网络连出去。

**前提**：仅在使用者明确选择安装且已备份原有策略后执行。跳过时不声称具有防直连保护。这一步需要技能包里的三个脚本（`scripts/killswitch/` 目录）。其中自检脚本已改写，详见[修改记录](../scripts/killswitch/UPSTREAM.md)。它们基于公开仓库 [LoveAsuna07/Claude-](https://github.com/LoveAsuna07/Claude-)，采用 MIT 许可。没有技能包时，先取得这三个脚本。

**操作**：先向使用者说明接下来会弹出管理员授权窗口，然后运行：

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/run-elevated.ps1 -Script scripts/killswitch/enable-claude-killswitch.ps1
```

默认是普通模式。使用者要求严格模式时，在末尾加上对应的参数：`-LockEdge`（浏览器 Edge）、`-LockChrome`（浏览器 Chrome）、`-LockDevTools`（开发者工具）。

**不要直接运行启用脚本。** 提权后的窗口会在脚本结束时立即关闭，出错时看不到原因。通过 `run-elevated.ps1` 运行，日志会保存到 `%USERPROFILE%\clash-static-exit-logs\`。

**完成标准**：

1. 日志的末尾出现 `script finished normally`。
2. 运行自检脚本，结果全部通过：

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/killswitch/verify-claude-killswitch.ps1
```

| 自检项目 | 通过标准 |
|---|---|
| 防火墙规则 | 全部处于启用状态，动作为阻止 |
| 可选直连测试 | 默认跳过。取得使用者明确同意后，才可追加 `-ProbeDirect`。拦截失败可能暴露本机 IP。系统错误码 10013 表示本地策略拒绝访问 |
| 经代理访问 `api.anthropic.com` | 收到 HTTP 响应。403、404 等无法证明能登录或对话 |

本版自检不打印 Claude Code 设置文件。注册表值存在与浏览器实际执行策略要分别验证。

**这一步安装了什么**：

| 内容 | 作用 |
|---|---|
| 防火墙规则组 `Claude-AntiDirect` | 禁止相关程序绕过代理直接连接 Anthropic |
| hosts 屏蔽记录 | Clash 关闭时，让相关域名无法解析 |
| 浏览器策略 | 关闭不经代理的网络连接方式（WebRTC）和浏览器自带的加密 DNS |

---

### 第 8 步：设置命令行工具的代理

**目的**：Claude Code 等命令行工具只读取环境变量里的代理设置，不读取 Windows 的系统代理。

**操作**：

1. 打开 `%USERPROFILE%\.claude\settings.json`，保留原有内容。
2. 在 `env` 一节里加入下面三项。端口以本机 Clash 的混合端口为准。

```json
{
  "env": {
    "HTTP_PROXY": "http://127.0.0.1:7897",
    "HTTPS_PROXY": "http://127.0.0.1:7897",
    "NO_PROXY": "localhost,127.0.0.1"
  }
}
```

上面只列出了 `env` 一节。文件里原有的其他内容都要保留；如果已经有 `env` 一节，就在其中加入这三项，不要另起一个 `env`。

3. 检查用户级环境变量 `HTTP_PROXY`、`HTTPS_PROXY` 指向的端口。如果那个端口上没有程序在监听，把它改成 Clash 的混合端口。修改之前记下原值。
4. 重启相关的命令行工具。

**完成标准**：命令行工具能正常联网，不再出现「连接被拒绝」（Windows 错误 10061）或 `Connection for host ... not found`。

---

### 第 9 步：验收并交付说明

**目的**：确认全部项目达标，并把结果交代清楚。

**验收清单**，全部通过才算完成：

| 序号 | 项目 | 通过标准 |
|---|---|---|
| 1 | 防直连自检 | 选择安装时检查第 7 步，把跳过的探测单独标出 |
| 2 | 防直连规则没有过期 | 只读检查中没有规则过期的提示 |
| 3 | 分流结果 | `node scripts/check-routing.js` 输出 `ALL CHECKS PASSED` |
| 4 | 静态代理质量 | 第 6 步的结论为「通过」 |
| 5 | 实际出口 | 走静态出口的域名，出口 IP 是使用者的静态 IP |
| 6 | 浏览器策略已生效 | 使用者在浏览器里确认 |
| 7 | 浏览器出口检测 | 使用者在检测网站上确认 |

第 5 项的核对方法：对每个走静态出口的域名，访问它的 `/cdn-cgi/trace` 地址。提供这个地址的域名可以直接看到出口 IP。不提供的域名，只能确认页面能打开，并且分流校验显示它的规则指向静态出口。

有技能包时，还可以用下面的命令观察连接日志：

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/watch-routing.ps1 -Hosts claude.ai,api.anthropic.com,www.google.com
```

连接日志会随机丢失记录。出现在「未捕获」列表里的域名，不能据此下结论，改用出口 IP 的实测结果和分流规则来判断。需要查看连接失败的原因时，加上 `-Level warning` 参数。

第 6、7 项需要使用者在浏览器里完成，告诉他具体的操作：

1. **重新加载浏览器策略。** 在 Edge 的地址栏打开 `edge://policy`（Chrome 打开 `chrome://policy`），点击「重新加载策略」，或者完全退出浏览器后重新打开。确认 WebRTC 策略显示为已生效。
2. **检测出口。** 打开 `https://ip.net.coffee/`，选择 Claude AI 检测，确认三项：出口 IP 是静态代理的 IP；DNS 没有泄露；WebRTC 没有泄露，没有出现本地 IP。

有项目无法验证时，在交付说明里写明是哪一项、为什么无法验证。

---

## 5. 场景一：更换静态代理

静态代理到期、换了新 IP、或者更换了账号密码时使用。这是最常见的操作，每次都按下面的顺序做。

1. **备份。** 把当前的扩展脚本复制到备份目录，文件名注明「更换前」。
2. **修改脚本。** 只改 `staticProxy` 里的协议、IP、端口、账号、密码。域名清单和其他设置都不动。
3. **校验。** 先运行 `node --check <脚本路径>` 确认语法正确，再运行第 4 步的分流校验。
4. **请使用者重新加载。** 使用者在 Clash 界面对订阅点「重新加载」，然后回复确认。
5. **确认已经加载。** 按第 5 步的方法统计新旧地址在运行时配置里出现的次数。
6. **测试。** 运行第 6 步的两个测试，结论为「通过」才算完成。
7. **核对出口。** 按第 9 步第 5 项的方法，逐个域名确认出口 IP。
8. **经同意后查询新 IP 的归属。** 告知使用者新 IP 属于家庭宽带运营商，还是机房或带宽运营商。
9. **记录。** 写明日期、备份位置和测试结果。不要记录账号密码。

刚更换之后的第一次请求可能明显偏慢，属于正常现象，以之后几次的结果为准。

---

## 6. 场景二：调整哪些服务走静态出口

使用者要求让某个服务走静态出口，或者不再走静态出口时，按下面的顺序做。

1. **说明影响。** 按第 2 节的表格说明代价。涉及通用登录域名或通用下载域名时，必须等使用者明确同意后再继续。
2. **备份。** 把当前的扩展脚本复制到备份目录，文件名带上日期和这次变更的说明。
3. **修改脚本。** 只改域名清单，其他部分不动。
4. **校验。** 运行分流校验，在 `--expect` 里同时写上本次要改的域名和不应该受影响的域名。
5. **请使用者重新加载。**
6. **验收。** 不带参数运行 `node scripts/check-routing.js`。需要确认实际出口时，运行第 6 步的测试。
7. **记录。** 写明日期、改了哪些域名、使用者的决定、备份文件的位置。

**使用者要求撤回时**：用备份文件覆盖扩展脚本，然后核对 SHA256 校验值与改动前一致。如果使用者还没有重新加载过 Clash，运行中的配置没有变化，撤回之后不需要重新加载。判断方法：查看运行时配置文件 `clash-verge.yaml` 的修改时间是否早于这次改动。

---

## 7. 场景三：回滚与卸载

| 要撤销的内容 | 操作 |
|---|---|
| Clash 的分流设置 | 用备份的扩展脚本覆盖 `profiles\Script.js`，请使用者重新加载订阅 |
| 防火墙规则、hosts 屏蔽记录、浏览器策略 | 用 `run-elevated.ps1` 运行 `scripts/killswitch/disable-claude-killswitch.ps1`，按备份恢复原有策略和规则 |
| 命令行工具的代理设置 | 用备份的 `settings.json` 覆盖，或者删除自己添加的三项 |
| 代理环境变量 | 改回备份时记录的原值 |

卸载防直连保护之后，Claude 就失去了这层保护：Clash 关闭时，它可能用使用者的本地网络直接连接。执行之前先向使用者说明这一点。

---

## 8. 故障对照表

按「现象」查找。每一条都来自实际排查。

### Clash 与分流

| 现象 | 原因 | 处理 |
|---|---|---|
| 重新加载后，机场的全部节点都不可用 | 扩展脚本里设置了 `proxy-server-nameserver` | 从脚本的 DNS 设置里删除这一项，请使用者重新加载 |
| 走静态出口的网站时好时坏，失败的请求恰好在 5 秒左右中断 | 静态代理建立连接的时间超过了约 5 秒的连接超时 | 先运行第 6 步的测试，区分线路慢、认证失败和站点拒绝 |
| 走静态出口的网站全部无法访问，其他网站正常 | 静态代理不可用：到期、被更换、账号密码有误，或者前置节点全部不可用 | 运行第 6 步的测试，请使用者到服务商后台核对 |
| 链路都显示不可用，但实际可以访问 | 测速的超时阈值是 6 秒，建立连接偏慢时测速失败 | 以实际请求的测试结果为准 |
| Clash 开着也打不开目标网站 | Clash 读取了 hosts 里的屏蔽记录 | 确认脚本设置了 `use-hosts: false` 和 `use-system-hosts: false`，并保持系统代理开启 |

### 命令行工具

| 现象 | 原因 | 处理 |
|---|---|---|
| 报「连接被拒绝」（错误 10061），或 `Connection for host ... not found` | 环境变量指向的代理端口上没有程序在监听，常见原因是换了代理客户端后端口变了 | 把环境变量改为 Clash 实际的混合端口，然后重启相关程序 |
| 不读取系统代理的程序，在 Clash 断开后直接联网 | 这类程序只认环境变量或 TUN | 保持 TUN 开启，并设置好环境变量 |

### 测试方法

| 现象 | 原因 | 处理 |
|---|---|---|
| 在本机直接测试 443 端口的代理，握手成功后立即被断开 | Clash 的 sniffer 把这条连接改到了别的出口 | 只经 Clash 测试，见第 6 步 |
| 开启 TUN 之后，本机的「直连」测试结果异常 | 本机的流量被 Clash 接管 | 测试时把这一点考虑进去 |

### 脚本运行

| 现象 | 原因 | 处理 |
|---|---|---|
| 管理员窗口一闪就关，看不到报错 | 提权后的窗口在脚本结束时立即关闭 | 通过 `run-elevated.ps1` 运行，然后查看日志 |
| 在命令行里用内嵌脚本的方式申请管理员权限被拦截 | 安全策略不允许 | 把命令写成 `.ps1` 文件，再用 `-File` 运行 |
| PowerShell 脚本在中文系统上报编码错误 | 脚本文件里含有非 ASCII 字符 | `.ps1` 文件一律使用纯 ASCII 字符 |
| 用多行字符串传递带正则的脚本，正则里的反斜杠丢失 | 命令行的多行字符串会吞掉反斜杠 | 把脚本写成文件后再运行 |
| 向 `%APPDATA%` 下的已有文件写入失败 | 写入之前没有先读取这个文件 | 先读取一次，再写入 |

### 防直连

| 现象 | 原因 | 处理 |
|---|---|---|
| Claude 桌面版升级之后，只读检查提示规则过期 | 防火墙规则绑定的是旧版本的程序路径 | 重新运行启用脚本，它会改为锁定新版本的路径 |
| 关闭 Clash 之后，目标服务仍然可以访问 | 电脑上还有其他代理客户端接管了系统代理 | 请使用者退出或卸载多余的客户端 |
| 浏览器策略没有生效 | 策略需要重新加载 | 在浏览器的策略页面点击「重新加载策略」，或者重启浏览器 |

---

## 9. 交付说明必须写明的内容

完工之后，向使用者报告下面六项：

1. **做了哪些改动。** 逐项列出。
2. **备份放在哪里，怎么还原。**
3. **测试结果。** 成功率、响应时间和出口匹配情况。对外分享时不附真实 IP。
4. **逐个域名的出口核对结果。** 写明哪些域名直接看到了出口 IP，哪些只确认了规则。
5. **没有通过或者无法验证的项目。** 写明原因。
6. **使用者后续要做的事。** 例如 Claude 桌面版升级之后需要重新运行启用脚本；浏览器需要重新加载策略。

---

## 附录 A：文件位置

| 文件 | 位置 |
|---|---|
| Clash 全局扩展脚本 | `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\profiles\Script.js` |
| Clash 运行时配置 | `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml` |
| Clash 界面设置 | `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\verge.yaml` |
| Claude Code 设置 | `%USERPROFILE%\.claude\settings.json` |
| hosts 文件 | `%SystemRoot%\System32\drivers\etc\hosts` |
| 提权运行的日志 | `%USERPROFILE%\clash-static-exit-logs\` |
| 备份目录（建议） | `%USERPROFILE%\clash-static-exit-backup\<时间戳>\` |

Clash 的运行时配置文件和扩展脚本里有代理的账号密码。读取时只取需要的信息，不要输出全文。

## 附录 B：Clash 扩展脚本模板

来源：[LoveAsuna07/Claude-](https://github.com/LoveAsuna07/Claude-) 的 `clash-script-template.js`，MIT License，Copyright (c) 2026 Asuna。下面的版本修正了原模板的一处兼容性问题（去掉了 `proxy-server-nameserver`），并把分流范围改成了可以按需配置。

使用方法：只修改「需要填写」和「按需调整」两个部分，其余不要动。修改后按第 4 步校验，再按第 5 步写入并重新加载。

```javascript
// Clash Verge Rev 全局扩展脚本模板：静态出口链 + 防泄露 DNS
// 来源：https://github.com/LoveAsuna07/Claude- （clash-script-template.js，MIT License, Copyright (c) 2026 Asuna）
// 本版本在原模板基础上做了修正，差异说明见 references/clash-script.md
//
// 用法：只修改下面「需要填写」和「按需调整」两个区块，其余不要动。
// 填写后先运行 scripts/check-routing.js 做干跑校验，再粘贴到 Clash Verge 的全局扩展脚本并重载订阅。

// ======================= 需要填写 =======================
// 静态代理（独享固定出口 IP）。协议支持 "socks5" 或 "http"。
// 这里的账号密码属于敏感信息：不要写进聊天记录、日志、备忘或任何会公开的文件。
const staticProxy = {
  type: "socks5",
  server: "YOUR_STATIC_PROXY_IP", // 静态代理的 IP 地址
  port: 12345, // 端口，纯数字
  username: "YOUR_USERNAME",
  password: "YOUR_PASSWORD",
  // tls: true, // 仅当 HTTP 代理入口要求 TLS 时启用
};

// ======================= 按需调整 =======================
// 走静态出口的域名（后缀匹配）。默认只含 Claude / Anthropic 及其登录鉴权链路。
// 是否加入其他 AI 服务由使用者决定，加入前先说明代价，见 references/clash-script.md。
const staticDomains = [
  "claude.ai", "anthropic.com", "claude.com", "claude.dev", "clau.de",
  "claudeusercontent.com", "claudemcpclient.com", "claudemcpcontent.com",
  "workos.com", "workoscdn.com",
  "authkit.app",
];

// 可选：其他 AI 服务。需要哪一组，就把该组的域名追加到上面的 staticDomains。
// 注意：oauth2.googleapis.com、accounts.google.com 这类通用登录域名一旦加入，
// 所有网站用该账号登录都会经过静态 IP。
const optionalStaticDomains = {
  openai: ["openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com",
    "oaistatsig.com", "openaimerge.com", "chat.com", "chatgpt.site", "sora.com"],
  googleAi: ["gemini.google.com", "gemini.google", "bard.google.com",
    "aistudio.google.com", "makersuite.google.com", "ai.studio",
    "generativeai.google", "generativelanguage.googleapis.com",
    "ai.google.dev", "aiplatform.googleapis.com", "aicode.googleapis.com",
    "ai.google.com", "ai.google", "gemini.gstatic.com",
    "deepmind.com", "deepmind.google", "labs.google.com", "labs.google",
    "jules.google", "jules.google.com", "antigravity.google",
    "flow.google", "flow.google.com", "stitch.withgoogle.com",
    "notebooklm.google.com", "notebooklm.google", "notebook.google.com",
    "notebook.google", "chat.google.com", "labstailwind.pa.googleapis.com"],
  cursor: ["cursor.com", "cursor.sh", "cursorapi.com", "cursor-cdn.com"],
  xai: ["x.ai", "grok.com"],
};
const extraStaticDomains = []; // 例：...optionalStaticDomains.openai

// 走静态出口的精确域名（只匹配这一个主机名）。
const staticExact = [
  "challenges.cloudflare.com", // Claude 登录的人机验证，需要与 Claude 同一出口
  "servd-anthropic-website.b-cdn.net",
];

// 静态链的前置节点：从机场订阅里按名称筛选。默认只用日本 / 新加坡等低延迟近邻节点。
// 前置节点越多，对静态代理的并发健康检查压力越大。
const nearRelayPattern = /日本|东京|大阪|新加坡|狮城|JP|SG|Japan|Tokyo|Osaka|Singapore/i;

// ======================= 以下通常不需要修改 =======================
const normalGroup = "🚀 普通自动选择";
const staticGroup = "🔒 静态出口自动选择";
const chainPrefix = "🔗 静态链路 · ";

// 过滤机场订阅里混入的流量 / 到期 / 升级提示等假节点
const infoNodePattern = /剩余流量|套餐到期|过期时间|官网|重置|距离下次|更多线路|升级套餐|通知|公告|频道|群组|提示|Traffic|Expire/i;

// 普通单跳即可的 YouTube 相关域名，放在最前，避免被下面的规则截走
const youtubeDomains = [
  "youtube.com", "youtube-nocookie.com", "youtu.be", "googlevideo.com",
  "ytimg.com", "ggpht.com", "youtubei.googleapis.com", "youtube.googleapis.com",
  "youtubeembeddedplayer.googleapis.com", "yt.be",
];
const youtubeExact = [
  "yt3.googleusercontent.com",
  "youtube-ui.l.google.com",
  "wide-youtube.l.google.com",
];

const allStaticDomains = [...new Set([...staticDomains, ...extraStaticDomains])];

function main(config) {
  if (
    !["http", "socks5"].includes(staticProxy.type) ||
    !Number.isInteger(staticProxy.port) ||
    staticProxy.port < 1 ||
    staticProxy.port > 65535 ||
    [staticProxy.server, staticProxy.username, staticProxy.password].some(
      (value) => typeof value !== "string" || !value.trim() || value.startsWith("YOUR_")
    )
  ) {
    throw new Error("请在脚本顶部填写静态代理的协议、地址、端口、用户名和密码。");
  }

  const list = (value) => (Array.isArray(value) ? value : []);
  const isChain = (name) => typeof name === "string" && name.startsWith(chainPrefix);
  const proxies = list(config.proxies).filter(
    (proxy) =>
      proxy &&
      typeof proxy.name === "string" &&
      !isChain(proxy.name) &&
      !infoNodePattern.test(proxy.name)
  );
  const names = [...new Set(proxies.map((proxy) => proxy.name))];
  if (names.length === 0) throw new Error("订阅缺少可用 proxies 节点。");

  const nearNames = names.filter((name) => nearRelayPattern.test(name));
  const relayNames = nearNames.length > 0 ? nearNames : names;
  const chains = relayNames.map((name) => ({
    ...staticProxy,
    name: chainPrefix + name,
    "dialer-proxy": name,
  }));
  const chainNames = chains.map((proxy) => proxy.name);
  const groups = list(config["proxy-groups"]).filter(
    (group) => group && ![normalGroup, staticGroup].includes(group.name)
  );

  const urlTest = (name, choices, interval, timeout, tolerance, lazy) => ({
    name,
    type: "url-test",
    proxies: choices,
    url: "https://www.gstatic.com/generate_204",
    interval,
    timeout,
    tolerance,
    lazy,
  });

  // 关键：staticGroup 内不能包含 DIRECT 或普通节点。静态出口不可用时直接断连，不降级直连。
  config.proxies = [...list(config.proxies).filter((p) => p && !isChain(p.name)), ...chains];
  config["proxy-groups"] = [
    // 静态组：间隔 600s、lazy=true（仅在使用时探测），减少对静态代理的并发探测压力
    urlTest(staticGroup, chainNames, 600, 6000, 50, true),
    urlTest(normalGroup, names, 300, 5000, 80, false),
    ...groups,
  ];

  const domainRules = (suffixes, exact, group) => [
    ...suffixes.map((domain) => "DOMAIN-SUFFIX," + domain + "," + group),
    ...exact.map((domain) => "DOMAIN," + domain + "," + group),
  ];
  const rejectUdp = (kind, domain) =>
    "AND,((NETWORK,UDP),(" + kind + "," + domain + ")),REJECT";

  const rules = [
    ...domainRules(youtubeDomains, youtubeExact, normalGroup),
    // 静态域名的 UDP（含 QUIC）一律拒绝，避免绕过代理或走错出口
    ...allStaticDomains.map((domain) => rejectUdp("DOMAIN-SUFFIX", domain)),
    ...staticExact.map((domain) => rejectUdp("DOMAIN", domain)),
    ...domainRules(allStaticDomains, staticExact, staticGroup),
  ];

  const builtIns = new Set(["DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE"]);
  const original = list(config.rules)
    .filter((rule) => typeof rule === "string")
    .map((rule) => {
      const parts = rule.split(",").map((part) => part.trim());
      if (parts[0] === "MATCH" && parts.length === 2 && !builtIns.has(parts[1])) {
        return "MATCH," + normalGroup;
      }
      return rule;
    });
  if (!original.some((rule) => /^\s*MATCH\s*,/.test(rule))) {
    original.push("MATCH," + normalGroup);
  }
  config.rules = [...new Set([...rules, ...original])];

  // DNS：国内域名走国内 DoH 直连；静态域名与海外域名经代理做 DoH；不读取系统 hosts
  const doh = (group) => [
    "https://1.1.1.1/dns-query#" + group,
    "https://8.8.8.8/dns-query#" + group,
  ];
  const directDoh = [
    "https://223.5.5.5/dns-query#DIRECT",
    "https://doh.pub/dns-query#DIRECT",
  ];
  // 保留订阅原有的 nameserver-policy（机场常用私有 DoH 解析自己的节点域名）
  const policy = { ...config.dns?.["nameserver-policy"] };
  policy["geosite:cn,private"] = directDoh;
  allStaticDomains.forEach((domain) => { policy["+." + domain] = doh(staticGroup); });
  staticExact.forEach((domain) => { policy[domain] = doh(staticGroup); });
  youtubeDomains.forEach((domain) => { policy["+." + domain] = doh(normalGroup); });
  youtubeExact.forEach((domain) => { policy[domain] = doh(normalGroup); });

  config.dns = {
    ...config.dns,
    enable: true,
    ipv6: false,
    "use-hosts": false,
    "use-system-hosts": false,
    nameserver: doh(normalGroup),
    "nameserver-policy": policy,
    "direct-nameserver": directDoh,
    "direct-nameserver-follow-policy": false,
    // 不要设置 proxy-server-nameserver。
    // 一旦设置，节点服务器域名将只由它解析，订阅里「节点域名 -> 机场私有 DoH」的
    // nameserver-policy 会失效，结果是全部节点不可用（原模板的兼容性缺陷）。
    "default-nameserver": ["https://223.5.5.5/dns-query"],
    "prefer-h3": false,
    fallback: [],
  };
  delete config.dns["fallback-filter"];
  return config;
}
```

### 模板里各项设置的含义

| 设置项 | 含义 | 注意事项 |
|---|---|---|
| `staticProxy` | 静态代理的连接信息 | 协议填 `socks5` 或 `http`；端口填纯数字 |
| `staticDomains` | 走静态出口的域名，按后缀匹配 | 默认只有 Claude 及其登录验证所需的域名 |
| `optionalStaticDomains` | 可选加入的其他 AI 服务 | 分为 OpenAI、Google AI、Cursor、xAI 四组 |
| `extraStaticDomains` | 实际追加进去的域名 | 需要哪一组，就把该组写在这里 |
| `staticExact` | 只匹配这一个主机名的域名 | 登录用的人机验证需要和目标服务使用同一个出口 |
| `nearRelayPattern` | 前置节点的筛选条件 | 默认日本、新加坡。前置节点越多，对静态代理的并发探测压力越大 |
| 静态出口组的测速 | 间隔 600 秒，仅在使用时探测 | 减少对静态代理的探测压力 |
