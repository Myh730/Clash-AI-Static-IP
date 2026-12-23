"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const vm = require("node:vm");

const root = path.join(__dirname, "..");
const read = name => fs.readFileSync(path.join(root, name), "utf8").replace(/\r/g, "");
const template = read("scripts/clash-script-template.js");
const sample = template.replace("YOUR_STATIC_PROXY_IP", "192.0.2.30")
  .replace("YOUR_USERNAME", "fixture-user").replace("YOUR_PASSWORD", "fixture-pass");
const names = ["JP Tokyo", "SG Singapore", "US West", "JP 剩余流量"];
const oldRules = ["DOMAIN,blocked.example,REJECT", "GEOSITE,cn,DIRECT", "MATCH,old"];
const config = () => ({
  proxies: names.map(name => ({ name })),
  rules: [...oldRules],
  dns: { "nameserver-policy": { "relay.example": ["https://dns.example/query"] } },
});
function run(src = sample, input = config()) {
  return vm.runInNewContext(src + "\nmain(input)", { input }, { timeout: 2000 });
}
function check(t, src, expect, rules = oldRules) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "static-exit-test-"));
  t.after(() => {
    for (const file of ["fixture.js", "clash.yaml", "profile.yaml"]) fs.unlinkSync(path.join(dir, file));
    fs.rmdirSync(dir);
  });
  fs.writeFileSync(path.join(dir, "fixture.js"), src);
  fs.writeFileSync(path.join(dir, "clash.yaml"), "proxies:\n" + names.map(n => "  - name: " + n).join("\n"));
  fs.writeFileSync(path.join(dir, "profile.yaml"), "rules:\n" + rules.map(r => "  - " + r).join("\n"));
  const args = [path.join(root, "scripts/check-routing.js"), "--script", "fixture.js",
    "--config", "clash.yaml", "--profile", "profile.yaml"];
  if (expect !== undefined) args.push("--expect", expect);
  const r = spawnSync(process.execPath, args, { cwd: dir, env: { ...process.env, APPDATA: dir }, encoding: "utf8", timeout: 9000 });
  if (r.error) throw r.error;
  assert.doesNotMatch(r.stdout + r.stderr, /fixture-user|fixture-pass|192\.0\.2\.30/);
  return r;
}

test("manual and distributed template agree, credentials are placeholders", () => {
  assert.ok(read("docs/静态IP出口操作手册.md").includes(template.trim()));
  for (const token of ["YOUR_STATIC_PROXY_IP", "YOUR_USERNAME", "YOUR_PASSWORD"]) assert.ok(template.includes(token));
  assert.throws(() => run(template));
  assert.throws(() => run(sample.replace("12345", "65536")));
  assert.throws(() => run(sample, { proxies: [] }));
});

test("only valid nearby relay nodes are selected, no direct or plain fallback", () => {
  const out = run();
  const group = out["proxy-groups"][0];
  const chains = out.proxies.filter(p => p["dialer-proxy"]);
  assert.deepEqual(Array.from(group.proxies), Array.from(chains, p => p.name));
  assert.deepEqual(Array.from(chains, p => p["dialer-proxy"]), names.slice(0, 2));
  assert.ok(chains.every(p => p.server === "192.0.2.30" && p.port === 12345));
  assert.equal(out["proxy-groups"][1].proxies.length, 3);
  assert.deepEqual(out.dns["nameserver-policy"]["relay.example"], ["https://dns.example/query"]);
  assert.equal(JSON.stringify(run(sample, out)), JSON.stringify(out));
});

test("a non-nearby relay still uses the static HTTP exit", () => {
  const out = run(sample.replace('type: "socks5"', 'type: "http"'), { proxies: [{ name: "US West" }] });
  assert.equal(out.proxies[1].type, "http");
  assert.equal(out.proxies[1]["dialer-proxy"], "US West");
  assert.equal(out["proxy-groups"][0].proxies.length, 1);
});

test("default and exact hosts, ordinary traffic and subscription rules", t => {
  const result = check(t, sample, "claude.ai=static,api.anthropic.com=static,challenges.cloudflare.com=static," +
    "x.challenges.cloudflare.com=subscription,notclaude.ai=subscription,chatgpt.com=subscription," +
    "www.youtube.com=normal,blocked.example=reject");
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /ALL CHECKS PASSED/);
});

test("optional services require an explicit choice", t => {
  assert.equal(check(t, sample, "chatgpt.com=static").status, 1);
  const more = sample.replace("extraStaticDomains = []", "extraStaticDomains = optionalStaticDomains.openai");
  assert.equal(check(t, more, "chatgpt.com=static,api.openai.com=static").status, 0);
});

test("invalid expectations and unfilled scripts fail without printing values", t => {
  assert.equal(check(t, sample, "claude.ai").status, 1);
  assert.equal(check(t, template).status, 1);
  assert.equal(check(t, sample + '\nthrow Error("fixture-pass");').status, 1);
});

test("rejects a direct group member, a direct catch-all and missing exact-host UDP protection", t => {
  assert.equal(check(t, sample.replace("staticGroup, chainNames,", 'staticGroup, ["DIRECT", ...chainNames],')).status, 1);
  assert.equal(check(t, sample, undefined, ["MATCH,DIRECT"]).status, 1);
  const bad = sample.replace('...staticExact.map((domain) => rejectUdp("DOMAIN", domain)),', "");
  assert.equal(check(t, bad, "claude.ai=static").status, 1);
});

test("rejects broken DNS policy or conflicting rule order", t => {
  const badDns = sample.replace("policy[domain] = doh(staticGroup)", "policy[domain] = doh(normalGroup)");
  assert.equal(check(t, badDns).status, 1);
  const badRule = sample.replace("const rules = [", 'const rules = ["DOMAIN-SUFFIX,claude.ai,DIRECT",');
  assert.equal(check(t, badRule).status, 1);
});
