# 静态出口测试

先用 `node scripts/check-routing.js` 检查分流。让 Clash 重新加载已审核的脚本后，在项目根目录运行以下命令。把文档保留地址换成服务商确认的出口 IP。代理入口和实际出口可能不同。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/proxy-qualify.ps1 -ExpectedIp 192.0.2.30
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/chain-health.ps1
```

第一个脚本通过本机 Clash 的 HTTP 代理访问 `https://claude.ai/cdn-cgi/trace`，默认测 10 次。另向 `www.cloudflare.com` 发 3 次请求作为普通线路对照。请先确认这两个域名确实走不同线路。测试站点能看到对应出口 IP。

| 参数 | 用途 |
| --- | --- |
| `-ExpectedIp` | 比对每次成功请求的出口。省略时只能衡量一致性和耗时，无法确认是否为指定 IP |
| `-ShowIp` | 仅在本地需要核对时显示 IP。请勿公开输出或命令历史 |
| `-ProxyPort` | Clash 混合端口，默认 7897 |
| `-TraceHost`、`-BaselineHost` | 测试和对照主机，须支持 Cloudflare trace。只填域名 |
| `-Rounds` | 静态请求次数，范围 1 到 100，默认 10 |
| `-Timeout` | 每次请求总超时，默认 12 秒 |
| `-DownloadUrl` | 可选的 HTTPS 下载样本，使用前先确认分流，勿传入含令牌的网址 |

## 结果判读

按以下顺序判断，失败优先于警告。HTTP 200 且包含有效的出口 IP 才计为成功。

| 结果 | 退出码 | 条件 |
| --- | --- | --- |
| FAIL | 1 | 端口未监听、成功率低于 60%，或任一有效出口与预期不同 |
| WARN | 2 | 成功率低于 90%、有成功请求耗时达到 4 秒、出口变化、对照无有效结果或两条路线共用出口 |
| PASS | 0 | 通过上述检查，且至少 90% 成功，成功样本只有一个出口 |

4 秒是本项目的经验阈值。脚本测得的是请求总时间，包含连接、TLS 握手和远端响应。单次慢请求无法定位故障。先检查网络、前置节点、认证和目标站响应，再对比多轮结果。遇到 403 或 404 时，确认目标站是否仍提供 trace 接口。

## 链路健康检查

`chain-health.ps1` 通过本机命名管道读取 mihomo 最近一次测速的状态，输出可能包含节点名。部分节点显示 `alive False` 时，当前选中的其他节点仍可能可用。请结合真实请求、日志和对照线路判断。

TUN 或 sniffer 有可能接管本机直接发往代理的连接。用经 Clash 的实际请求验收。trace 结果无法证明账号能登录、IP 类型、浏览器 DNS 或 WebRTC 是否泄露。
