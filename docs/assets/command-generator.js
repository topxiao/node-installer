(function exposeCommandGenerator(globalObject) {
  "use strict";

  const repository = "topxiao/node-installer";
  const allowedVersions = new Set(["v0.3.1", "main"]);
  const allowedProtocols = new Set(["all", "reality", "hysteria2"]);
  const allowedClients = new Set(["", "shadowrocket", "v2rayn", "v2rayng", "mihomo", "sing-box", "all", "skip"]);

  function shellQuote(value) {
    return `'${String(value).replaceAll("'", `'\\''`)}'`;
  }

  function hasLineBreak(value) {
    return /[\r\n]/.test(value);
  }

  function isIpv4(value) {
    const parts = value.split(".");
    if (parts.length !== 4) return false;
    return parts.every((part) => /^(?:0|[1-9][0-9]{0,2})$/.test(part) && Number(part) <= 255);
  }

  function isIpv6(value) {
    if (!/^[0-9A-Fa-f:.]+$/.test(value) || value.includes(":::")) return false;
    const doubleCount = (value.match(/::/g) || []).length;
    if (doubleCount > 1) return false;
    if (value.startsWith(":") && !value.startsWith("::")) return false;
    if (value.endsWith(":") && !value.endsWith("::")) return false;
    const groups = value.split(":");
    let units = 0;
    for (let i = 0; i < groups.length; i += 1) {
      const group = groups[i];
      if (group === "") continue;
      if (group.includes(".")) {
        if (i !== groups.length - 1 || !isIpv4(group)) return false;
        units += 2;
      } else {
        if (!/^[0-9A-Fa-f]{1,4}$/.test(group)) return false;
        units += 1;
      }
    }
    return doubleCount === 1 ? units < 8 : units === 8;
  }

  function isDomain(value) {
    return (
      value.length <= 253 &&
      /^(?=.{1,253}$)(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$/.test(
        value
      )
    );
  }

  function isServerHost(value) {
    if (!value || value.length > 253 || hasLineBreak(value) || /[\s/@?#]/.test(value) || value.includes("://")) {
      return false;
    }
    if (value.startsWith("[") && value.endsWith("]")) {
      return isIpv6(value.slice(1, -1));
    }
    if (value.includes("[") || value.includes("]")) return false;
    if (value.includes(":")) return isIpv6(value);
    return isIpv4(value) || isDomain(value);
  }

  function isPort(value) {
    if (!/^[1-9][0-9]*$/.test(value)) return false;
    const port = Number(value);
    return port >= 1 && port <= 65535;
  }

  function isRealityTarget(value) {
    let host;
    let port;
    if (value.startsWith("[")) {
      const match = value.match(/^\[([0-9a-fA-F:.]+)\]:([1-9][0-9]*)$/);
      if (!match) return false;
      host = match[1];
      port = match[2];
      return isIpv6(host) && isPort(port);
    }
    const colonIdx = value.lastIndexOf(":");
    if (colonIdx <= 0 || value.indexOf(":") !== colonIdx) return false;
    host = value.slice(0, colonIdx);
    port = value.slice(colonIdx + 1);
    return (isIpv4(host) || isDomain(host)) && isPort(port);
  }

  function isHttpsUrl(value) {
    try {
      const url = new URL(value);
      return url.protocol === "https:" && !url.username && !url.password && !/\s/.test(value);
    } catch {
      return false;
    }
  }

  function isAbsolutePath(value) {
    return value.startsWith("/") && !hasLineBreak(value) && !value.includes("\0");
  }

  function parseHopPorts(value) {
    const match = value.match(/^([1-9][0-9]*)-([1-9][0-9]*)$/);
    if (!match || !isPort(match[1]) || !isPort(match[2])) return null;
    const start = Number(match[1]);
    const end = Number(match[2]);
    if (end <= start || end - start + 1 > 1000) return null;
    return { start, end };
  }

  function validateHopPorts(value) {
    return parseHopPorts(value) !== null;
  }

  function normalizeConfig(input) {
    return {
      version: String(input.version || "v0.3.1").trim(),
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
      if (config.certMode === "acme-http" && config.hysteriaDomain && config.hysteriaDomain.toLowerCase().endsWith(".local")) {
        errors.push("ACME HTTP-01 模式不能使用 .local 域名。");
      }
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
        if (config.hysteriaPort && config.fallbackPort && isPort(config.hysteriaPort) && config.hysteriaPort === config.fallbackPort) {
          errors.push("Hysteria2 主服务与备用服务不能使用相同 UDP 端口。");
        }
        const parsedHop = config.hopPorts ? parseHopPorts(config.hopPorts) : null;
        if (config.hopPorts && !parsedHop) errors.push("跳跃端口必须是有效的 START-END（起始小于结束），且最多包含 1000 个端口。");
        if (parsedHop && config.hysteriaPort && isPort(config.hysteriaPort)) {
          const mainPort = Number(config.hysteriaPort);
          if (mainPort >= parsedHop.start && mainPort <= parsedHop.end) {
            errors.push("跳跃端口范围不能包含 Hysteria2 主端口。");
          }
        }
        if (config.hopPorts && config.disableHop) errors.push("不能同时设置跳跃端口和明确关闭端口跳跃。");
      }
    }

    return { config, errors };
  }

  function appendOptionPair(pairs, name, value) {
    if (value !== "") pairs.push([name, value]);
  }

  function buildOptionPairs(config) {
    const pairs = [["--protocol", config.protocol]];
    const usesReality = config.protocol !== "hysteria2";
    const usesHysteria = config.protocol !== "reality";

    appendOptionPair(pairs, "--server-host", config.serverHost);
    appendOptionPair(pairs, "--client", config.client);

    if (usesReality && config.realityTarget) {
      appendOptionPair(pairs, "--reality-target", config.realityTarget);
      appendOptionPair(pairs, "--reality-sni", config.realitySni);
    }

    if (usesHysteria) {
      appendOptionPair(pairs, "--hysteria-domain", config.hysteriaDomain);
      appendOptionPair(pairs, "--hysteria-port", config.hysteriaPort);
      appendOptionPair(pairs, "--hysteria-cert-mode", config.certMode);
      if (config.certMode === "acme-http") appendOptionPair(pairs, "--hysteria-acme-email", config.acmeEmail);
      if (config.certMode === "custom") {
        appendOptionPair(pairs, "--hysteria-cert", config.certPath);
        appendOptionPair(pairs, "--hysteria-key", config.keyPath);
      }
      appendOptionPair(pairs, "--hysteria-masquerade-url", config.masqueradeUrl);
      if (config.echMode === "enable") appendOptionPair(pairs, "--hysteria-ech-public-name", config.echPublicName);
      if (config.echMode === "disable") pairs.push(["--hysteria-no-ech"]);
      if (config.fallbackMode === "enable") {
        pairs.push(["--hysteria-fallback", "salamander"]);
        appendOptionPair(pairs, "--hysteria-fallback-port", config.fallbackPort);
        appendOptionPair(pairs, "--hysteria-hop-ports", config.hopPorts);
        if (config.disableHop) pairs.push(["--no-hysteria-hop"]);
      }
      if (config.fallbackMode === "disable") pairs.push(["--no-hysteria-fallback"]);
    }

    if (config.firewall === "manage") pairs.push(["--manage-firewall"]);
    if (config.firewall === "none") pairs.push(["--no-firewall"]);
    if (config.forceReplace) pairs.push(["--force-replace"]);
    return pairs;
  }

  function buildArguments(config) {
    return buildOptionPairs(config).flat();
  }

  function formatOptionPairs(pairs) {
    return pairs.map((pair, index) => {
      const rendered = pair.length === 2 ? `${pair[0]} ${shellQuote(pair[1])}` : pair[0];
      return `    ${rendered}${index + 1 < pairs.length ? " \\" : ""}`;
    });
  }

  function formatOptionPairsSingleLine(pairs) {
    return pairs.map((pair) => (pair.length === 2 ? `${pair[0]} ${shellQuote(pair[1])}` : pair[0])).join(" ");
  }

  function generateCommand(input, options = {}) {
    const result = validateConfig(input);
    if (result.errors.length > 0) return { ...result, command: "", singleLineCommand: "" };
    const sourceUrl = `https://raw.githubusercontent.com/${repository}/${result.config.version}/install.sh`;
    const pairs = buildOptionPairs(result.config);
    const command = [
      "curl -fsSL --proto '=https' --tlsv1.2 \\",
      `  ${shellQuote(sourceUrl)} |`,
      "  sudo bash -s -- install \\",
      ...formatOptionPairs(pairs),
    ].join("\n");
    const singleLineCommand = `curl -fsSL --proto '=https' --tlsv1.2 ${shellQuote(sourceUrl)} | sudo bash -s -- install ${formatOptionPairsSingleLine(pairs)}`;
    return {
      ...result,
      command: options.singleLine ? singleLineCommand : command,
      singleLineCommand,
    };
  }

  globalObject.XiaoCommandGenerator = Object.freeze({
    shellQuote,
    validateConfig,
    buildArguments,
    generateCommand,
  });
})(typeof globalThis === "undefined" ? window : globalThis);
