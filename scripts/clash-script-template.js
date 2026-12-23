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
