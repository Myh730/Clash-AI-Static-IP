# 第三方来源与修改记录

本目录基于 [LoveAsuna07/Claude- 的提交 fc433a4](https://github.com/LoveAsuna07/Claude-/tree/fc433a4e4eb5a38ea13dec1ac6215c414faac863)，采用 MIT 许可。Copyright (c) 2026 Asuna。完整原文见 [UPSTREAM-LICENSE](UPSTREAM-LICENSE)。

| 文件 | 本项目的处理 |
| --- | --- |
| `enable-claude-killswitch.ps1` | 沿用上游的防火墙、hosts 和浏览器策略安装逻辑 |
| `disable-claude-killswitch.ps1` | 沿用上游的卸载逻辑。卸载会删除相关策略值，已有策略须事先另行备份 |
| `verify-claude-killswitch.ps1` | 改写为只读检查，移除设置文件全文输出，增加过期路径检测和失败退出码，直连探测需显式开启 |
| [Clash 扩展脚本](../clash-script-template.js) 和手册附录 B | 基于上游模板修改。详见[差异说明](../../references/clash-script.md) |

更新上游代码时请逐项比较差异，尤其要保留隐私保护和显式确认的行为。
