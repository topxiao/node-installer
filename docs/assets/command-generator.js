(function exposeCommandGenerator(globalObject) {
  "use strict";

  const repository = "topxiao/node-installer";
  const allowedVersions = new Set(["v0.2.0", "main"]);
  const allowedProtocols = new Set(["all", "reality", "hysteria2"]);
  const allowedClients = new Set(["", "shadowrocket", "v2rayn", "v2rayng", "mihomo", "sing-box", "all", "skip"]);

  function shellQuote(value) {
    return `'${String(value).replaceAll("'", `'\\''`)}'`;
  }

  function hasLineBreak(value) {
    return /[\r\n]/.test(value);
  }

  function isDomain(value) {
    return value.length <= 253 && /^(?=.{1,253}$)(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)*[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$/.test(value);
  }

  function isServerHost(value) {
    return value.length <= 253 && !hasLineBreak(value) && !/[\s/@?#]/.test(value) && !value.includes("://");
  }

  function isPort(value) {
    if (!/^\d+$/.test(value)) return false;
    const port = Number(value);
    return port >= 1 && port <= 65535;
  }

  function isRealityTarget(value) {
    const match = value.match(/^(?:\[[0-9a-fA-F:]+\]|[a-zA-Z0-9.-]+):(\d+)$/);
    return Boolean(match && isPort(match[1]));
  }

  function isHttpsUrl(value) {
    try {
      const url = new URL(value);
      return url.protocol === "https:" && !url.username && !url.password;
    } catch {
      return false;
    }
  }

  function isAbsolutePath(value) {
    return value.startsWith("/") && !hasLineBreak(value) && !value.includes("\0");
  }

  function validateHopPorts(value) {
    const match = value.match(/^(\d+)-(\d+)$/);
    if (!match || !isPort(match[1]) || !isPort(match[2])) return false;
    const start = Number(match[1]);
    const end = Number(match[2]);
    return end >= start && end - start + 1 <= 1000;
  }

  function normalizeConfig(input) {
    return {
      version: String(input.version || "v0.2.0").trim(),
      protocol: String(input.protocol || "all").trim(),
      serverHost: String(input.serverHost || "").trim(),
      client: String(input.client || "").trim(),
      realityTarget: String(input.realityTarget || "").trim(),
      realitySni: String(input.realitySni || "").trim(),
      hysteriaDomain: String(input.hysteriaDomain || "").trim(),
      hysteriaPort: String(input.hysteriaPort || "").trim(),
      certMode: String(input.certMode || "self-signed").trim(),
      acmeEmail: String(input.acmeEmail || "").trim(),
      certPath: String(input.certPath || "").trim(),
      keyPath: String(input.keyPath || "").trim(),
      masqueradeUrl: String(input.masqueradeUrl || "").trim(),
      echMode: String(input.echMode || "preserve").trim(),
      echPublicName: String(input.echPublicName || "").trim(),
      fallbackMode: String(input.fallbackMode || "preserve").trim(),
      fallbackPort: String(input.fallbackPort || "").trim(),
      hopPorts: String(input.hopPorts || "").trim(),
      disableHop: Boolean(input.disableHop),
      firewall: String(input.firewall || "").trim(),
      forceReplace: Boolean(input.forceReplace),
    };
  }

  function validateConfig(input) {
    const config = normalizeConfig(input);
    const errors = [];
    const usesReality = config.protocol !== "hysteria2";
    const usesHysteria = config.protocol !== "reality";

    if (!allowedVersions.has(config.version)) errors.push("脚本版本无效。");
    if (!allowedProtocols.has(config.protocol)) errors.push("安装协议无效。");
    if (!allowedClients.has(config.client)) errors.push("客户端类型无效。");
    if (config.serverHost && !isServerHost(config.serverHost)) errors.push("服务器地址格式不正确，不能包含端口、URL、路径或空格。");

    if (usesReality) {
      if (Boolean(config.realityTarget) !== Boolean(config.realitySni)) errors.push("Reality target 与 SNI 必须同时填写。");
      if (config.realityTarget && !isRealityTarget(config.realityTarget)) errors.push("Reality target 必须是 HOST:PORT，端口范围为 1–65535。");
      if (config.realitySni && !isDomain(config.realitySni)) errors.push("Reality SNI 必须是 ASCII 或 Punycode 域名。");
    }

    if (usesHysteria) {
      if (!new Set(["self-signed", "acme-http", "custom"]).has(config.certMode)) errors.push("Hysteria2 证书模式无效。");
      if (config.hysteriaDomain && !isDomain(config.hysteriaDomain)) errors.push("Hysteria2 域名格式不正确。");
      if (config.hysteriaPort && !isPort(config.hysteriaPort)) errors.push("Hysteria2 端口必须在 1–65535 之间。");
      if (["acme-http", "custom"].includes(config.certMode) && !config.hysteriaDomain) errors.push("公共或已有证书模式必须填写 Hysteria2 域名。");
      if (config.certMode === "acme-http" && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(config.acmeEmail)) errors.push("ACME HTTP-01 模式必须填写有效邮箱。");
      if (config.certMode === "custom" && (!isAbsolutePath(config.certPath) || !isAbsolutePath(config.keyPath))) errors.push("已有证书模式必须填写证书和私钥的绝对路径。");
      if (config.masqueradeUrl && !isHttpsUrl(config.masqueradeUrl)) errors.push("伪装目标必须是不含账号密码的 HTTPS URL。");
      if (!new Set(["preserve", "enable", "disable"]).has(config.echMode)) errors.push("ECH 状态无效。");
      if (config.echMode === "enable") {
        if (config.certMode === "self-signed") errors.push("ECH 不能与自签名证书组合。");
        if (!isDomain(config.echPublicName)) errors.push("启用 ECH 时必须填写有效的 public name。");
      }
      if (!new Set(["preserve", "enable", "disable"]).has(config.fallbackMode)) errors.push("备用服务状态无效。");
      if (config.fallbackMode === "enable") {
        if (config.fallbackPort && !isPort(config.fallbackPort)) errors.push("备用服务端口必须在 1–65535 之间。");
        if (config.hopPorts && !validateHopPorts(config.hopPorts)) errors.push("跳跃端口必须是有效的 START-END，且最多包含 1000 个端口。");
        if (config.hopPorts && config.disableHop) errors.push("不能同时设置跳跃端口和明确关闭端口跳跃。");
      }
    }

    return { config, errors };
  }

  function appendOption(parts, name, value) {
    if (value !== "") parts.push(name, value);
  }

  function buildArguments(config) {
    const args = ["--protocol", config.protocol];
    const usesReality = config.protocol !== "hysteria2";
    const usesHysteria = config.protocol !== "reality";

    appendOption(args, "--server-host", config.serverHost);
    appendOption(args, "--client", config.client);

    if (usesReality && config.realityTarget) {
      appendOption(args, "--reality-target", config.realityTarget);
      appendOption(args, "--reality-sni", config.realitySni);
    }

    if (usesHysteria) {
      appendOption(args, "--hysteria-domain", config.hysteriaDomain);
      appendOption(args, "--hysteria-port", config.hysteriaPort);
      appendOption(args, "--hysteria-cert-mode", config.certMode);
      if (config.certMode === "acme-http") appendOption(args, "--hysteria-acme-email", config.acmeEmail);
      if (config.certMode === "custom") {
        appendOption(args, "--hysteria-cert", config.certPath);
        appendOption(args, "--hysteria-key", config.keyPath);
      }
      appendOption(args, "--hysteria-masquerade-url", config.masqueradeUrl);
      if (config.echMode === "enable") appendOption(args, "--hysteria-ech-public-name", config.echPublicName);
      if (config.echMode === "disable") args.push("--hysteria-no-ech");
      if (config.fallbackMode === "enable") {
        args.push("--hysteria-fallback", "salamander");
        appendOption(args, "--hysteria-fallback-port", config.fallbackPort);
        appendOption(args, "--hysteria-hop-ports", config.hopPorts);
        if (config.disableHop) args.push("--no-hysteria-hop");
      }
      if (config.fallbackMode === "disable") args.push("--no-hysteria-fallback");
    }

    if (config.firewall === "manage") args.push("--manage-firewall");
    if (config.firewall === "none") args.push("--no-firewall");
    if (config.forceReplace) args.push("--force-replace");
    return args;
  }

  function formatArguments(args) {
    const lines = [];
    for (let index = 0; index < args.length; index += 1) {
      const name = args[index];
      const next = args[index + 1];
      const hasValue = next !== undefined && !next.startsWith("--");
      const rendered = hasValue ? `${name} ${shellQuote(next)}` : name;
      lines.push(`    ${rendered}${index + (hasValue ? 2 : 1) < args.length ? " \\" : ""}`);
      if (hasValue) index += 1;
    }
    return lines;
  }

  function generateCommand(input) {
    const result = validateConfig(input);
    if (result.errors.length > 0) return { ...result, command: "" };
    const sourceUrl = `https://raw.githubusercontent.com/${repository}/${result.config.version}/install.sh`;
    const args = buildArguments(result.config);
    const command = [
      "curl -fsSL --proto '=https' --tlsv1.2 \\",
      `  ${shellQuote(sourceUrl)} |`,
      "  sudo bash -s -- install \\",
      ...formatArguments(args),
    ].join("\n");
    return { ...result, command };
  }

  globalObject.XiaoCommandGenerator = Object.freeze({
    shellQuote,
    validateConfig,
    buildArguments,
    generateCommand,
  });
})(typeof globalThis === "undefined" ? window : globalThis);
