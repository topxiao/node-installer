(function exposeCommandGenerator(globalObject) {
  "use strict";

  const repository = "topxiao/node-installer";
  const allowedVersions = new Set(["v0.3.1", "main"]);
  const allowedProtocols = new Set(["all", "reality", "hysteria2"]);
  const allowedClients = new Set(["", "shadowrocket", "v2rayn", "v2rayng", "mihomo", "sing-box", "all", "skip"]);
  const allowedSbCfIpVersions = new Set(["auto", "4", "6"]);
  const allowedSbCfArgoModes = new Set(["auto", "enable", "disable"]);
  const allowedSbCfCredentialModes = new Set(["interactive", "env-placeholder"]);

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

  function normalizeSbCfDomain(value) {
    let domain = String(value || "").trim();
    domain = domain.replace(/^https?:\/\//i, "");
    domain = domain.split("/")[0].replace(/\.+$/, "");
    return domain.toLowerCase();
  }

  function normalizeSbCfConfig(input = {}) {
    return {
      credentialMode: String(input.credentialMode || "interactive").trim(),
      domain: normalizeSbCfDomain(input.domain || ""),
      ipVersion: String(input.ipVersion || "auto").trim(),
      argoMode: String(input.argoMode || "auto").trim(),
      argoDomain: normalizeSbCfDomain(input.argoDomain || ""),
      argoCdnHost: String(input.argoCdnHost || "").trim(),
      vmessNoTls: Boolean(input.vmessNoTls),
      realityPort443: Boolean(input.realityPort443),
      hy2Port443: Boolean(input.hy2Port443),
      realitySni: normalizeSbCfDomain(input.realitySni || ""),
      acmeEmail: String(input.acmeEmail || "").trim(),
      optimize: input.optimize === undefined ? true : Boolean(input.optimize),
      timezone: String(input.timezone || "").trim(),
      fail2ban: Boolean(input.fail2ban),
      ufw: Boolean(input.ufw),
      sshPubkey: String(input.sshPubkey || "").trim(),
      sshKeepPassword: Boolean(input.sshKeepPassword),
      keepFirewall: Boolean(input.keepFirewall),
      skipDns: Boolean(input.skipDns),
      forceCert: Boolean(input.forceCert),
    };
  }

  function validateSbCfConfig(input) {
    const config = normalizeSbCfConfig(input);
    const errors = [];

    if (!allowedSbCfCredentialModes.has(config.credentialMode)) {
      errors.push("凭据填入方式无效。");
    }
    if (!allowedSbCfIpVersions.has(config.ipVersion)) {
      errors.push("IP 偏好仅支持 auto、4 或 6。");
    }
    if (!allowedSbCfArgoModes.has(config.argoMode)) {
      errors.push("Argo 隧道模式无效。");
    }

    if (config.domain) {
      if (config.domain.startsWith("*")) {
        errors.push("主域名不支持泛域名（*.xxx）：Hysteria2 / Tuic5 / Anytls 节点链接需要具体域名。");
      } else if (!isDomain(config.domain)) {
        errors.push("主域名格式不正确，请填写类似 node1.example.com 的有效域名。");
      }
    }

    if (config.argoMode !== "disable") {
      if (config.argoDomain) {
        if (config.argoDomain.startsWith("*")) {
          errors.push("Argo 域名不支持泛域名（*.xxx）。");
        } else if (!isDomain(config.argoDomain)) {
          errors.push("Argo 域名格式不正确，请填写类似 argo-node1.example.com 的有效域名。");
        } else if (config.domain && config.argoDomain === config.domain) {
          errors.push("Argo 域名不能与主域名相同：主域名必须保持灰云直连，Argo 必须使用独立子域名开小黄云。");
        }
      }
      if (config.argoCdnHost && (hasLineBreak(config.argoCdnHost) || !isServerHost(config.argoCdnHost))) {
        errors.push("Argo 优选地址必须是有效的域名、IPv4 或 IPv6，不能包含空格或端口。");
      }
    }

    if (config.realitySni) {
      if (config.realitySni.startsWith("*") || !isDomain(config.realitySni)) {
        errors.push("Reality 伪装域名必须是有效的 ASCII 或 Punycode 域名。");
      }
    }

    if (config.acmeEmail && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(config.acmeEmail)) {
      errors.push("ACME 邮箱格式不正确。");
    }

    if (config.optimize && config.timezone && !/^[A-Za-z0-9_+./-]+$/.test(config.timezone)) {
      errors.push("时区格式无效，例如 Asia/Shanghai。");
    }

    if (
      config.sshPubkey &&
      (hasLineBreak(config.sshPubkey) ||
        !/^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)\s+[A-Za-z0-9+/=]{20,}(\s+.*)?$/.test(
          config.sshPubkey
        ))
    ) {
      errors.push("SSH 公钥格式不正确，请粘贴完整的 OpenSSH 公钥（例如 ssh-ed25519 AAAA...）。");
    }

    return { config, errors };
  }

  function buildSbCfOptionPairs(config) {
    const pairs = [];
    appendOptionPair(pairs, "--domain", config.domain);
    if (config.ipVersion !== "auto") appendOptionPair(pairs, "--ip-version", config.ipVersion);

    if (config.argoMode === "enable") pairs.push(["--argo"]);
    if (config.argoMode === "disable") pairs.push(["--no-argo"]);
    if (config.argoMode !== "disable") {
      appendOptionPair(pairs, "--argo-domain", config.argoDomain);
      if (config.argoCdnHost && config.argoCdnHost !== "cloudflare-ech.com") {
        appendOptionPair(pairs, "--argo-cdn-host", config.argoCdnHost);
      }
    }

    if (config.vmessNoTls) pairs.push(["--vmess-no-tls"]);
    if (config.realityPort443) pairs.push(["--reality-port", "443"]);
    if (config.hy2Port443) pairs.push(["--hy2-port", "443"]);
    appendOptionPair(pairs, "--reality-sni", config.realitySni);
    appendOptionPair(pairs, "--email", config.acmeEmail);

    if (!config.optimize) {
      pairs.push(["--no-optimize"]);
    } else if (config.timezone && config.timezone !== "Asia/Shanghai") {
      appendOptionPair(pairs, "--timezone", config.timezone);
    }

    if (config.fail2ban) pairs.push(["--fail2ban"]);
    if (config.ufw) pairs.push(["--ufw"]);
    appendOptionPair(pairs, "--ssh-pubkey", config.sshPubkey);
    if (config.sshPubkey && config.sshKeepPassword) pairs.push(["--ssh-keep-password"]);
    if (config.keepFirewall && !config.ufw) pairs.push(["--keep-firewall"]);
    if (config.skipDns) pairs.push(["--skip-dns"]);
    if (config.forceCert) pairs.push(["--force-cert"]);
    return pairs;
  }

  function buildSbCfArguments(config) {
    return buildSbCfOptionPairs(config).flat();
  }

  function generateSbCfCommand(input, options = {}) {
    const result = validateSbCfConfig(input);
    if (result.errors.length > 0) return { ...result, command: "", singleLineCommand: "" };

    const sourceUrl = `https://raw.githubusercontent.com/${repository}/main/sb-cf.sh`;
    const pairs = buildSbCfOptionPairs(result.config);
    const useEnvPlaceholder = result.config.credentialMode === "env-placeholder";
    const envPrefix = useEnvPlaceholder
      ? "CF_ACCOUNT_ID='<YOUR_CF_ACCOUNT_ID>' CF_API_TOKEN='<YOUR_CF_API_TOKEN>' "
      : "";

    const lines = [
      "curl -fsSL --proto '=https' --tlsv1.2 \\",
      `  ${shellQuote(sourceUrl)} |`,
    ];

    if (useEnvPlaceholder) {
      lines.push(
        "  sudo CF_ACCOUNT_ID='<YOUR_CF_ACCOUNT_ID>' \\",
        "    CF_API_TOKEN='<YOUR_CF_API_TOKEN>' \\",
        pairs.length > 0 ? "    bash -s -- \\" : "    bash"
      );
    } else {
      lines.push(pairs.length > 0 ? "  sudo bash -s -- \\" : "  sudo bash");
    }

    if (pairs.length > 0) {
      lines.push(...formatOptionPairs(pairs));
    }

    const command = lines.join("\n");
    const singleLineArgs = pairs.length > 0 ? ` -s -- ${formatOptionPairsSingleLine(pairs)}` : "";
    const singleLineCommand = `curl -fsSL --proto '=https' --tlsv1.2 ${shellQuote(sourceUrl)} | sudo ${envPrefix}bash${singleLineArgs}`;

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
    validateSbCfConfig,
    buildSbCfArguments,
    generateSbCfCommand,
  });
})(typeof globalThis === "undefined" ? window : globalThis);
