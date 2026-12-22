(function exposeNodeConverter(globalObject) {
  "use strict";

  const SUPPORTED_SCHEMES = /^(vless|hy2|hysteria2|tuic|anytls|vmess|trojan|ss):\/\//i;
  const CDN = "https://fastly.jsdelivr.net/gh/MetaCubeX/meta-rules-dat";
  const ICON_BASE = "https://fastly.jsdelivr.net/gh/Koolson/Qure@master/IconSet/Color";

  const DEFAULT_DIRECT_PROCESSES = [
    "EasyConnect", "SangforPromoteService", "ECAgent", "ECAgentProxy", "EasyMonitor",
    "qbittorrent", "Transmission", "Motrix", "aria2c", "Thunder",
  ];

  function decodeBase64Utf8(str) {
    const clean = String(str).trim().replace(/-/g, "+").replace(/_/g, "/").replace(/\s+/g, "");
    const padded = clean + "=".repeat((4 - (clean.length % 4)) % 4);
    const binary = globalObject.atob(padded);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
    return new globalObject.TextDecoder("utf-8").decode(bytes);
  }

  function encodeBase64Utf8(str) {
    const bytes = new globalObject.TextEncoder().encode(String(str));
    let binary = "";
    for (let i = 0; i < bytes.length; i += 1) binary += String.fromCharCode(bytes[i]);
    return globalObject.btoa(binary);
  }

  function safeDecodeURI(value) {
    if (!value) return "";
    try {
      return decodeURIComponent(value);
    } catch {
      return value;
    }
  }

  function parseQueryParams(queryStr) {
    const map = new Map();
    if (!queryStr) return map;
    for (const part of queryStr.split("&")) {
      if (!part) continue;
      const eqIdx = part.indexOf("=");
      const rawKey = eqIdx >= 0 ? part.slice(0, eqIdx) : part;
      const rawVal = eqIdx >= 0 ? part.slice(eqIdx + 1) : "";
      const key = safeDecodeURI(rawKey);
      if (key && !map.has(key)) {
        map.set(key, safeDecodeURI(rawVal));
      }
    }
    return map;
  }

  function isValidPort(port) {
    return Number.isInteger(port) && port >= 1 && port <= 65535;
  }

  function parseMultiPortSpec(rawSpec) {
    const normalized = String(rawSpec || "").trim().replace(/:/g, "-");
    if (!normalized) return null;
    const segments = normalized.split(",").map((s) => s.trim()).filter(Boolean);
    if (!segments.length) return null;
    let firstPort = null;
    for (const seg of segments) {
      const rangeMatch = seg.match(/^([1-9][0-9]*)-([1-9][0-9]*)$/);
      if (rangeMatch) {
        const start = Number(rangeMatch[1]);
        const end = Number(rangeMatch[2]);
        if (!isValidPort(start) || !isValidPort(end) || start > end) return null;
        if (firstPort === null) firstPort = start;
      } else if (/^[1-9][0-9]*$/.test(seg)) {
        const p = Number(seg);
        if (!isValidPort(p)) return null;
        if (firstPort === null) firstPort = p;
      } else {
        return null;
      }
    }
    return { firstPort, ports: segments.join(",") };
  }

  function isValidIpv4(value) {
    const parts = value.split(".");
    if (parts.length !== 4) return false;
    return parts.every((part) => /^(?:0|[1-9][0-9]{0,2})$/.test(part) && Number(part) <= 255);
  }

  function isValidIpv6(value) {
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
        if (i !== groups.length - 1 || !isValidIpv4(group)) return false;
        units += 2;
      } else {
        if (!/^[0-9A-Fa-f]{1,4}$/.test(group)) return false;
        units += 1;
      }
    }
    return doubleCount === 1 ? units < 8 : units === 8;
  }

  function isValidDomain(value) {
    return (
      value.length <= 253 &&
      /^(?=.{1,253}$)(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$/.test(
        value
      )
    );
  }

  function isValidCidr(value) {
    const slashIdx = value.indexOf("/");
    if (slashIdx <= 0 || value.indexOf("/", slashIdx + 1) >= 0) return false;
    const ip = value.slice(0, slashIdx);
    const prefixStr = value.slice(slashIdx + 1);
    if (!/^(?:0|[1-9][0-9]*)$/.test(prefixStr)) return false;
    const prefix = Number(prefixStr);
    if (isValidIpv4(ip)) return prefix >= 0 && prefix <= 32;
    if (isValidIpv6(ip)) return prefix >= 0 && prefix <= 128;
    return false;
  }

  function parseBool(value) {
    return value === "1" || value === "true" || value === true || value === 1;
  }

  function splitCsv(value) {
    if (!value) return [];
    return String(value).split(/[,，\n]/).map((item) => item.trim()).filter(Boolean);
  }

  function parseHostPort(hostport) {
    if (hostport.startsWith("[")) {
      const closeIdx = hostport.indexOf("]");
      if (closeIdx < 0) throw new Error("IPv6 地址缺少 ]");
      return [hostport.slice(1, closeIdx), hostport.slice(closeIdx + 1).replace(/^:/, "")];
    }
    const colonIdx = hostport.lastIndexOf(":");
    if (colonIdx < 0) throw new Error("缺少端口");
    return [hostport.slice(0, colonIdx), hostport.slice(colonIdx + 1)];
  }

  function parseNodeUrl(raw, { allowPortRange = false } = {}) {
    const schemeEnd = raw.indexOf("://");
    if (schemeEnd < 0) throw new Error("缺少协议前缀");
    const scheme = raw.slice(0, schemeEnd).toLowerCase();
    let rest = raw.slice(schemeEnd + 3);

    let hash = "";
    const hashIdx = rest.indexOf("#");
    if (hashIdx >= 0) {
      hash = safeDecodeURI(rest.slice(hashIdx + 1)).trim();
      rest = rest.slice(0, hashIdx);
    }

    let queryStr = "";
    const qIdx = rest.indexOf("?");
    if (qIdx >= 0) {
      queryStr = rest.slice(qIdx + 1);
      rest = rest.slice(0, qIdx);
    }

    const slashIdx = rest.indexOf("/");
    if (slashIdx >= 0) rest = rest.slice(0, slashIdx);

    const atIdx = rest.lastIndexOf("@");
    if (atIdx < 0) throw new Error("缺少 @ 分隔的认证或主机信息");
    const userinfo = rest.slice(0, atIdx);
    const [host, portStr] = parseHostPort(rest.slice(atIdx + 1));

    if (!host) throw new Error("服务器地址为空");
    let port = Number(portStr);
    let authorityPorts = "";
    if (!/^[1-9][0-9]*$/.test(portStr) || !isValidPort(port)) {
      if (allowPortRange) {
        const parsedMulti = parseMultiPortSpec(portStr);
        if (parsedMulti) {
          port = parsedMulti.firstPort;
          authorityPorts = parsedMulti.ports;
        } else {
          throw new Error(`端口或端口范围无效: ${portStr}`);
        }
      } else {
        throw new Error(`端口无效: ${portStr}`);
      }
    }

    return {
      scheme,
      userinfo,
      host,
      port,
      authorityPorts,
      params: parseQueryParams(queryStr),
      hash,
    };
  }

  function buildWsOpts(rawPath, host, isHttpUpgrade) {
    let path = rawPath || "/";
    let maxEarlyData;
    const edMatch = path.match(/([?&])ed=(\d+)(?:&|$)/);
    if (edMatch) {
      maxEarlyData = Number(edMatch[2]);
      path = path.replace(/([?&])ed=\d+(&?)/, (_, p1, p2) => (p1 === "?" && p2 ? "?" : p2 ? p1 : ""));
      if (!path) path = "/";
    }
    const opts = { path };
    if (host) opts.headers = { Host: host };
    if (maxEarlyData) {
      opts["max-early-data"] = maxEarlyData;
      opts["early-data-header-name"] = "Sec-WebSocket-Protocol";
    }
    if (isHttpUpgrade) opts["v2ray-http-upgrade"] = true;
    return opts;
  }

  function applyTransport(node, netType, opts) {
    const net = (netType || "tcp").toLowerCase();
    if (net === "ws" || net === "httpupgrade") {
      node.network = "ws";
      node["ws-opts"] = buildWsOpts(opts.path, opts.host, net === "httpupgrade");
    } else if (net === "grpc") {
      node.network = "grpc";
      if (opts.serviceName) node["grpc-opts"] = { "grpc-service-name": opts.serviceName };
    } else if (net === "h2") {
      node.network = "h2";
      const h2 = {};
      const hosts = splitCsv(opts.host);
      if (hosts.length) h2.host = hosts;
      if (opts.path) h2.path = opts.path;
      if (Object.keys(h2).length) node["h2-opts"] = h2;
    } else if (net === "http" || (net === "tcp" && (opts.headerType || "").toLowerCase() === "http")) {
      node.network = "http";
      const httpOpts = { path: [opts.path || "/"] };
      const hosts = splitCsv(opts.host);
      if (hosts.length) httpOpts.headers = { Host: hosts };
      node["http-opts"] = httpOpts;
    } else if (net && net !== "tcp" && net !== "raw") {
      node.network = net;
    }
  }

  function parseVless(raw) {
    const { userinfo, host, port, params, hash } = parseNodeUrl(raw);
    const uuid = safeDecodeURI(userinfo);
    if (!uuid) throw new Error("VLESS 缺少 UUID");

    const security = (params.get("security") || "none").toLowerCase();
    const sni = params.get("sni") || params.get("peer") || "";
    const fp = params.get("fp") || "";
    const flow = params.get("flow") || "";
    const alpn = splitCsv(params.get("alpn"));
    const insecure = parseBool(params.get("allowInsecure")) || parseBool(params.get("insecure"));

    const node = { name: hash || `VLESS-${host}:${port}`, type: "vless", server: host, port, uuid };
    if (flow) node.flow = flow;
    if (security === "tls" || security === "reality") {
      node.tls = true;
      if (sni) node.servername = sni;
      if (fp) node["client-fingerprint"] = fp;
      if (alpn.length) node.alpn = alpn;
      if (insecure) node["skip-cert-verify"] = true;
    }
    if (security === "reality") {
      const pbk = params.get("pbk") || "";
      const sid = params.get("sid") || "";
      if (!pbk) throw new Error("VLESS Reality 缺少公钥 pbk");
      const realityOpts = { "public-key": pbk };
      if (sid) realityOpts["short-id"] = String(sid);
      node["reality-opts"] = realityOpts;
    }
    const packetEncoding = params.get("packetEncoding");
    if (packetEncoding) node["packet-encoding"] = packetEncoding;

    applyTransport(node, params.get("type") || "tcp", {
      path: params.get("path") || "",
      host: params.get("host") || "",
      serviceName: params.get("serviceName") || params.get("path") || "",
      headerType: params.get("headerType") || "",
    });
    return node;
  }

  function parseHysteria2(raw) {
    const { userinfo, host, port, authorityPorts, params, hash } = parseNodeUrl(raw, { allowPortRange: true });
    const password = safeDecodeURI(userinfo);
    if (!password) throw new Error("Hysteria2 缺少密码");

    const node = { name: hash || `Hy2-${host}:${port}`, type: "hysteria2", server: host, port, password };
    const mport = params.get("mport");
    if (mport) {
      const parsedMport = parseMultiPortSpec(mport);
      if (!parsedMport) throw new Error(`Hysteria2 mport 无效: ${mport}`);
      node.ports = parsedMport.ports;
    } else if (authorityPorts) {
      node.ports = authorityPorts;
    }
    const sni = params.get("sni") || params.get("peer") || "";
    if (sni) node.sni = sni;
    const alpn = splitCsv(params.get("alpn"));
    if (alpn.length) node.alpn = alpn;
    const obfs = params.get("obfs");
    if (obfs && obfs.toLowerCase() !== "none") {
      node.obfs = obfs;
      const obfsPass = params.get("obfs-password");
      if (obfsPass) node["obfs-password"] = obfsPass;
    }
    const pin = params.get("pinSHA256");
    if (pin) node.fingerprint = pin;
    const ech = params.get("ech");
    if (ech) node["ech-opts"] = { enable: true, config: ech };
    if (params.get("up")) node.up = params.get("up");
    if (params.get("down")) node.down = params.get("down");
    if (parseBool(params.get("insecure")) || parseBool(params.get("allowInsecure"))) {
      node["skip-cert-verify"] = true;
    }
    return node;
  }

  function parseTuic(raw) {
    const { userinfo, host, port, params, hash } = parseNodeUrl(raw);
    const colonIdx = userinfo.indexOf(":");
    if (colonIdx < 0) throw new Error("TUIC v5 需要 uuid:password 格式");
    const uuid = safeDecodeURI(userinfo.slice(0, colonIdx));
    const password = safeDecodeURI(userinfo.slice(colonIdx + 1));
    if (!uuid || !password) throw new Error("TUIC v5 缺少 uuid 或 password");
    const node = {
      name: hash || `TUIC-${host}:${port}`,
      type: "tuic",
      server: host,
      port,
      uuid,
      password,
    };
    if (params.get("sni")) node.sni = params.get("sni");
    const alpn = splitCsv(params.get("alpn"));
    if (alpn.length) node.alpn = alpn;
    if (params.get("congestion_control")) node["congestion-controller"] = params.get("congestion_control");
    if (params.get("udp_relay_mode")) node["udp-relay-mode"] = params.get("udp_relay_mode");
    if (parseBool(params.get("reduce_rtt"))) node["reduce-rtt"] = true;
    if (parseBool(params.get("disable_sni"))) node["disable-sni"] = true;
    if (
      parseBool(params.get("allow_insecure")) ||
      parseBool(params.get("insecure")) ||
      parseBool(params.get("allowInsecure"))
    ) {
      node["skip-cert-verify"] = true;
    }
    return node;
  }

  function parseAnytls(raw) {
    const { userinfo, host, port, params, hash } = parseNodeUrl(raw);
    const password = safeDecodeURI(userinfo);
    if (!password) throw new Error("AnyTLS 缺少密码");

    const node = { name: hash || `AnyTLS-${host}:${port}`, type: "anytls", server: host, port, password };
    const sni = params.get("sni") || params.get("peer") || "";
    if (sni) node.sni = sni;
    if (params.get("fp")) node["client-fingerprint"] = params.get("fp");
    const alpn = splitCsv(params.get("alpn"));
    if (alpn.length) node.alpn = alpn;
    if (parseBool(params.get("insecure")) || parseBool(params.get("allowInsecure"))) {
      node["skip-cert-verify"] = true;
    }
    const checkInterval = Number(params.get("idle_session_check_interval"));
    if (Number.isInteger(checkInterval) && checkInterval > 0) node["idle-session-check-interval"] = checkInterval;
    const idleTimeout = Number(params.get("idle_session_timeout"));
    if (Number.isInteger(idleTimeout) && idleTimeout > 0) node["idle-session-timeout"] = idleTimeout;
    const minIdle = Number(params.get("min_idle_session"));
    if (Number.isInteger(minIdle) && minIdle > 0) node["min-idle-session"] = minIdle;
    return node;
  }

  function parseVmess(raw) {
    const body = raw.slice("vmess://".length).trim();
    let data;
    try {
      data = JSON.parse(decodeBase64Utf8(body));
    } catch {
      throw new Error("VMess Base64/JSON 解码失败");
    }
    if (!data || typeof data !== "object" || Array.isArray(data)) {
      throw new Error("VMess JSON 结构无效");
    }
    const server = String(data.add || "").trim();
    const port = Number(data.port);
    const uuid = String(data.id || "").trim();
    if (!server || !isValidPort(port) || !uuid) {
      throw new Error("VMess 缺少有效的 add/port/id 字段");
    }

    const isTls = String(data.tls || "").toLowerCase() === "tls";
    const host = String(data.host || "").trim();
    const sni = String(data.sni || "").trim();
    const parsedAid = Number(data.aid ?? 0);
    const alterId = Number.isInteger(parsedAid) && parsedAid >= 0 ? parsedAid : 0;
    const node = {
      name: String(data.ps || "").trim() || `VMess-${server}:${port}`,
      type: "vmess",
      server,
      port,
      uuid,
      alterId,
      cipher: String(data.scy || data.security || "auto"),
    };

    if (isTls) {
      node.tls = true;
      if (sni || host) node.servername = sni || host;
      if (data.fp) node["client-fingerprint"] = String(data.fp);
      const alpn = splitCsv(data.alpn);
      if (alpn.length) node.alpn = alpn;
      if (parseBool(data.allowInsecure) || parseBool(data.insecure)) {
        node["skip-cert-verify"] = true;
      }
    }

    applyTransport(node, data.net || "tcp", {
      path: String(data.path || ""),
      host,
      serviceName: String(data.path || ""),
      headerType: String(data.type || ""),
    });
    return node;
  }

  function parseTrojan(raw) {
    const { userinfo, host, port, params, hash } = parseNodeUrl(raw);
    const password = safeDecodeURI(userinfo);
    if (!password) throw new Error("Trojan 缺少密码");

    const node = { name: hash || `Trojan-${host}:${port}`, type: "trojan", server: host, port, password };
    const sni = params.get("sni") || params.get("peer") || "";
    if (sni) node.sni = sni;
    if (params.get("fp")) node["client-fingerprint"] = params.get("fp");
    const alpn = splitCsv(params.get("alpn"));
    if (alpn.length) node.alpn = alpn;
    if (parseBool(params.get("allowInsecure")) || parseBool(params.get("insecure"))) {
      node["skip-cert-verify"] = true;
    }
    applyTransport(node, params.get("type") || "tcp", {
      path: params.get("path") || "",
      host: params.get("host") || "",
      serviceName: params.get("serviceName") || "",
      headerType: params.get("headerType") || "",
    });
    return node;
  }

  function parseSs(raw) {
    let rest = raw.slice("ss://".length).trim();
    let hash = "";
    const hashIdx = rest.indexOf("#");
    if (hashIdx >= 0) {
      hash = safeDecodeURI(rest.slice(hashIdx + 1)).trim();
      rest = rest.slice(0, hashIdx);
    }
    let queryStr = "";
    const qIdx = rest.indexOf("?");
    if (qIdx >= 0) {
      queryStr = rest.slice(qIdx + 1);
      rest = rest.slice(0, qIdx);
    }
    rest = rest.replace(/\/$/, "");

    let cipher = "";
    let password = "";
    let server = "";
    let portStr = "";

    if (rest.includes("@")) {
      const atIdx = rest.lastIndexOf("@");
      const credPart = rest.slice(0, atIdx);
      const uriDecoded = safeDecodeURI(credPart);
      const decodedCred = uriDecoded.includes(":") ? uriDecoded : decodeBase64Utf8(credPart);
      const cIdx = decodedCred.indexOf(":");
      if (cIdx < 0) throw new Error("SS 认证信息格式错误");
      cipher = decodedCred.slice(0, cIdx);
      password = decodedCred.slice(cIdx + 1);
      [server, portStr] = parseHostPort(rest.slice(atIdx + 1));
    } else {
      const decoded = decodeBase64Utf8(rest);
      const atIdx = decoded.lastIndexOf("@");
      if (atIdx < 0) throw new Error("SS 链接解码失败");
      const cred = decoded.slice(0, atIdx);
      const cIdx = cred.indexOf(":");
      if (cIdx < 0) throw new Error("SS 认证信息格式错误");
      cipher = cred.slice(0, cIdx);
      password = cred.slice(cIdx + 1);
      [server, portStr] = parseHostPort(decoded.slice(atIdx + 1));
    }

    const port = Number(portStr);
    if (!server || !isValidPort(port) || !cipher) throw new Error("SS 参数不完整或端口无效");

    const node = { name: hash || `SS-${server}:${port}`, type: "ss", server, port, cipher, password };
    const params = parseQueryParams(queryStr);
    const pluginStr = params.get("plugin");
    if (pluginStr) {
      const parts = pluginStr.split(";");
      const pluginName = parts[0];
      const pOpts = Object.create(null);
      for (const kv of parts.slice(1)) {
        const eq = kv.indexOf("=");
        if (eq > 0) pOpts[kv.slice(0, eq)] = kv.slice(eq + 1);
        else if (kv) pOpts[kv] = true;
      }
      if (pluginName === "obfs-local" || pluginName === "simple-obfs") {
        node.plugin = "obfs";
        node["plugin-opts"] = {
          ...(pOpts.obfs ? { mode: pOpts.obfs } : {}),
          ...(pOpts["obfs-host"] ? { host: pOpts["obfs-host"] } : {}),
        };
      } else if (pluginName === "v2ray-plugin") {
        node.plugin = "v2ray-plugin";
        node["plugin-opts"] = {
          mode: pOpts.mode || "websocket",
          ...(pOpts.tls ? { tls: true } : {}),
          ...(pOpts.host ? { host: pOpts.host } : {}),
          ...(pOpts.path ? { path: pOpts.path } : {}),
        };
      }
    }
    return node;
  }

  function parseSingleLine(line) {
    const lower = line.toLowerCase();
    if (lower.startsWith("vless://")) return parseVless(line);
    if (lower.startsWith("hy2://") || lower.startsWith("hysteria2://")) return parseHysteria2(line);
    if (lower.startsWith("tuic://")) return parseTuic(line);
    if (lower.startsWith("anytls://")) return parseAnytls(line);
    if (lower.startsWith("vmess://")) return parseVmess(line);
    if (lower.startsWith("trojan://")) return parseTrojan(line);
    if (lower.startsWith("ss://")) return parseSs(line);
    throw new Error("不支持的协议类型");
  }

  function normalizeInputLines(rawText) {
    const trimmed = String(rawText || "").trim();
    if (!trimmed) return { lines: [], decodedSub: false };
    if (!SUPPORTED_SCHEMES.test(trimmed) && /^[A-Za-z0-9+/=_\-\r\n\s]+$/.test(trimmed)) {
      try {
        const decoded = decodeBase64Utf8(trimmed);
        if (SUPPORTED_SCHEMES.test(decoded.trim())) {
          return { lines: decoded.split(/\r?\n/).map((l) => l.trim()).filter(Boolean), decodedSub: true };
        }
      } catch {
        // fall through to line-by-line parsing
      }
    }
    return { lines: String(rawText || "").split(/\r?\n/), decodedSub: false };
  }

  function buildCompleteConfig(nodes, opts, configErrors = []) {
    const companyDomains = [];
    for (const rawDomain of splitCsv(opts.corpDomains)) {
      const cleaned = rawDomain.replace(/^(?:\+\.|\*\.)+/, "").replace(/^\.+/, "");
      if (isValidDomain(cleaned)) {
        companyDomains.push(cleaned);
      } else {
        configErrors.push(`公司内网域名格式无效，已忽略：${rawDomain}`);
      }
    }

    const intranetDns = [];
    const dnsCidrs = [];
    for (const rawDns of splitCsv(opts.corpDns)) {
      if (isValidIpv4(rawDns)) {
        intranetDns.push(rawDns);
        dnsCidrs.push(`${rawDns}/32`);
      } else if (isValidIpv6(rawDns)) {
        intranetDns.push(rawDns);
        dnsCidrs.push(`${rawDns}/128`);
      } else {
        configErrors.push(`公司内网 DNS 必须是纯 IPv4/IPv6 地址，已忽略：${rawDns}`);
      }
    }

    const intranetCidrs = [];
    for (const rawCidr of splitCsv(opts.corpCidrs)) {
      if (isValidCidr(rawCidr)) {
        intranetCidrs.push(rawCidr);
      } else {
        configErrors.push(`公司内网网段 CIDR 格式无效，已忽略：${rawCidr}`);
      }
    }

    const customRules = String(opts.customRules || "")
      .split(/\r?\n/)
      .map((r) => r.trim())
      .filter((r) => r && !r.startsWith("#"));

    const domesticDoH = ["https://223.5.5.5/dns-query", "https://doh.pub/dns-query"];
    const foreignDoH = ["https://1.1.1.1/dns-query", "https://8.8.4.4/dns-query"];
    const companyKeys = companyDomains.map((d) => `+.${d}`);
    const directProcesses = opts.includeDirectProcesses ? DEFAULT_DIRECT_PROCESSES : [];

    const ruleset = (kind, name, behavior = "domain") => ({
      type: "http",
      format: "mrs",
      behavior,
      interval: 86400,
      url: `${CDN}@meta/geo/${kind}/${name}.mrs`,
      path: `./ruleset/${kind}-${name}.mrs`,
    });

    const icon = (name) => `${ICON_BASE}/${name}.png`;
    const testOpts = {
      url: "https://www.gstatic.com/generate_204",
      "expected-status": 204,
      interval: 300,
      timeout: 3000,
      lazy: true,
    };

    const headRules = [
      ...companyDomains.map((d) => `DOMAIN-SUFFIX,${d},直连`),
      ...[...intranetCidrs, ...dnsCidrs].map((c) => `IP-CIDR,${c},直连,no-resolve`),
      ...directProcesses.map((p) => `PROCESS-NAME,${p},直连`),
    ];
    const bodyRules = [
      "RULE-SET,private,直连",
      "RULE-SET,ads,广告拦截",
      "RULE-SET,ads-extra,广告拦截",
      "RULE-SET,apple-cn,直连",
      "RULE-SET,microsoft-cn,直连",
      "RULE-SET,steam-cn,直连",
      "RULE-SET,games-cn,直连",
      "DOMAIN-SUFFIX,push.apple.com,直连",
      "AND,((NETWORK,UDP),(DST-PORT,443),(RULE-SET,proxy)),REJECT",
      "RULE-SET,ai,AI",
      "RULE-SET,youtube,流媒体",
      "RULE-SET,netflix,流媒体",
      "RULE-SET,spotify,流媒体",
      "RULE-SET,tiktok,流媒体",
      "RULE-SET,proxy,节点选择",
      "RULE-SET,cn,直连",
      "RULE-SET,ads-ip,广告拦截,no-resolve",
      "RULE-SET,telegram-ip,节点选择,no-resolve",
      "GEOIP,LAN,直连,no-resolve",
      "GEOIP,CN,直连",
      "MATCH,漏网之鱼",
    ];

    const exclude = [...intranetCidrs, ...dnsCidrs];
    const cfg = {};

    if (opts.includeBasePorts) {
      cfg["mixed-port"] = 7890;
      cfg["allow-lan"] = false;
      cfg.mode = "rule";
      cfg["log-level"] = "info";
    }

    cfg["unified-delay"] = true;
    cfg["tcp-concurrent"] = true;
    cfg["find-process-mode"] = "strict";
    cfg["geo-auto-update"] = true;
    cfg["geo-update-interval"] = 24;
    cfg["geox-url"] = {
      geoip: `${CDN}@release/geoip.dat`,
      geosite: `${CDN}@release/geosite.dat`,
      mmdb: `${CDN}@release/country.mmdb`,
    };

    cfg.dns = {
      enable: true,
      listen: "127.0.0.1:1053",
      ipv6: false,
      "respect-rules": true,
      "use-system-hosts": false,
      "enhanced-mode": "fake-ip",
      "fake-ip-range": "198.18.0.1/16",
      "fake-ip-filter": [
        "+.lan", "+.local", "+.home.arpa", "+.in-addr.arpa", "+.ip6.arpa",
        "+.msftconnecttest.com", "+.msftncsi.com",
        "localhost.ptlogin2.qq.com", "localhost.sec.qq.com", "localhost.work.weixin.qq.com",
        "time.*.com", "time.*.gov", "+.pool.ntp.org", "time.apple.com", "+.push.apple.com",
        "+.stun.*.*", "+.stun.*.*.*", "+.stun.*.*.*.*",
        ...companyKeys,
      ],
      "default-nameserver": ["223.5.5.5", "119.29.29.29"],
      nameserver: foreignDoH,
      "proxy-server-nameserver": domesticDoH,
      "direct-nameserver": domesticDoH,
      "direct-nameserver-follow-policy": true,
      "nameserver-policy": {
        "geosite:private,cn": domesticDoH,
        ...(companyKeys.length && intranetDns.length
          ? { [companyKeys.join(",")]: intranetDns }
          : {}),
      },
    };

    cfg.sniffer = {
      enable: true,
      "force-dns-mapping": true,
      "parse-pure-ip": true,
      "override-destination": false,
      sniff: {
        HTTP: { ports: [80, "8080-8880"] },
        TLS: { ports: [443, 8443] },
        QUIC: { ports: [443, 8443] },
      },
      "skip-domain": ["+.push.apple.com", ...companyKeys],
    };

    cfg.tun = {
      "strict-route": false,
      ...(exclude.length ? { "route-exclude-address": exclude } : {}),
    };

    cfg.proxies = nodes;

    cfg["proxy-groups"] = [
      { name: "节点选择", type: "select", proxies: ["自动选择"], "include-all": true, icon: icon("Proxy") },
      { ...testOpts, name: "自动选择", type: "url-test", tolerance: 50, "include-all": true, icon: icon("Auto") },
      { name: "AI", type: "select", proxies: ["节点选择", "自动选择"], "include-all": true, icon: icon("ChatGPT") },
      { name: "流媒体", type: "select", proxies: ["节点选择", "自动选择", "直连"], "include-all": true, icon: icon("Streaming") },
      { name: "广告拦截", type: "select", proxies: ["REJECT", "直连"], icon: icon("Advertising") },
      { name: "直连", type: "select", proxies: ["DIRECT", "节点选择"], icon: icon("Direct") },
      { name: "漏网之鱼", type: "select", proxies: ["节点选择", "自动选择", "直连"], icon: icon("Final") },
    ];

    const sukka = (kind, name, behavior) => ({
      type: "http",
      format: "text",
      behavior,
      interval: 43200,
      url: `https://ruleset.skk.moe/Clash/${kind}/${name}.txt`,
      path: `./ruleset/sukka-${kind}-${name}.txt`,
    });

    cfg["rule-providers"] = {
      private: ruleset("geosite", "private"),
      ads: sukka("domainset", "reject", "domain"),
      "ads-extra": sukka("non_ip", "reject", "classical"),
      "ads-ip": sukka("ip", "reject", "classical"),
      "apple-cn": ruleset("geosite", "apple-cn"),
      "microsoft-cn": ruleset("geosite", "microsoft@cn"),
      "steam-cn": ruleset("geosite", "steam@cn"),
      "games-cn": ruleset("geosite", "category-games@cn"),
      ai: ruleset("geosite", "category-ai-!cn"),
      youtube: ruleset("geosite", "youtube"),
      netflix: ruleset("geosite", "netflix"),
      spotify: ruleset("geosite", "spotify"),
      tiktok: ruleset("geosite", "tiktok"),
      proxy: ruleset("geosite", "geolocation-!cn"),
      cn: ruleset("geosite", "cn"),
      "telegram-ip": ruleset("geoip", "telegram", "ipcidr"),
    };

    const own = new Set([...headRules, ...bodyRules]);
    const filteredCustom = customRules.filter((r) => !own.has(r));
    cfg.rules = [...headRules, ...filteredCustom, ...bodyRules];
    return cfg;
  }

  const YAML_RESERVED = /^(true|false|yes|no|on|off|null|~|y|n)$/i;
  const YAML_NUMERIC = /^[-+]?(0x[0-9a-fA-F_]+|0o[0-7_]+|[0-9][0-9_]*(\.[0-9_]*)?([eE][-+]?[0-9]+)?|\.inf|\.nan)$/i;
  const YAML_CTRL_OR_DOC = /[\x00-\x1f\x7f\u2028\u2029]|^(?:---|\.\.\.)(?:\s|$)/;
  const YAML_UNSAFE_FLOW = /[:#\[\]{},&*!|>'"%@`\r\n\t]|^\s|\s$|^[-?]\s|^[-?]$|^\+/;
  const YAML_UNSAFE_BLOCK = /:\s|:$|\s#|#|[\[\]{}&*!|>'"%@`\r\n\t]|^\s|\s$|^[-?]\s|^[-?]$|^\+/;
  const YAML_UNSAFE_KEY = /[^A-Za-z0-9_.-]/;

  const ALWAYS_QUOTE_KEYS = new Set([
    "name", "password", "uuid", "short-id", "public-key", "obfs-password", "ports",
  ]);
  const BLOCK_ARRAY_KEYS = new Set([
    "fake-ip-filter", "nameserver", "proxy-server-nameserver", "direct-nameserver",
    "default-nameserver", "skip-domain", "route-exclude-address", "rules",
  ]);
  const SECTION_BREAK_KEYS = new Set([
    "dns", "sniffer", "tun", "proxies", "proxy-groups", "rule-providers", "rules",
  ]);

  function formatKey(key) {
    return YAML_UNSAFE_KEY.test(key) ? JSON.stringify(key) : key;
  }

  function formatScalar(val, { forceQuote = false, inFlow = false, allowRuleChars = false } = {}) {
    if (typeof val === "boolean") return val ? "true" : "false";
    if (typeof val === "number") return Number.isFinite(val) ? String(val) : JSON.stringify(String(val));
    if (val === null || val === undefined) return "null";
    const s = String(val);
    if (forceQuote || s === "" || YAML_RESERVED.test(s) || YAML_NUMERIC.test(s) || YAML_CTRL_OR_DOC.test(s)) {
      return JSON.stringify(s);
    }
    if (allowRuleChars) {
      if (/^[-?:,[\]{}#&*!|>'"%@`\s+]|\s$|:\s|:$|\s#|[\r\n\t]/.test(s)) {
        return JSON.stringify(s);
      }
      return s;
    }
    const re = inFlow ? YAML_UNSAFE_FLOW : YAML_UNSAFE_BLOCK;
    return re.test(s) ? JSON.stringify(s) : s;
  }

  function serializeListItem(obj, indent) {
    const pad = " ".repeat(indent);
    return Object.entries(obj)
      .map(([k, v], idx) => {
        const prefix = idx === 0 ? `${pad}- ` : `${pad}  `;
        const rendered = serializeValue(v, indent + 4, k);
        return rendered.startsWith("\n")
          ? `${prefix}${formatKey(k)}:${rendered}`
          : `${prefix}${formatKey(k)}: ${rendered}`;
      })
      .join("\n");
  }

  function serializeValue(val, indent, parentKey = "") {
    const pad = " ".repeat(indent);
    if (Array.isArray(val)) {
      if (val.length === 0) return "[]";
      const allPrimitive = val.every((x) => typeof x !== "object" || x === null);
      if (allPrimitive) {
        const useBlock = BLOCK_ARRAY_KEYS.has(parentKey) || val.length > 4;
        if (!useBlock) {
          return `[${val.map((x) => formatScalar(x, { inFlow: true })).join(", ")}]`;
        }
        const isRules = parentKey === "rules";
        return `\n${val.map((x) => `${pad}- ${formatScalar(x, { inFlow: false, allowRuleChars: isRules })}`).join("\n")}`;
      }
      const sep = parentKey === "proxies" ? "\n\n" : "\n";
      return `\n${val.map((item) => serializeListItem(item, indent)).join(sep)}`;
    }
    if (val && typeof val === "object") {
      const entries = Object.entries(val);
      if (entries.length === 0) return "{}";
      return `\n${entries
        .map(([k, v]) => {
          const rendered = serializeValue(v, indent + 2, k);
          return rendered.startsWith("\n")
            ? `${pad}${formatKey(k)}:${rendered}`
            : `${pad}${formatKey(k)}: ${rendered}`;
        })
        .join("\n")}`;
    }
    return formatScalar(val, {
      forceQuote: ALWAYS_QUOTE_KEYS.has(parentKey) || (parentKey === "server" && String(val).includes(":")),
      inFlow: false,
    });
  }

  function serializeDocument(obj) {
    const lines = [];
    for (const [k, v] of Object.entries(obj)) {
      if (lines.length && SECTION_BREAK_KEYS.has(k)) lines.push("");
      const rendered = serializeValue(v, 2, k);
      lines.push(
        rendered.startsWith("\n") ? `${formatKey(k)}:${rendered}` : `${formatKey(k)}: ${rendered}`
      );
    }
    return `${lines.join("\n")}\n`;
  }

  function convertNodes(rawText, options = {}) {
    const {
      mode = "complete",
      forceUdp = true,
      forceInsecure = false,
      dedupeNames = true,
      corpDomains = "",
      corpDns = "",
      corpCidrs = "",
      customRules = "",
      includeDirectProcesses = true,
      includeBasePorts = false,
    } = options;

    const { lines, decodedSub } = normalizeInputLines(rawText);
    const nodes = [];
    const errors = [];
    const usedNames = new Set();
    const typeCount = new Map();

    lines.forEach((rawLine, index) => {
      const line = rawLine.trim();
      if (!line || line.startsWith("#") || line.startsWith("//")) return;
      try {
        const node = parseSingleLine(line);
        if (forceUdp) node.udp = true;
        if (forceInsecure && (node.tls === true || ["hysteria2", "tuic", "anytls", "trojan"].includes(node.type))) {
          node["skip-cert-verify"] = true;
        }

        if (dedupeNames) {
          const base = node.name;
          let candidate = base;
          let suffix = 2;
          while (usedNames.has(candidate)) {
            candidate = `${base}-${suffix}`;
            suffix += 1;
          }
          usedNames.add(candidate);
          node.name = candidate;
        }

        typeCount.set(node.type, (typeCount.get(node.type) || 0) + 1);
        nodes.push(node);
      } catch (err) {
        errors.push(`第 ${index + 1} 行：${err.message || err}`);
      }
    });

    let yaml = "";
    let configObj = null;
    if (nodes.length) {
      if (mode === "complete") {
        configObj = buildCompleteConfig(nodes, {
          corpDomains,
          corpDns,
          corpCidrs,
          customRules,
          includeDirectProcesses,
          includeBasePorts,
        }, errors);
        yaml = serializeDocument(configObj);
      } else if (mode === "shell") {
        configObj = { proxies: nodes, "proxy-groups": [], rules: [] };
        yaml = serializeDocument(configObj);
      } else {
        configObj = { proxies: nodes };
        yaml = serializeDocument(configObj);
      }
    }

    return {
      nodes,
      errors,
      typeCount: Object.fromEntries(typeCount.entries()),
      decodedSub,
      yaml,
      configObj,
    };
  }

  function buildSampleInput() {
    const sampleVmess = encodeBase64Utf8(
      JSON.stringify({
        v: "2",
        ps: "VMess-WS-Argo 示例",
        add: "cdn.example.com",
        port: "443",
        id: "11111111-2222-3333-4444-555555555555",
        aid: "0",
        scy: "auto",
        net: "ws",
        type: "none",
        host: "argo.example.com",
        path: "/ws?ed=2048",
        tls: "tls",
        sni: "argo.example.com",
      })
    );
    return [
      "vless://11111111-2222-3333-4444-555555555555@1.2.3.4:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.intel.com&fp=chrome&pbk=SamplePublicKey1234567890&sid=01234567&type=tcp#VLESS-Reality",
      "hy2://sample-password@1.2.3.4:443?sni=xiao.local&insecure=1&mport=20000-20100#Hysteria2",
      "tuic://11111111-2222-3333-4444-555555555555:sample-pass@1.2.3.4:9443?congestion_control=bbr&alpn=h3&sni=node.example.com&udp_relay_mode=native#TUIC-v5",
      "anytls://sample-pass@1.2.3.4:7443?sni=node.example.com&fp=chrome#AnyTLS",
      `vmess://${sampleVmess}`,
    ].join("\n");
  }

  globalObject.XiaoNodeConverter = Object.freeze({
    convertNodes,
    buildSampleInput,
    serializeDocument,
  });
})(typeof globalThis === "undefined" ? window : globalThis);
