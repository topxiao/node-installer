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

test("defaults to the first release that supports protocol selection", () => {
  const result = generator.generateCommand({
    protocol: "all",
    certMode: "self-signed",
  });

  assert.deepEqual(Array.from(result.errors), []);
  assert.equal(result.config.version, "v0.3.0");
  assert.match(result.command, /node-installer\/v0\.3\.0\/install\.sh/);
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
    version: "v0.3.0",
    protocol: "all",
    certMode: "self-signed",
  });

  assert.deepEqual(Array.from(result.errors), []);
  assert.match(result.command, /topxiao\/node-installer\/v0\.3\.0\/install\.sh/);
  assert.match(result.command, /--protocol 'all'/);
  assert.match(result.command, /--hysteria-cert-mode 'self-signed'/);
  assert.match(result.command, /sudo bash -s -- install/);
});

test("omits hidden protocol options", () => {
  const result = generator.generateCommand({
    version: "v0.3.0",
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
    version: "v0.3.0",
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
    version: "v0.3.0",
    protocol: "reality",
    realityTarget: "www.example.com:443",
  });

  assert.equal(result.command, "");
  assert.match(result.errors.join(" "), /必须同时填写/);
});

test("requires domain and email for ACME", () => {
  const result = generator.generateCommand({
    version: "v0.3.0",
    protocol: "hysteria2",
    certMode: "acme-http",
  });

  assert.equal(result.command, "");
  assert.match(result.errors.join(" "), /域名/);
  assert.match(result.errors.join(" "), /邮箱/);
});

test("rejects ECH with self-signed certificates", () => {
  const result = generator.generateCommand({
    version: "v0.3.0",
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
    version: "v0.3.0",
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
    version: "v0.3.0",
    protocol: "hysteria2",
    certMode: "self-signed",
    fallbackMode: "enable",
    hopPorts: "10000-11000",
  });

  assert.equal(result.command, "");
  assert.match(result.errors.join(" "), /最多包含 1000/);
});
