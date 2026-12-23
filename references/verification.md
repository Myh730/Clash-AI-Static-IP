# 验收清单

分别记录通过、未通过、未验证和使用者选择跳过的项目。有项目无法验证时，在交付说明中写明是哪一项、为什么无法验证。

## 1. 防直连自检

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/killswitch/verify-claude-killswitch.ps1
```

| 检查项 | 通过标准 |
|---|---|
| 防火墙规则 | 全部为启用状态，动作为阻止 |
| 可选直连测试（`-ProbeDirect`） | 默认跳过。仅在用户明确同意可能暴露本机 IP 的风险后测试。只有系统返回拒绝访问错误 10013 才通过 |
| 经代理访问 `api.anthropic.com` 和 `www.gstatic.com` | 收到 HTTP 响应。403、404 等只能证明有响应，不能证明可使用服务 |

## 2. 规则没有过期

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/preflight.ps1
```

第 5 节不出现 `STALE` 提示。出现时说明 Claude Desktop 已经升级，需要重新运行启用脚本。

## 3. 分流结果

```
node scripts/check-routing.js
```

输出最后一行为 `ALL CHECKS PASSED`。

## 4. 静态出口质量

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/proxy-qualify.ps1
```

加上 `-ExpectedIp` 和预期出口地址后，结论为 `PASS` 且匹配预期。省略时只能判断出口一致性和线路质量。详见[判定标准](proxy-qualification.md)。

## 5. 实际出口

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/watch-routing.ps1 -Hosts claude.ai,api.anthropic.com,www.google.com
```

- Claude 的域名显示的出口是静态出口组。
- `www.google.com` 等不走静态出口的域名显示的是其他出口。

连接日志会随机丢失记录。显示在"未捕获"列表里的域名不能据此下结论，改用第 4 项的结果和 `check-routing.js` 的规则顺序来判断。想查看连接失败的原因时，加 `-Level warning` 参数。

## 6. 需要使用者在浏览器完成的项目

1. **重新加载浏览器策略**：在 Edge 地址栏打开 `edge://policy`（Chrome 打开 `chrome://policy`），点击"重新加载策略"或完全重启浏览器，确认 WebRTC 策略显示为已生效。
2. **出口 IP 检测**：打开 `https://ip.net.coffee/`，选择 Claude AI 检测，确认：
   - 出口 IP 显示为静态代理的 IP，所在地区是 Claude 支持的地区。
   - DNS 没有泄露，显示为加密或未暴露。
   - WebRTC 没有泄露，没有出现本地 IP。

## 验收不通过时

| 未通过的项目 | 参考 |
|---|---|
| 防火墙规则没有生效 | 重新运行启用脚本，查看 `%USERPROFILE%\clash-static-exit-logs\` 里的日志 |
| 分流结果不对 | 检查扩展脚本的域名清单，重新干跑校验 |
| 静态出口质量不达标 | `proxy-qualification.md` |
| 出口 IP 不是静态代理的 IP | 确认使用者已经重新加载订阅，再运行一次 `check-routing.js` |
| 其他情况 | `troubleshooting.md` |
