#!/usr/bin/env node
// 分流干跑校验：用当前运行时配置里的节点名执行扩展脚本的 main()，不触碰 Clash 进程。
// 只读取配置、只输出判定结果，不输出代理账号密码。
//
// 用法:
//   node check-routing.js                         # 校验默认路径下的全局扩展脚本
//   node check-routing.js --script <Script.js>    # 指定脚本（例如粘贴到 Clash 之前先校验）
//   node check-routing.js --config <clash-verge.yaml>  # 指定运行时配置（只用于取节点名）
//   node check-routing.js --profile <订阅原始 yaml>     # 订阅原始配置；默认自动读取 Clash 当前使用的订阅
//   node check-routing.js --expect "claude.ai=static,www.youtube.com=normal,www.google.com=subscription"
//   node check-routing.js --list                  # 额外列出脚本中走静态出口的全部域名
//
// expect 取值:
//   static      首个命中规则指向静态出口组
//   normal      首个命中规则指向普通组
//   reject      首个命中规则为 REJECT
//   subscription 不由扩展脚本决定，交给订阅自带规则处理（别名 later）
// 找不到订阅原始配置时退回占位规则，此时 subscription 一律显示为 normal。
// 退出码: 0 全部通过, 1 有失败项或脚本无法执行

// Only run trusted scripts. A VM context reduces accidental access, it is not a security boundary.
const vm = require("node:vm");
const fs = require("fs");
const path = require("path");

function arg(name) {
  const i = process.argv.indexOf(name);
  return i >= 0 ? process.argv[i + 1] : undefined;
}
const validOptions = new Set(["--script", "--profile", "--config", "--expect", "--list"]);
for (let i = 2; i < process.argv.length; i++) {
  const key = process.argv[i];
  if (!validOptions.has(key) || (key !== "--list" && (!process.argv[++i] || process.argv[i].startsWith("--")))) {
    console.error("Invalid arguments. Use --script, --config, --profile, --expect or --list.");
    process.exit(1);
  }
}
const flag = (name) => process.argv.includes(name);

const appData = process.env.APPDATA || "";
const defaultDir = path.join(appData, "io.github.clash-verge-rev.clash-verge-rev");
const scriptPath = arg("--script") || path.join(defaultDir, "profiles", "Script.js");
const configPath = arg("--config") || path.join(defaultDir, "clash-verge.yaml");
const profilePath = arg("--profile") || detectCurrentProfile(path.join(defaultDir, "profiles.yaml"));

// 从 Clash Verge 的 profiles.yaml 找到当前启用的订阅对应的文件
function detectCurrentProfile(indexFile) {
  try {
    const text = fs.readFileSync(indexFile, "utf8");
    const uid = (text.match(/^current:\s*(\S+)/m) || [])[1];
    if (!uid) return undefined;
    const block = text.split(/\r?\n\s*- uid:/).find((b) => b.trim().split(/\s+/)[0] === uid);
    const file = block && (block.match(/^\s*file:\s*(\S+)/m) || [])[1];
    if (!file) return undefined;
    const p = path.join(defaultDir, "profiles", file);
    return fs.existsSync(p) ? p : undefined;
  } catch (e) {
    return undefined;
  }
}

if (!fs.existsSync(scriptPath)) {
  console.error("script not found: " + scriptPath + " (use --script <path>)");
  process.exit(1);
}
if (!fs.existsSync(configPath)) {
  console.error("runtime config not found: " + configPath + " (use --config <path>)");
  process.exit(1);
}

// 运行时配置含节点凭据，这里只提取节点名，不输出其他内容
function readProxyNames(yaml) {
  const names = [];
  let inProxies = false;
  for (const line of yaml.split(/\r?\n/)) {
    if (/^proxies:/.test(line)) { inProxies = true; continue; }
    if (/^[A-Za-z]/.test(line)) inProxies = false;
    const m = line.match(/^\s*-\s*name:\s*(.+?)\s*$/);
    if (inProxies && m) names.push(m[1].trim().replace(/^['"]|['"]$/g, ""));
  }
  return names;
}
function readRules(yaml) {
  const rules = [];
  let inRules = false;
  for (const line of yaml.split(/\r?\n/)) {
    if (/^rules:/.test(line)) { inRules = true; continue; }
    if (/^[A-Za-z]/.test(line)) inRules = false;
    const m = line.match(/^\s*-\s*(['"]?)(.+?)\1\s*$/);
    if (inRules && m) rules.push(m[2]);
  }
  return rules;
}

const src = fs.readFileSync(scriptPath, "utf8");
const yaml = fs.readFileSync(configPath, "utf8");
const nodeNames = readProxyNames(yaml).filter((n) => !String(n).startsWith("🔗"));

const problems = [];
let out;
try {
  const profile = profilePath ? fs.readFileSync(profilePath, "utf8") : "";
  const input = {
    proxies: nodeNames.map((n) => ({ name: n })),
    "proxy-groups": [{ name: "__stub_old_group", type: "select", proxies: ["DIRECT"] }],
    // 默认只放一条兜底规则；给出 --profile 时才加入订阅原有规则
    rules: profilePath ? readRules(profile) : ["GEOIP,CN,DIRECT", "MATCH,__stub_old_group"],
    dns: /^\s*["\x27]?proxy-server-nameserver["\x27]?\s*:/m.test(profile) ? { "proxy-server-nameserver": [] } : {},
  };
  out = JSON.parse(vm.runInNewContext(src + "\n;JSON.stringify(main(" + JSON.stringify(input) + "))", {},
    { timeout: 3000, contextCodeGeneration: { strings: false, wasm: false } }));
  if (!out || !Array.isArray(out.rules) || !Array.isArray(out.proxies)) throw new Error();
} catch (e) {
  console.error("Cannot validate. Check profile, node names, script syntax and proxy placeholders.");
  process.exit(1);
}

// 识别分组：静态组 = 成员全部是二跳链路（带 dialer-proxy）的组
const chains = (out.proxies || []).filter((p) => p && typeof p["dialer-proxy"] === "string");
const chainNames = new Set(chains.map((p) => p.name));
const groups = out["proxy-groups"] || [];
const staticGroups = groups.filter((g) => Array.isArray(g.proxies) && g.proxies.length > 0 && g.proxies.every((n) => chainNames.has(n)));
const staticNames = new Set(staticGroups.map((g) => g.name));
const normalGroups = groups.filter((g) => !staticNames.has(g.name) && g.type === "url-test");
const normalNames = new Set(normalGroups.map((g) => g.name));

function kindOf(target) {
  if (target === "REJECT") return "reject";
  if (staticNames.has(target)) return "static";
  if (normalNames.has(target)) return "normal";
  return "subscription";
}
function matches(kind, pattern, host) {
  if (kind === "DOMAIN") return host === pattern;
  if (kind === "DOMAIN-SUFFIX") return host === pattern || host.endsWith("." + pattern);
  return false;
}
// 返回 { tcp, udp }，取首个命中规则
// 本工具只精确计算 DOMAIN / DOMAIN-SUFFIX / MATCH 与 UDP 拒绝规则。
// 订阅里的 DOMAIN-KEYWORD / GEOSITE / RULE-SET / 逻辑规则无法离线判定：
// 只要这类规则排在前面，结果就记为 subscription（由订阅自己决定）。
const domainCapable = new Set(["DOMAIN-KEYWORD", "DOMAIN-REGEX", "GEOSITE", "RULE-SET", "OR", "AND", "NOT"]);
function route(host) {
  const result = { tcp: "later", udp: "later" };
  for (const raw of out.rules) {
    if (typeof raw !== "string") continue;
    const rule = raw.trim();
    const block = rule.match(/^AND,\(\(NETWORK,UDP\),\((DOMAIN(?:-SUFFIX)?),([^,)]+)\)\),REJECT$/);
    if (block) {
      if (result.udp === "later" && matches(block[1], block[2], host)) result.udp = "reject";
      continue;
    }
    const [type, value, target] = rule.split(",").map(s => s.trim());
    let kind;
    if (matches(type, value, host)) kind = kindOf(target);
    else if (type === "MATCH") kind = kindOf(value);
    else if (domainCapable.has(type)) kind = "subscription";
    else continue;
    result.tcp = kind;
    if (result.udp === "later") result.udp = kind;
    break;
  }
  return result;
}

// ---- 不变量检查 ----
function check(name, ok, detail) {
  console.log((ok ? "OK  " : "BAD ") + name + (detail ? "  " + detail : ""));
  if (!ok) problems.push(name);
}

if (staticGroups.length === 0) {
  check("found a static-exit group (members all have dialer-proxy)", false, "");
} else {
  const g = staticGroups[0];
  check("static group contains no DIRECT or plain nodes", g.proxies.every((n) => chainNames.has(n)), "| group: " + g.name);
  check("static group has at least one chain", g.proxies.length > 0, "| chains: " + g.proxies.length);
  check("every chain sets dialer-proxy", chains.every((p) => !!p["dialer-proxy"] && nodeNames.includes(p["dialer-proxy"])), "");
  check("every chain has credentials filled in", chains.every((p) => [p.server, p.username, p.password].every((v) => typeof v === "string" && v && !v.startsWith("YOUR_"))));
}
check("all chains share one proxy endpoint", new Set(chains.map(p => JSON.stringify([p.type, p.server, p.port]))).size === 1);
check("static chain has no direct dialer", chains.every(p => !["DIRECT","REJECT","PASS"].includes(p["dialer-proxy"])));
const dns = out.dns || {};
check("dns.use-hosts is false", dns["use-hosts"] === false);
check("dns.use-system-hosts is false", dns["use-system-hosts"] === false);
check("dns.ipv6 is false", dns.ipv6 === false);
check("proxy-server-nameserver is NOT set", !("proxy-server-nameserver" in dns), "(setting it breaks airports that resolve node names via private DoH)");
const policy = dns["nameserver-policy"] || {};
const staticRuleDomains = (out.rules || [])
  .filter((r) => typeof r === "string" && (r.startsWith("DOMAIN-SUFFIX,") || r.startsWith("DOMAIN,")))
  .filter((r) => staticNames.has(r.split(",")[2]))
  .map((r) => ({ kind: r.split(",")[0], domain: r.split(",")[1] }));
const samples = staticRuleDomains.flatMap(d => d.kind === "DOMAIN" ? [d.domain] : [d.domain, "probe." + d.domain]);
check("all static domains route TCP through static chains", samples.length > 0 && samples.every(h => route(h).tcp === "static"));
check("all static domains reject UDP first", samples.length > 0 && samples.every(h => route(h).udp === "reject"));
check("DNS enabled", dns.enable === true);
const missingPolicy = staticRuleDomains.filter((d) => {
  const key = d.kind === "DOMAIN" ? d.domain : "+." + d.domain;
  const v = policy[key];
  return !(Array.isArray(v) && v.length > 0 && v.every((s) => String(s).startsWith("https://") && staticNames.has(String(s).split("#")[1])));
});
check("every static domain resolves DNS through the static group", missingPolicy.length === 0, missingPolicy.length ? "| missing: " + missingPolicy.map((d) => d.domain).join(", ") : "| " + staticRuleDomains.length + " domains");
check("MATCH rule does not fall back to DIRECT", !(out.rules || []).some((r) => typeof r === "string" && /^\s*MATCH\s*,\s*DIRECT\s*$/.test(r)));

// ---- 域名期望检查 ----
const expectArg = arg("--expect");
let expectations = [];
if (expectArg) {
  for (const item of expectArg.split(",")) {
    const m = item.trim().match(/^([a-zA-Z0-9.-]+)\s*=\s*(static|normal|subscription|later|reject)$/);
    if (!m) { console.error("Bad --expect. Example: claude.ai=static"); process.exit(1); }
    expectations.push({ host: m[1].toLowerCase(), want: m[2] === "later" ? "subscription" : m[2] });
  }
} else {
  // 未给出 --expect 时，检查脚本自己声明的静态域名确实首个命中静态组
  expectations = staticRuleDomains.map((d) => ({ host: d.domain, want: "static" }));
}
let failedExpect = 0;
for (const e of expectations) {
  const got = route(e.host);
  const ok = got.tcp === e.want;
  if (!ok) failedExpect++;
  console.log((ok ? "OK  " : "BAD ") + e.host.padEnd(36) + " -> " + got.tcp.padEnd(7) + " udp " + got.udp + (ok ? "" : "  (expected " + e.want + ")"));
}
if (failedExpect) problems.push(failedExpect + " domain expectation(s) failed");

if (flag("--list")) {
  console.log("\nstatic domains (suffix): " + staticRuleDomains.filter((d) => d.kind === "DOMAIN-SUFFIX").map((d) => d.domain).join(", "));
  console.log("static domains (exact):  " + staticRuleDomains.filter((d) => d.kind === "DOMAIN").map((d) => d.domain).join(", "));
}
console.log("\nrules source: " + (profilePath ? "subscription profile (its own rules are applied after the script's rules)" : "placeholder rules (subscription profile not found; 'subscription' shows as normal)"));
console.log("static group members: " + (staticGroups[0] ? staticGroups[0].proxies.length : 0) + " | chains: " + chains.length + " | node names read: " + nodeNames.length);
console.log(problems.length === 0 ? "ALL CHECKS PASSED" : problems.length + " CHECK(S) FAILED: " + problems.join("; "));
process.exit(problems.length === 0 ? 0 : 1);
