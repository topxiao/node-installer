import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";
import { test } from "node:test";

const source = await readFile(new URL("../docs/assets/command-generator.js", import.meta.url), "utf8");
const context = vm.createContext({ URL });
vm.runInContext(source, context);
const generator = context.XiaoCommandGenerator;

test("quotes apostrophes safely for POSIX shell", () => {
  assert.equal(generator.shellQuote("node'one"), "'node'\\''one'");
});

test("defaults to the current stable release", () => {
  const result = generator.generateCommand({
    protocol: "all",
    certMode: "self-signed",
  });

  assert.deepEqual(Array.from(result.errors), []);
  assert.equal(result.config.version, "v0.3.1");
  assert.match(result.command, /node-installer\/v0\.3\.1\/install\.sh/);
  assert.match(result.command, /--protocol 'all'/);
});

test("rejects the legacy release that cannot parse protocol selection", () => {
  const result = generator.generateCommand({
    version: "v0.2.0",
    protocol: "all",
    certMode: "self-signed",
  });

  assert.equal(result.command, "");
  assert.match(result.errors.join(" "), /脚本版本无效/);
});

test("generates a stable all-protocol command", () => {
  const result = generator.generateCommand({
    version: "v0.3.1",
    protocol: "all",
    certMode: "self-signed",
  });

  assert.deepEqual(Array.from(result.errors), []);
  assert.match(result.command, /topxiao\/node-installer\/v0\.3\.1\/install\.sh/);
  assert.match(result.command, /--protocol 'all'/);
  assert.match(result.command, /--hysteria-cert-mode 'self-signed'/);
  assert.match(result.command, /sudo bash -s -- install/);
});

test("omits hidden protocol options", () => {
  const result = generator.generateCommand({
    version: "v0.3.1",
    protocol: "reality",
    certMode: "self-signed",
    hysteriaDomain: "ignored.example.com",
  });

  assert.deepEqual(Array.from(result.errors), []);
  assert.doesNotMatch(result.command, /hysteria-domain/);
  assert.doesNotMatch(result.command, /hysteria-cert-mode/);
});

test("preserves but ignores values from the inactive protocol", () => {
  const result = generator.generateCommand({
    version: "v0.3.1",
    protocol: "reality",
    certMode: "acme-http",
    hysteriaDomain: "node.example.com",
    acmeEmail: "admin@example.com",
    echMode: "enable",
    echPublicName: "cloudflare-ech.com",
  });

  assert.deepEqual(Array.from(result.errors), []);
  assert.doesNotMatch(result.command, /hysteria|acme|ech/i);
});

test("requires paired Reality target and SNI", () => {
  const result = generator.generateCommand({
    version: "v0.3.1",
    protocol: "reality",
    realityTarget: "www.example.com:443",
  });

  assert.equal(result.command, "");
  assert.match(result.errors.join(" "), /必须同时填写/);
});

test("requires domain and email for ACME", () => {
  const result = generator.generateCommand({
    version: "v0.3.1",
    protocol: "hysteria2",
    certMode: "acme-http",
  });

  assert.equal(result.command, "");
  assert.match(result.errors.join(" "), /域名/);
  assert.match(result.errors.join(" "), /邮箱/);
});

test("rejects ECH with self-signed certificates", () => {
  const result = generator.generateCommand({
    version: "v0.3.1",
    protocol: "hysteria2",
    certMode: "self-signed",
    echMode: "enable",
    echPublicName: "cloudflare-ech.com",
  });

  assert.equal(result.command, "");
  assert.match(result.errors.join(" "), /不能与自签名证书组合/);
});

test("generates fallback and hop parameters", () => {
  const result = generator.generateCommand({
    version: "v0.3.1",
    protocol: "hysteria2",
    certMode: "self-signed",
    fallbackMode: "enable",
    fallbackPort: "8443",
    hopPorts: "20000-20100",
  });

  assert.deepEqual(Array.from(result.errors), []);
  assert.match(result.command, /--hysteria-fallback 'salamander'/);
  assert.match(result.command, /--hysteria-fallback-port '8443'/);
  assert.match(result.command, /--hysteria-hop-ports '20000-20100'/);
});

test("rejects oversized hop ranges", () => {
  const result = generator.generateCommand({
    version: "v0.3.1",
    protocol: "hysteria2",
    certMode: "self-signed",
    fallbackMode: "enable",
    hopPorts: "10000-11000",
  });

  assert.equal(result.command, "");
  assert.match(result.errors.join(" "), /最多包含 1000/);
});

test("enforces parity with install.sh on domains, hosts, ports, and conflicts", () => {
  const sameHop = generator.generateCommand({
    version: "v0.3.1",
    protocol: "hysteria2",
    certMode: "self-signed",
    fallbackMode: "enable",
    hopPorts: "20000-20000",
  });
  assert.equal(sameHop.command, "");
  assert.match(sameHop.errors.join(" "), /起始小于结束/);

  const singleLabel = generator.generateCommand({
    version: "v0.3.1",
    protocol: "reality",
    realityTarget: "localhost:443",
    realitySni: "localhost",
  });
  assert.equal(singleLabel.command, "");
  assert.match(singleLabel.errors.join(" "), /Reality SNI/);

  const localAcme = generator.generateCommand({
    version: "v0.3.1",
    protocol: "hysteria2",
    certMode: "acme-http",
    hysteriaDomain: "xiao.local",
    acmeEmail: "admin@example.com",
  });
  assert.equal(localAcme.command, "");
  assert.match(localAcme.errors.join(" "), /\.local/);

  const portConflicts = generator.generateCommand({
    version: "v0.3.1",
    protocol: "hysteria2",
    certMode: "self-signed",
    hysteriaPort: "8443",
    fallbackMode: "enable",
    fallbackPort: "8443",
    hopPorts: "8400-8500",
  });
  assert.equal(portConflicts.command, "");
  assert.match(portConflicts.errors.join(" "), /不能使用相同 UDP 端口/);
  assert.match(portConflicts.errors.join(" "), /不能包含 Hysteria2 主端口/);

  const hostWithPort = generator.generateCommand({
    version: "v0.3.1",
    protocol: "reality",
    serverHost: "1.2.3.4:443",
  });
  assert.equal(hostWithPort.command, "");
  assert.match(hostWithPort.errors.join(" "), /服务器地址/);

  const leadingZeroPort = generator.generateCommand({
    version: "v0.3.1",
    protocol: "hysteria2",
    certMode: "self-signed",
    hysteriaPort: "0443",
  });
  assert.equal(leadingZeroPort.command, "");
  assert.match(leadingZeroPort.errors.join(" "), /1–65535/);
});

test("supports structured singleLine command output", () => {
  const result = generator.generateCommand(
    { version: "v0.3.1", protocol: "reality", serverHost: "node.example.com" },
    { singleLine: true }
  );
  assert.deepEqual(Array.from(result.errors), []);
  assert.ok(!result.command.includes("\n"));
  assert.match(result.command, /--server-host 'node\.example\.com'/);
});

test("generates default interactive sb-cf.sh command without secrets", () => {
  const result = generator.generateSbCfCommand({});
  assert.deepEqual(Array.from(result.errors), []);
  assert.match(result.command, /topxiao\/node-installer\/main\/sb-cf\.sh/);
  assert.match(result.command, /sudo bash$/);
  assert.doesNotMatch(result.command, /CF_API_TOKEN/);
});

test("generates sb-cf.sh env-placeholder command with proper sudo env placement", () => {
  const multi = generator.generateSbCfCommand({
    credentialMode: "env-placeholder",
    domain: "HTTPS://Node1.Example.COM/",
    argoMode: "enable",
    argoDomain: "argo-node1.example.com",
    argoCdnHost: "104.16.1.1",
    realitySni: "www.intel.com",
    fail2ban: true,
  });
  assert.deepEqual(Array.from(multi.errors), []);
  assert.match(multi.command, /sudo CF_ACCOUNT_ID='<YOUR_CF_ACCOUNT_ID>'/);
  assert.match(multi.command, /CF_API_TOKEN='<YOUR_CF_API_TOKEN>'/);
  assert.match(multi.command, /--domain 'node1\.example\.com'/);
  assert.match(multi.command, /--argo\b/);
  assert.match(multi.command, /--argo-domain 'argo-node1\.example\.com'/);
  assert.match(multi.command, /--argo-cdn-host '104\.16\.1\.1'/);
  assert.match(multi.command, /--reality-sni 'www\.intel\.com'/);
  assert.match(multi.command, /--fail2ban\b/);

  const single = generator.generateSbCfCommand(
    {
      credentialMode: "env-placeholder",
      domain: "node1.example.com",
      argoMode: "disable",
      optimize: false,
      vmessNoTls: true,
      keepFirewall: true,
      skipDns: true,
      forceCert: true,
    },
    { singleLine: true }
  );
  assert.deepEqual(Array.from(single.errors), []);
  assert.ok(!single.command.includes("\n"));
  assert.match(single.command, /\| sudo CF_ACCOUNT_ID='<YOUR_CF_ACCOUNT_ID>' CF_API_TOKEN='<YOUR_CF_API_TOKEN>' bash -s -- /);
  assert.match(single.command, /--no-argo/);
  assert.match(single.command, /--no-optimize/);
  assert.match(single.command, /--vmess-no-tls/);
  assert.match(single.command, /--keep-firewall/);
  assert.match(single.command, /--skip-dns/);
  assert.match(single.command, /--force-cert/);
});

test("validates sb-cf.sh domain wildcards, Argo domain conflicts, and inactive field omission", () => {
  const wildcard = generator.generateSbCfCommand({ domain: "*.example.com" });
  assert.equal(wildcard.command, "");
  assert.match(wildcard.errors.join(" "), /不支持泛域名/);

  const sameArgo = generator.generateSbCfCommand({
    domain: "node1.example.com",
    argoMode: "enable",
    argoDomain: "node1.example.com",
  });
  assert.equal(sameArgo.command, "");
  assert.match(sameArgo.errors.join(" "), /不能与主域名相同/);

  const disabledArgo = generator.generateSbCfCommand({
    domain: "node1.example.com",
    argoMode: "disable",
    argoDomain: "node1.example.com",
    argoCdnHost: "bad host with spaces",
  });
  assert.deepEqual(Array.from(disabledArgo.errors), []);
  assert.doesNotMatch(disabledArgo.command, /--argo-domain|--argo-cdn-host/);

  const badEmail = generator.generateSbCfCommand({
    domain: "node1.example.com",
    acmeEmail: "not-an-email",
    timezone: "Asia/Shanghai; rm -rf /",
  });
  assert.equal(badEmail.command, "");
  assert.match(badEmail.errors.join(" "), /邮箱/);
  assert.match(badEmail.errors.join(" "), /时区/);
});

test("sb-cf.sh defaults to random ports and emits 443 flags only when checked", () => {
  const defaultRes = generator.generateSbCfCommand({ domain: "node1.example.com" });
  assert.deepEqual(Array.from(defaultRes.errors), []);
  assert.doesNotMatch(defaultRes.command, /--reality-port|--hy2-port/);

  const both443 = generator.generateSbCfCommand({
    domain: "node1.example.com",
    realityPort443: true,
    hy2Port443: true,
  });
  assert.deepEqual(Array.from(both443.errors), []);
  assert.match(both443.command, /--reality-port '443'/);
  assert.match(both443.command, /--hy2-port '443'/);
});

test("sb-cf.sh validates and emits --ssh-pubkey and --ssh-keep-password flags", () => {
  const pubkey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILDvBopJGV/QStCDi5tnslttHBxy7YBs38QoTWMULmnC";

  const emptyKey = generator.generateSbCfCommand({
    domain: "node1.example.com",
    sshKeepPassword: true,
  });
  assert.deepEqual(Array.from(emptyKey.errors), []);
  assert.doesNotMatch(emptyKey.command, /--ssh-pubkey|--ssh-keep-password/);

  const keyOnly = generator.generateSbCfCommand({
    domain: "node1.example.com",
    sshPubkey: pubkey,
  });
  assert.deepEqual(Array.from(keyOnly.errors), []);
  assert.match(keyOnly.command, /--ssh-pubkey 'ssh-ed25519 AAAA/);
  assert.doesNotMatch(keyOnly.command, /--ssh-keep-password/);

  const keepPwd = generator.generateSbCfCommand({
    domain: "node1.example.com",
    sshPubkey: pubkey,
    sshKeepPassword: true,
  });
  assert.deepEqual(Array.from(keepPwd.errors), []);
  assert.match(keepPwd.command, /--ssh-pubkey 'ssh-ed25519 AAAA/);
  assert.match(keepPwd.command, /--ssh-keep-password/);

  const badKey = generator.generateSbCfCommand({
    domain: "node1.example.com",
    sshPubkey: "not-a-ssh-key",
  });
  assert.equal(badKey.command, "");
  assert.match(badKey.errors.join(" "), /SSH 公钥/);
});

test("sb-cf.sh emits --ufw and omits redundant --keep-firewall when ufw is enabled", () => {
  const ufwOnly = generator.generateSbCfCommand({
    domain: "node1.example.com",
    ufw: true,
    keepFirewall: true,
  });
  assert.deepEqual(Array.from(ufwOnly.errors), []);
  assert.match(ufwOnly.command, /--ufw/);
  assert.doesNotMatch(ufwOnly.command, /--keep-firewall/);
});
