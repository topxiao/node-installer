import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFile } from "node:fs/promises";
import vm from "node:vm";
import { test } from "node:test";

const source = await readFile(new URL("../docs/assets/node-converter.js", import.meta.url), "utf8");
const context = vm.createContext({
  URLSearchParams,
  TextDecoder,
  TextEncoder,
  atob,
  btoa,
});
vm.runInContext(source, context);
const converter = context.XiaoNodeConverter;

function parseYamlViaRuby(yamlText) {
  const json = execFileSync(
    "ruby",
    ["-ryaml", "-rjson", "-e", "puts JSON.generate(YAML.safe_load(STDIN.read))"],
    { input: yamlText, encoding: "utf8" }
  );
  return JSON.parse(json);
}

const plain = (value) => JSON.parse(JSON.stringify(value));

test("converts 5 sample protocols into complete Mihomo YAML with exact round-trip", () => {
  const sample = converter.buildSampleInput();
  const res = converter.convertNodes(sample, { mode: "complete" });

  assert.deepEqual(plain(res.errors), []);
  assert.equal(res.nodes.length, 5);
  assert.deepEqual(plain(res.typeCount), { vless: 1, hysteria2: 1, tuic: 1, anytls: 1, vmess: 1 });
  assert.equal(res.configObj["proxy-groups"].length, 7);
  assert.equal(res.configObj.rules.length, 31);
  assert.equal(res.configObj["rule-providers"].ads.url, "https://ruleset.skk.moe/Clash/domainset/reject.txt");
  assert.ok(res.configObj.rules.includes("AND,((NETWORK,UDP),(DST-PORT,443),(RULE-SET,proxy)),REJECT"));

  const parsed = parseYamlViaRuby(res.yaml);
  assert.deepEqual(parsed, plain(res.configObj));
  assert.equal(parsed.proxies[0]["reality-opts"]["short-id"], "01234567");
  assert.equal(parsed.proxies[1].ports, "20000-20100");
  assert.equal(parsed.proxies[4]["ws-opts"]["max-early-data"], 2048);
  assert.equal(parsed.dns["direct-nameserver-follow-policy"], true);
});

test("supports corporate intranet, custom rules, mobile mode, and base ports", () => {
  const sample = converter.buildSampleInput();
  const res = converter.convertNodes(sample, {
    mode: "complete",
    corpDomains: "corp.example.com, internal.local",
    corpDns: "10.1.1.53",
    corpCidrs: "10.1.0.0/16",
    customRules: "DOMAIN-SUFFIX,my-ai.com,AI\n# comment ignored",
    includeDirectProcesses: false,
    includeBasePorts: true,
  });

  assert.deepEqual(plain(res.errors), []);
  const parsed = parseYamlViaRuby(res.yaml);
  assert.deepEqual(parsed, plain(res.configObj));
  assert.equal(parsed["mixed-port"], 7890);
  assert.equal(parsed.mode, "rule");
  assert.ok(parsed.dns["fake-ip-filter"].includes("+.corp.example.com"));
  assert.deepEqual(parsed.dns["nameserver-policy"]["+.corp.example.com,+.internal.local"], ["10.1.1.53"]);
  assert.deepEqual(parsed.tun["route-exclude-address"], ["10.1.0.0/16", "10.1.1.53/32"]);
  assert.equal(parsed.rules[0], "DOMAIN-SUFFIX,corp.example.com,直连");
  assert.ok(parsed.rules.includes("DOMAIN-SUFFIX,my-ai.com,AI"));
  assert.ok(!parsed.rules.some((r) => r.startsWith("PROCESS-NAME,")));
});

test("supports shell template and proxies-only modes", () => {
  const sample = converter.buildSampleInput();

  const shellRes = converter.convertNodes(sample, { mode: "shell" });
  const parsedShell = parseYamlViaRuby(shellRes.yaml);
  assert.deepEqual(parsedShell["proxy-groups"], []);
  assert.deepEqual(parsedShell.rules, []);
  assert.equal(parsedShell.proxies.length, 5);

  const proxiesRes = converter.convertNodes(sample, { mode: "proxies" });
  const parsedProxies = parseYamlViaRuby(proxiesRes.yaml);
  assert.deepEqual(Object.keys(parsedProxies), ["proxies"]);
  assert.equal(parsedProxies.proxies.length, 5);
});

test("decodes Base64 subscription text, IPv6, Trojan, SS, and deduplicates names", () => {
  const rawLinks = [
    "trojan://pass@1.2.3.4:443?sni=example.com&type=grpc&serviceName=g#DupNode",
    `ss://${Buffer.from("aes-256-gcm:secret").toString("base64")}@[2001:db8::1]:8388#DupNode`,
  ].join("\n");
  const sub = Buffer.from(rawLinks, "utf8").toString("base64");

  const res = converter.convertNodes(sub, { mode: "proxies", dedupeNames: true });
  assert.equal(res.decodedSub, true);
  assert.deepEqual(plain(res.errors), []);
  assert.equal(res.nodes.length, 2);
  assert.equal(res.nodes[0].name, "DupNode");
  assert.equal(res.nodes[1].name, "DupNode-2");
  assert.equal(res.nodes[1].server, "2001:db8::1");
  const parsed = parseYamlViaRuby(res.yaml);
  assert.deepEqual(parsed, plain(res.configObj));
});

test("reports line-numbered errors without blocking valid lines", () => {
  const input = [
    "hy2://pass@1.2.3.4:443#ValidNode",
    "unknown://bad-protocol",
    "vless://no-at-sign",
  ].join("\n");

  const res = converter.convertNodes(input, { mode: "proxies" });
  assert.equal(res.nodes.length, 1);
  assert.equal(res.errors.length, 2);
  assert.match(res.errors[0], /第 2 行/);
  assert.match(res.errors[1], /第 3 行/);
});

test("preserves literal plus signs in passwords, query values, and fragments", () => {
  const input = [
    "hy2://abc+123@1.2.3.4:443/?sni=node.example.com&obfs=salamander&obfs-password=obfs+pass&ech=AA+BB/CC=#US+01",
    "trojan://tr+pass@1.2.3.4:443?sni=node.example.com#Trojan+Node",
  ].join("\n");

  const res = converter.convertNodes(input, { mode: "proxies" });
  assert.deepEqual(plain(res.errors), []);
  assert.equal(res.nodes[0].password, "abc+123");
  assert.equal(res.nodes[0]["obfs-password"], "obfs+pass");
  assert.deepEqual(plain(res.nodes[0]["ech-opts"]), { enable: true, config: "AA+BB/CC=" });
  assert.equal(res.nodes[0].name, "US+01");
  assert.equal(res.nodes[1].password, "tr+pass");
  assert.equal(res.nodes[1].name, "Trojan+Node");
  assert.deepEqual(parseYamlViaRuby(res.yaml), plain(res.configObj));
});

test("parses Xiao Hysteria2 fallback authority port-range URI", () => {
  const uri = "hysteria2://fallback-pass@example.com:20000-20100/?sni=xiao.local&insecure=1&pinSHA256=AA:BB&obfs=salamander&obfs-password=obfs-pass#Xiao-Hysteria2-Fallback";
  const res = converter.convertNodes(uri, { mode: "proxies" });
  assert.deepEqual(plain(res.errors), []);
  assert.equal(res.nodes.length, 1);
  assert.equal(res.nodes[0].port, 20000);
  assert.equal(res.nodes[0].ports, "20000-20100");
  assert.equal(res.nodes[0].obfs, "salamander");
  assert.equal(res.nodes[0]["obfs-password"], "obfs-pass");
  assert.deepEqual(parseYamlViaRuby(res.yaml), plain(res.configObj));
});

test("handles name deduplication collisions, invalid ports, and TLS-only forceInsecure", () => {
  const badVmess = `vmess://${Buffer.from("null", "utf8").toString("base64")}`;
  const badPortVmess = `vmess://${Buffer.from(JSON.stringify({ add: "1.2.3.4", port: 0, id: "u" })).toString("base64")}`;
  const input = [
    "hy2://p1@1.2.3.4:443#HK",
    "hy2://p2@1.2.3.4:444#HK",
    "hy2://p3@1.2.3.4:445#HK-2",
    `ss://${Buffer.from("aes-256-gcm:sec").toString("base64")}@1.2.3.4:8388#SSNode`,
    badVmess,
    badPortVmess,
  ].join("\n");

  const res = converter.convertNodes(input, { mode: "proxies", dedupeNames: true, forceInsecure: true });
  assert.equal(res.nodes.length, 4);
  assert.equal(res.errors.length, 2);
  const names = res.nodes.map((n) => n.name);
  assert.equal(new Set(names).size, names.length);
  assert.equal(res.nodes[0]["skip-cert-verify"], true);
  assert.equal(res.nodes[3]["skip-cert-verify"], undefined);
  assert.deepEqual(parseYamlViaRuby(res.yaml), plain(res.configObj));
});

test("validates corporate intranet options and handles IPv6 DNS + YAML edge scalars", () => {
  const input = "hy2://p1@[2001:db8::1]:443?sni=---#Node\x07Ctrl";
  const res = converter.convertNodes(input, {
    mode: "complete",
    corpDomains: "+.corp.example.com, bad domain",
    corpDns: "fd00::53, 10.1.1.53:53",
    corpCidrs: "10.1.0.0/16, 10.2.0.0",
  });

  assert.equal(res.nodes.length, 1);
  assert.equal(res.errors.length, 3);
  const parsed = parseYamlViaRuby(res.yaml);
  assert.deepEqual(parsed, plain(res.configObj));
  assert.ok(parsed.dns["fake-ip-filter"].includes("+.corp.example.com"));
  assert.deepEqual(parsed.tun["route-exclude-address"], ["10.1.0.0/16", "fd00::53/128"]);
  assert.equal(parsed.proxies[0].server, "2001:db8::1");
  assert.equal(parsed.proxies[0].sni, "---");
});
