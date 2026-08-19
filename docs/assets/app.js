(function initializePage() {
  "use strict";

  const form = document.querySelector("#config-form");
  const output = document.querySelector("#command-output");
  const copyButton = document.querySelector("#copy-button");
  const statusText = document.querySelector("#status-text");
  const versionBadge = document.querySelector("#version-badge");
  const validationSummary = document.querySelector("#validation-summary");
  const toast = document.querySelector("#toast");
  let currentCommand = "";
  let toastTimer;

  function readForm() {
    const data = new FormData(form);
    return Object.fromEntries(data.entries());
  }

  function setGroupVisibility(selector, activeValue) {
    document.querySelectorAll(selector).forEach((element) => {
      const shouldShow = element.dataset.certField === activeValue || element.dataset.echField === activeValue || element.dataset.fallbackField === activeValue;
      element.hidden = !shouldShow;
      element.querySelectorAll("input, select").forEach((control) => {
        control.disabled = !shouldShow;
      });
    });
  }

  function updateVisibility(config) {
    document.querySelectorAll("[data-protocol-section]").forEach((section) => {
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

  function escapeHtml(value) {
    const node = document.createElement("span");
    node.textContent = value;
    return node.innerHTML;
  }

  function render() {
    let config = readForm();
    updateVisibility(config);
    config = readForm();
    const result = window.XiaoCommandGenerator.generateCommand(config);
    currentCommand = result.command;
    output.textContent = result.command || "# 参数尚未通过校验，命令将在修正后生成。";
    versionBadge.textContent = result.config.version;
    statusText.textContent = result.errors.length === 0 ? "命令已就绪" : `${result.errors.length} 项需要处理`;
    copyButton.disabled = result.errors.length > 0;
    document.body.classList.toggle("has-errors", result.errors.length > 0);
    renderErrors(result.errors);
  }

  function showToast(message) {
    window.clearTimeout(toastTimer);
    toast.textContent = message;
    toast.classList.add("is-visible");
    toastTimer = window.setTimeout(() => toast.classList.remove("is-visible"), 2200);
  }

  async function copyCommand() {
    if (!currentCommand) return;
    try {
      await navigator.clipboard.writeText(currentCommand);
      showToast("命令已复制");
    } catch {
      const selection = window.getSelection();
      const range = document.createRange();
      range.selectNodeContents(output);
      selection.removeAllRanges();
      selection.addRange(range);
      showToast("无法自动复制，已选中命令");
    }
  }

  form.addEventListener("input", render);
  form.addEventListener("change", render);
  form.addEventListener("reset", () => window.setTimeout(render));
  copyButton.addEventListener("click", copyCommand);
  document.querySelectorAll("details.advanced-section").forEach((details) => {
    details.addEventListener("toggle", () => {
      details.querySelector(".summary-action").textContent = details.open ? "收起" : "展开";
    });
  });

  render();
})();
