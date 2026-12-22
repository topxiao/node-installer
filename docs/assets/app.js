(function initializeToolkit() {
  "use strict";

  const toast = document.querySelector("#toast");
  let toastTimer;

  function showToast(message) {
    window.clearTimeout(toastTimer);
    toast.textContent = message;
    toast.classList.add("is-visible");
    toastTimer = window.setTimeout(() => toast.classList.remove("is-visible"), 2200);
  }

  function escapeHtml(value) {
    const node = document.createElement("span");
    node.textContent = value;
    return node.innerHTML;
  }

  function highlightShell(text) {
    return String(text)
      .split("\n")
      .map((line) => {
        if (/^\s*#/.test(line)) {
          return `<span class="tok-comment">${escapeHtml(line)}</span>`;
        }
        const tokenPattern = /'(?:[^']|'\\'')*'|(?<=^|\s)[A-Z][A-Z0-9_]+=(?='|[^\s])|(?<=^|\s)(?:--[a-zA-Z0-9.-]*|-[a-zA-Z0-9]+)(?=\s|$)|(?<=^|\s)(?:curl|sudo|bash|install)(?=\s|$)|(?:\||\\$)/g;
        let out = "";
        let lastIndex = 0;
        for (const match of line.matchAll(tokenPattern)) {
          const idx = match.index;
          if (idx > lastIndex) out += escapeHtml(line.slice(lastIndex, idx));
          const token = match[0];
          let cls = "tok-punct";
          if (token.startsWith("'")) cls = "tok-string";
          else if (token.endsWith("=")) cls = "tok-key";
          else if (token.startsWith("-")) cls = "tok-flag";
          else if (token === "|" || token === "\\") cls = "tok-punct";
          else cls = "tok-cmd";
          out += `<span class="${cls}">${escapeHtml(token)}</span>`;
          lastIndex = idx + token.length;
        }
        if (lastIndex < line.length) out += escapeHtml(line.slice(lastIndex));
        return out;
      })
      .join("\n");
  }

  function highlightYamlScalar(raw) {
    const match = raw.match(/^(\s*)(.*?)(\s*)$/);
    const lead = match[1];
    const body = match[2];
    const trail = match[3];
    if (!body) return escapeHtml(raw);
    if (body === "true" || body === "false" || body === "null") {
      return `${escapeHtml(lead)}<span class="tok-bool">${escapeHtml(body)}</span>${escapeHtml(trail)}`;
    }
    if (/^-?\d+(?:\.\d+)?$/.test(body)) {
      return `${escapeHtml(lead)}<span class="tok-num">${escapeHtml(body)}</span>${escapeHtml(trail)}`;
    }
    if ((body.startsWith('"') && body.endsWith('"')) || (body.startsWith("'") && body.endsWith("'"))) {
      return `${escapeHtml(lead)}<span class="tok-string">${escapeHtml(body)}</span>${escapeHtml(trail)}`;
    }
    if (body.startsWith("[") && body.endsWith("]")) {
      return `${escapeHtml(lead)}<span class="tok-punct">[</span><span class="tok-string">${escapeHtml(body.slice(1, -1))}</span><span class="tok-punct">]</span>${escapeHtml(trail)}`;
    }
    return escapeHtml(raw);
  }

  function highlightYaml(text) {
    return String(text)
      .split("\n")
      .map((line) => {
        if (!line) return "";
        if (/^\s*#/.test(line)) {
          return `<span class="tok-comment">${escapeHtml(line)}</span>`;
        }
        const kv = line.match(/^(\s*(?:-\s+)?)("(?:[^"\\]|\\.)*"|[A-Za-z0-9_.-]+)(:)(.*)$/);
        if (kv) {
          const [, prefix, key, colon, rest] = kv;
          const renderedPrefix = prefix.replace("-", '<span class="tok-punct">-</span>');
          return `${renderedPrefix}<span class="tok-key">${escapeHtml(key)}</span><span class="tok-punct">${colon}</span>${highlightYamlScalar(rest)}`;
        }
        const listItem = line.match(/^(\s*)(-)(\s+)(.*)$/);
        if (listItem) {
          const [, indent, dash, space, item] = listItem;
          return `${escapeHtml(indent)}<span class="tok-punct">${dash}</span>${escapeHtml(space)}${highlightYamlScalar(item)}`;
        }
        return escapeHtml(line);
      })
      .join("\n");
  }

  async function copyText(text, fallbackElement, successMessage) {
    if (!text) return;
    try {
      await navigator.clipboard.writeText(text);
      showToast(successMessage);
    } catch {
      const selection = window.getSelection();
      const range = document.createRange();
      range.selectNodeContents(fallbackElement);
      selection.removeAllRanges();
      selection.addRange(range);
      showToast("无法自动复制，已选中文本，请按 Ctrl+C / Cmd+C 复制");
    }
  }

  // ── 顶部三工具 Tab + URL Hash 同步 ─────────────────────────────────────────
  const tabButtons = Array.from(document.querySelectorAll(".tool-tab"));
  const panels = {
    installer: document.querySelector("#panel-installer"),
    "sb-cf": document.querySelector("#panel-sb-cf"),
    yaml: document.querySelector("#panel-yaml"),
  };

  function resolveTabFromHash(hash) {
    if (hash === "#yaml") return "yaml";
    if (hash === "#sb-cf" || hash === "#sbcf") return "sb-cf";
    return "installer";
  }

  function setActiveTab(tabName, updateHash = true) {
    const target = Object.prototype.hasOwnProperty.call(panels, tabName) ? tabName : "installer";
    tabButtons.forEach((btn) => {
      const active = btn.dataset.tab === target;
      btn.classList.toggle("is-active", active);
      btn.setAttribute("aria-selected", String(active));
      btn.tabIndex = active ? 0 : -1;
    });
    Object.entries(panels).forEach(([key, panel]) => {
      panel.hidden = key !== target;
    });
    if (updateHash) {
      const desiredHash = `#${target}`;
      if (window.location.hash !== desiredHash) {
        window.history.replaceState(null, "", desiredHash);
      }
    }
  }

  tabButtons.forEach((btn, index) => {
    btn.addEventListener("click", () => setActiveTab(btn.dataset.tab, true));
    btn.addEventListener("keydown", (event) => {
      let nextIndex = -1;
      if (event.key === "ArrowRight") nextIndex = (index + 1) % tabButtons.length;
      else if (event.key === "ArrowLeft") nextIndex = (index - 1 + tabButtons.length) % tabButtons.length;
      else if (event.key === "Home") nextIndex = 0;
      else if (event.key === "End") nextIndex = tabButtons.length - 1;
      if (nextIndex >= 0) {
        event.preventDefault();
        tabButtons[nextIndex].focus();
        setActiveTab(tabButtons[nextIndex].dataset.tab, true);
      }
    });
  });

  window.addEventListener("hashchange", () => {
    setActiveTab(resolveTabFromHash(window.location.hash), false);
  });

  // ── 通用折叠面板文案切换 ────────────────────────────────────────────────────
  document.querySelectorAll("details.advanced-section").forEach((details) => {
    details.addEventListener("toggle", () => {
      const label = details.querySelector(".summary-action");
      if (label) label.textContent = details.open ? "收起" : "展开";
    });
  });

  // ── 工作台 1：安装命令生成器 ────────────────────────────────────────────────
  (function initInstallerPanel() {
    const form = document.querySelector("#config-form");
    const panel = document.querySelector("#panel-installer");
    const output = document.querySelector("#command-output");
    const copyButton = document.querySelector("#copy-button");
    const formatToggle = document.querySelector("#format-toggle");
    const statusText = document.querySelector("#status-text");
    const versionBadge = document.querySelector("#version-badge");
    const validationSummary = document.querySelector("#validation-summary");
    const presetButtons = Array.from(form.querySelectorAll(".preset-chip"));
    const advancedDetails = form.querySelector("details.advanced-section");

    let currentCommand = "";
    let singleLineMode = false;

    const PRESETS = {
      default: {
        version: "v0.3.1",
        protocol: "all",
        serverHost: "",
        client: "",
        realityTarget: "",
        realitySni: "",
        hysteriaDomain: "",
        hysteriaPort: "",
        certMode: "self-signed",
        acmeEmail: "",
        certPath: "",
        keyPath: "",
        masqueradeUrl: "",
        echMode: "preserve",
        echPublicName: "",
        fallbackMode: "preserve",
        fallbackPort: "",
        hopPorts: "",
        disableHop: false,
        firewall: "",
        forceReplace: false,
      },
      "reality-only": {
        protocol: "reality",
        client: "mihomo",
      },
      acme: {
        protocol: "all",
        serverHost: "node.example.com",
        hysteriaDomain: "node.example.com",
        certMode: "acme-http",
        acmeEmail: "admin@example.com",
        masqueradeUrl: "https://www.bing.com/",
        echMode: "preserve",
        fallbackMode: "preserve",
      },
      resilient: {
        protocol: "all",
        serverHost: "node.example.com",
        hysteriaDomain: "node.example.com",
        certMode: "acme-http",
        acmeEmail: "admin@example.com",
        masqueradeUrl: "https://www.bing.com/",
        echMode: "enable",
        echPublicName: "cloudflare-ech.com",
        fallbackMode: "enable",
        fallbackPort: "8443",
        hopPorts: "20000-20100",
        disableHop: false,
      },
    };

    function readForm() {
      const data = new FormData(form);
      return Object.fromEntries(data.entries());
    }

    function setGroupVisibility(selector, activeValue) {
      form.querySelectorAll(selector).forEach((element) => {
        const shouldShow =
          element.dataset.certField === activeValue ||
          element.dataset.echField === activeValue ||
          element.dataset.fallbackField === activeValue;
        element.hidden = !shouldShow;
        element.querySelectorAll("input, select").forEach((control) => {
          control.disabled = !shouldShow;
        });
      });
    }

    function updateVisibility(config) {
      form.querySelectorAll("[data-protocol-section]").forEach((section) => {
        const hidden = config.protocol !== "all" && section.dataset.protocolSection !== config.protocol;
        section.hidden = hidden;
      });

      if (config.protocol !== "reality") {
        setGroupVisibility("[data-cert-field]", config.certMode || "self-signed");
        setGroupVisibility("[data-ech-field]", config.echMode || "preserve");
        setGroupVisibility("[data-fallback-field]", config.fallbackMode || "preserve");
      }
    }

    function renderErrors(errors) {
      if (errors.length === 0) {
        validationSummary.innerHTML = '<p class="success-message"><span aria-hidden="true">✓</span> 参数组合通过本地校验</p>';
        return;
      }
      const items = errors.map((error) => `<li>${escapeHtml(error)}</li>`).join("");
      validationSummary.innerHTML = `<div class="error-message"><strong>请修正以下参数</strong><ul>${items}</ul></div>`;
    }

    function render() {
      let config = readForm();
      updateVisibility(config);
      config = readForm();
      const result = window.XiaoCommandGenerator.generateCommand(config, { singleLine: singleLineMode });
      const renderedCommand = result.command;
      currentCommand = renderedCommand;
      output.innerHTML = highlightShell(renderedCommand || "# 参数尚未通过校验，命令将在修正后生成。");
      versionBadge.textContent = result.config.version;
      statusText.textContent = result.errors.length === 0 ? "命令已就绪" : `${result.errors.length} 项需要处理`;
      copyButton.disabled = result.errors.length > 0;
      panel.classList.toggle("has-errors", result.errors.length > 0);
      renderErrors(result.errors);
    }

    function applyPreset(name) {
      const merged = { ...PRESETS.default, ...(PRESETS[name] || {}) };
      Object.entries(merged).forEach(([key, value]) => {
        const controls = form.querySelectorAll(`[name="${key}"]`);
        controls.forEach((control) => {
          if (control.type === "radio") {
            control.checked = control.value === value;
          } else if (control.type === "checkbox") {
            control.checked = Boolean(value);
          } else {
            control.value = value;
          }
        });
      });
      if (advancedDetails) {
        advancedDetails.open = name === "resilient";
      }
      presetButtons.forEach((btn) => btn.classList.toggle("is-selected", btn.dataset.preset === name));
      render();
      if (name === "acme" || name === "resilient") {
        showToast("已填充示例域名与邮箱，请替换为你的真实值");
      }
    }

    presetButtons.forEach((btn) => {
      btn.addEventListener("click", () => applyPreset(btn.dataset.preset));
    });

    form.addEventListener("input", () => {
      presetButtons.forEach((btn) => btn.classList.remove("is-selected"));
      render();
    });
    form.addEventListener("change", () => {
      presetButtons.forEach((btn) => btn.classList.remove("is-selected"));
      render();
    });
    form.addEventListener("reset", () => {
      presetButtons.forEach((btn) => btn.classList.remove("is-selected"));
      window.setTimeout(render);
    });

    formatToggle.addEventListener("click", () => {
      singleLineMode = !singleLineMode;
      formatToggle.setAttribute("aria-pressed", String(singleLineMode));
      formatToggle.textContent = singleLineMode ? "多行" : "单行";
      render();
    });

    copyButton.addEventListener("click", () => copyText(currentCommand, output, "安装命令已复制"));

    render();
  })();

  // ── 工作台 2：sb-cf.sh 五/六协议 + Cloudflare 一键命令生成器 ─────────────────
  (function initSbCfPanel() {
    const form = document.querySelector("#sbcf-form");
    const panel = document.querySelector("#panel-sb-cf");
    if (!form || !panel) return;

    const output = document.querySelector("#sbcf-command-output");
    const copyButton = document.querySelector("#sbcf-copy-button");
    const formatToggle = document.querySelector("#sbcf-format-toggle");
    const statusText = document.querySelector("#sbcf-status-text");
    const validationSummary = document.querySelector("#sbcf-validation-summary");
    const runNoteText = document.querySelector("#sbcf-run-note-text");
    const presetButtons = Array.from(form.querySelectorAll("[data-sbcf-preset]"));
    const advancedDetails = document.querySelector("#sbcf-advanced");
    const sshBadge = document.querySelector("#sbcf-ssh-badge");
    const advancedBadge = document.querySelector("#sbcf-advanced-badge");
    const activeFlagsBar = document.querySelector("#sbcf-active-flags");
    const keepFirewallField = document.querySelector("#sbcf-keep-firewall-field");
    const keepFirewallHint = document.querySelector("#sbcf-keep-firewall-hint");

    let currentCommand = "";
    let singleLineMode = false;

    const SBCF_DEFAULTS = {
      domain: "",
      credentialMode: "interactive",
      ipVersion: "auto",
      realitySni: "",
      realityPort443: false,
      hy2Port443: false,
      argoMode: "auto",
      argoDomain: "",
      argoCdnHost: "",
      optimize: true,
      timezone: "",
      acmeEmail: "",
      fail2ban: false,
      ufw: false,
      sshPubkey: "",
      sshKeepPassword: false,
      vmessNoTls: false,
      keepFirewall: false,
      skipDns: false,
      forceCert: false,
    };

    const SBCF_PRESETS = {
      "five-clean": {
        domain: "node1.example.com",
        credentialMode: "interactive",
        argoMode: "disable",
        optimize: true,
      },
      "six-argo": {
        domain: "node1.example.com",
        credentialMode: "interactive",
        argoMode: "enable",
        optimize: true,
      },
      minimal: {
        domain: "node1.example.com",
        credentialMode: "interactive",
        argoMode: "disable",
        optimize: false,
      },
      "env-mode": {
        domain: "node1.example.com",
        credentialMode: "env-placeholder",
        argoMode: "auto",
        optimize: true,
      },
    };

    function readForm() {
      const checkedCred = form.querySelector('input[name="credentialMode"]:checked');
      const checkedArgo = form.querySelector('input[name="argoMode"]:checked');
      return {
        domain: form.elements.domain.value,
        credentialMode: checkedCred ? checkedCred.value : "interactive",
        ipVersion: form.elements.ipVersion.value,
        realitySni: form.elements.realitySni.value,
        realityPort443: form.elements.realityPort443.checked,
        hy2Port443: form.elements.hy2Port443.checked,
        argoMode: checkedArgo ? checkedArgo.value : "auto",
        argoDomain: form.elements.argoDomain.value,
        argoCdnHost: form.elements.argoCdnHost.value,
        optimize: form.elements.optimize.checked,
        timezone: form.elements.timezone.value,
        acmeEmail: form.elements.acmeEmail.value,
        fail2ban: form.elements.fail2ban.checked,
        ufw: form.elements.ufw.checked,
        sshPubkey: form.elements.sshPubkey.value,
        sshKeepPassword: form.elements.sshKeepPassword.checked,
        vmessNoTls: form.elements.vmessNoTls.checked,
        keepFirewall: form.elements.keepFirewall.checked,
        skipDns: form.elements.skipDns.checked,
        forceCert: form.elements.forceCert.checked,
      };
    }

    function updateVisibility(config) {
      const showArgo = config.argoMode !== "disable";
      form.querySelectorAll("[data-sbcf-argo-field]").forEach((element) => {
        element.hidden = !showArgo;
        element.querySelectorAll("input, select").forEach((control) => {
          control.disabled = !showArgo;
        });
      });

      form.querySelectorAll("[data-sbcf-opt-field]").forEach((element) => {
        element.hidden = !config.optimize;
        element.querySelectorAll("input, select").forEach((control) => {
          control.disabled = !config.optimize;
        });
      });

      const showSshKeepPassword = Boolean(config.sshPubkey.trim());
      form.querySelectorAll("[data-sbcf-ssh-field]").forEach((element) => {
        element.hidden = !showSshKeepPassword;
        element.querySelectorAll("input, select").forEach((control) => {
          control.disabled = !showSshKeepPassword;
        });
      });

      if (keepFirewallField && keepFirewallHint) {
        const keepInput = form.elements.keepFirewall;
        keepInput.disabled = config.ufw;
        keepFirewallField.classList.toggle("is-linked", config.ufw);
        keepFirewallHint.innerHTML = config.ufw
          ? "已由 <code>--ufw</code> 自动联动开启，无需重复勾选。"
          : "不自动在活跃防火墙（ufw/firewalld）中放行节点端口。";
      }

      if (sshBadge) {
        if (showSshKeepPassword) {
          sshBadge.hidden = false;
          sshBadge.textContent = config.sshKeepPassword ? "公钥 + 保留密码" : "仅密钥登录";
        } else {
          sshBadge.hidden = true;
        }
      }

      if (advancedBadge) {
        let modified = 0;
        if (config.ipVersion !== "auto") modified += 1;
        if (config.realitySni.trim()) modified += 1;
        if (config.argoMode !== "disable" && config.argoDomain.trim()) modified += 1;
        if (config.argoMode !== "disable" && config.argoCdnHost.trim() && config.argoCdnHost.trim() !== "cloudflare-ech.com") modified += 1;
        if (config.vmessNoTls) modified += 1;
        if (!config.optimize) modified += 1;
        if (config.optimize && config.timezone.trim() && config.timezone.trim() !== "Asia/Shanghai") modified += 1;
        if (config.acmeEmail.trim()) modified += 1;
        if (config.keepFirewall && !config.ufw) modified += 1;
        if (config.skipDns) modified += 1;
        if (config.forceCert) modified += 1;

        advancedBadge.hidden = modified === 0;
        advancedBadge.textContent = `已改 ${modified} 项`;
      }
    }

    function renderActiveFlags(config) {
      if (!activeFlagsBar) return;
      const pills = [];
      if (config.argoMode === "disable") {
        pills.push({ text: "5 协议（关 Argo）", accent: false });
      } else if (config.argoMode === "enable") {
        pills.push({ text: "6 协议（含固定 Argo）", accent: true });
      } else {
        pills.push({ text: "5/6 协议（Argo 自动）", accent: false });
      }
      if (config.realityPort443 && config.hy2Port443) {
        pills.push({ text: "443 TCP+UDP", accent: true });
      } else if (config.realityPort443) {
        pills.push({ text: "Reality 443/TCP", accent: true });
      } else if (config.hy2Port443) {
        pills.push({ text: "Hy2 443/UDP", accent: true });
      }
      if (config.ufw) pills.push({ text: "UFW 自动放行", accent: true });
      if (config.fail2ban) pills.push({ text: "fail2ban", accent: true });
      if (config.sshPubkey.trim()) {
        pills.push({ text: config.sshKeepPassword ? "SSH 公钥" : "SSH 仅密钥", accent: true });
      }
      pills.push({ text: config.optimize ? "BBR+Swap 优化" : "跳过系统优化", accent: false });
      activeFlagsBar.innerHTML = pills
        .map((p) => `<span class="flag-pill${p.accent ? " flag-pill-accent" : ""}">${escapeHtml(p.text)}</span>`)
        .join("");
    }

    function renderErrors(errors) {
      if (errors.length === 0) {
        validationSummary.innerHTML = '<p class="success-message"><span aria-hidden="true">✓</span> 参数组合通过本地校验</p>';
        return;
      }
      const items = errors.map((error) => `<li>${escapeHtml(error)}</li>`).join("");
      validationSummary.innerHTML = `<div class="error-message"><strong>请修正以下参数</strong><ul>${items}</ul></div>`;
    }

    function render() {
      const config = readForm();
      updateVisibility(config);
      renderActiveFlags(config);
      const result = window.XiaoCommandGenerator.generateSbCfCommand(config, { singleLine: singleLineMode });
      currentCommand = result.command;
      output.innerHTML = highlightShell(currentCommand || "# 参数尚未通过校验，命令将在修正后生成。");
      statusText.textContent = result.errors.length === 0 ? "命令已就绪" : `${result.errors.length} 项需要处理`;
      copyButton.disabled = result.errors.length > 0;
      panel.classList.toggle("has-errors", result.errors.length > 0);
      runNoteText.innerHTML =
        result.config.credentialMode === "env-placeholder"
          ? "<strong>替换占位符后在 VPS 运行</strong>请将命令中的 <code>&lt;YOUR_CF_ACCOUNT_ID&gt;</code> 与 <code>&lt;YOUR_CF_API_TOKEN&gt;</code> 替换为真实值再执行；完成后把终端汇总链接复制到顶部「节点转 Clash YAML」。"
          : "<strong>在 VPS 终端中运行</strong>粘贴执行后按提示输入 Account ID 与 API Token（输入不回显），完成后直接复制终端汇总的 5/6 条链接到顶部「节点转 Clash YAML」即可生成配置文件。";
      renderErrors(result.errors);
    }

    function applyPreset(name) {
      const merged = { ...SBCF_DEFAULTS, ...(SBCF_PRESETS[name] || {}) };
      Object.entries(merged).forEach(([key, value]) => {
        const controls = form.querySelectorAll(`[name="${key}"]`);
        controls.forEach((control) => {
          if (control.type === "radio") {
            control.checked = control.value === value;
          } else if (control.type === "checkbox") {
            control.checked = Boolean(value);
          } else {
            control.value = value;
          }
        });
      });
      if (advancedDetails) {
        advancedDetails.open = name === "minimal";
      }
      presetButtons.forEach((btn) => btn.classList.toggle("is-selected", btn.dataset.sbcfPreset === name));
      render();
      showToast("已填充示例域名，请替换为你的 Cloudflare 域名");
    }

    presetButtons.forEach((btn) => {
      btn.addEventListener("click", () => applyPreset(btn.dataset.sbcfPreset));
    });

    form.addEventListener("input", () => {
      presetButtons.forEach((btn) => btn.classList.remove("is-selected"));
      render();
    });
    form.addEventListener("change", () => {
      presetButtons.forEach((btn) => btn.classList.remove("is-selected"));
      render();
    });
    form.addEventListener("reset", () => {
      presetButtons.forEach((btn) => btn.classList.remove("is-selected"));
      window.setTimeout(render);
    });

    formatToggle.addEventListener("click", () => {
      singleLineMode = !singleLineMode;
      formatToggle.setAttribute("aria-pressed", String(singleLineMode));
      formatToggle.textContent = singleLineMode ? "多行" : "单行";
      render();
    });

    copyButton.addEventListener("click", () => copyText(currentCommand, output, "sb-cf.sh 命令已复制"));

    render();
  })();

  // ── 工作台 3：自建节点转 Clash YAML ─────────────────────────────────────────
  (function initYamlPanel() {
    const form = document.querySelector("#yaml-form");
    const outputPanel = document.querySelector("#yaml-output-panel");
    const inputArea = document.querySelector("#yaml-input");
    const advancedPanel = document.querySelector("#yaml-advanced");
    const modeDesc = document.querySelector("#yaml-mode-desc");
    const usageNote = document.querySelector("#yaml-usage-note");
    const statusText = document.querySelector("#yaml-status-text");
    const summaryBadge = document.querySelector("#yaml-summary-badge");
    const metaBar = document.querySelector("#yaml-meta-bar");
    const outputCode = document.querySelector("#yaml-output");
    const validationSummary = document.querySelector("#yaml-validation-summary");
    const copyButton = document.querySelector("#yaml-copy-button");
    const downloadButton = document.querySelector("#yaml-download-button");
    const sampleButton = document.querySelector("#yaml-sample");
    const clearButton = document.querySelector("#yaml-clear");

    const MODE_INFO = {
      complete: {
        filename: "xiao-clash.yaml",
        desc: "内置 DNS、Sniffer、TUN、7 个代理组（含 Sukka 广告拦截）与 31 条分流规则，无需再配全局扩展脚本。",
        note: "<strong>直接导入客户端</strong>下载 <code>xiao-clash.yaml</code> 后导入 Clash Verge Rev / FlClash / Mihomo Party 即可运行；若 Verge 中启用了全局扩展脚本，请改用「空壳模板」避免重复覆写。",
      },
      shell: {
        filename: "XIAO.yaml",
        desc: "仅输出节点列表和空的 proxy-groups / rules，适合配合 Clash Verge Rev 全局扩展脚本使用。",
        note: "<strong>配合全局扩展脚本</strong>下载 <code>XIAO.yaml</code> 导入 Clash Verge Rev，代理组与分流规则由全局扩展脚本统一接管。",
      },
      proxies: {
        filename: "proxies.yaml",
        desc: "仅输出 proxies 节点数组，方便追加到已有配置或作为 proxy-providers 节点池文件。",
        note: "<strong>局部复用节点</strong>可直接复制到已有 YAML 的 <code>proxies:</code> 下，或保存为 <code>proxy-providers</code> 节点文件。",
      },
    };

    let currentYaml = "";
    let currentMode = "complete";

    function readYamlOptions() {
      const checkedMode = form.querySelector('input[name="mode"]:checked');
      return {
        mode: checkedMode ? checkedMode.value : "complete",
        forceUdp: form.elements.forceUdp.checked,
        forceInsecure: form.elements.forceInsecure.checked,
        dedupeNames: form.elements.dedupeNames.checked,
        corpDomains: form.elements.corpDomains.value,
        corpDns: form.elements.corpDns.value,
        corpCidrs: form.elements.corpCidrs.value,
        customRules: form.elements.customRules.value,
        includeDirectProcesses: form.elements.includeDirectProcesses.checked,
        includeBasePorts: form.elements.includeBasePorts.checked,
      };
    }

    function renderYaml() {
      const options = readYamlOptions();
      currentMode = options.mode;
      const meta = MODE_INFO[currentMode];

      advancedPanel.hidden = currentMode !== "complete";
      modeDesc.textContent = meta.desc;
      usageNote.innerHTML = meta.note;
      downloadButton.textContent = `下载 ${meta.filename}`;

      const result = window.XiaoNodeConverter.convertNodes(inputArea.value, options);
      currentYaml = result.yaml;

      const isEmpty = !inputArea.value.trim();
      const hasErrors = result.errors.length > 0;

      outputPanel.classList.toggle("is-idle", isEmpty);
      outputPanel.classList.toggle("has-errors", hasErrors);

      if (isEmpty) {
        statusText.textContent = "等待输入节点链接";
        summaryBadge.textContent = "Mihomo YAML";
        outputCode.innerHTML = highlightYaml("# 在左侧粘贴 vless:// / hy2:// / tuic:// / anytls:// / vmess:// 链接，或点「填入示例」体验。");
      } else if (result.nodes.length > 0) {
        statusText.textContent = hasErrors
          ? `已转换 ${result.nodes.length} 个节点，${result.errors.length} 项提示`
          : `已转换 ${result.nodes.length} 个节点`;
        summaryBadge.textContent =
          currentMode === "complete" && result.configObj
            ? `${result.configObj["proxy-groups"].length} 组 / ${result.configObj.rules.length} 规则`
            : `${result.nodes.length} 节点`;
        outputCode.innerHTML = highlightYaml(result.yaml);
      } else {
        statusText.textContent = `${result.errors.length} 行解析失败`;
        summaryBadge.textContent = "0 节点";
        outputCode.innerHTML = highlightYaml("# 未解析出可用节点，请检查下方行号提示。");
      }

      copyButton.disabled = !currentYaml;
      downloadButton.disabled = !currentYaml;

      const pills = [];
      if (result.decodedSub) {
        pills.push('<span class="meta-pill is-accent">已自动解码 Base64 订阅</span>');
      }
      Object.entries(result.typeCount).forEach(([type, count]) => {
        pills.push(`<span class="meta-pill">${escapeHtml(type)} ×${count}</span>`);
      });
      metaBar.innerHTML = pills.join("");

      if (hasErrors) {
        const items = result.errors.map((err) => `<li>${escapeHtml(err)}</li>`).join("");
        validationSummary.innerHTML = `<div class="error-message"><strong>部分输入未生效</strong><ul>${items}</ul></div>`;
      } else if (result.nodes.length > 0) {
        validationSummary.innerHTML = `<p class="success-message"><span aria-hidden="true">✓</span> 已生成 ${meta.filename}，可直接复制或下载</p>`;
      } else {
        validationSummary.innerHTML = "";
      }
    }

    form.addEventListener("input", renderYaml);
    form.addEventListener("change", renderYaml);

    sampleButton.addEventListener("click", () => {
      inputArea.value = window.XiaoNodeConverter.buildSampleInput();
      renderYaml();
      showToast("已填入 5 种协议示例节点");
    });

    clearButton.addEventListener("click", () => {
      inputArea.value = "";
      renderYaml();
      inputArea.focus();
    });

    copyButton.addEventListener("click", () => copyText(currentYaml, outputCode, "YAML 配置已复制"));

    downloadButton.addEventListener("click", () => {
      if (!currentYaml) return;
      const filename = MODE_INFO[currentMode].filename;
      const blob = new Blob([currentYaml], { type: "text/yaml;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const link = document.createElement("a");
      link.href = url;
      link.download = filename;
      link.click();
      window.setTimeout(() => URL.revokeObjectURL(url), 1000);
      showToast(`已下载 ${filename}`);
    });

    renderYaml();
  })();

  // 根据初始 Hash 激活对应工作台
  setActiveTab(resolveTabFromHash(window.location.hash), false);
})();
