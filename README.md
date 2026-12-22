# Xiao Node Toolkit

本仓库提供两套**零第三方个人脚本依赖**的独立单文件 VPS 节点部署脚本，以及配套的纯静态浏览器端工具箱：

| 组件 | 定位 | 协议与内核 | 域名要求 |
| :--- | :--- | :--- | :--- |
| **1. [`install.sh`](#一installsh-脚本双协议安全隔离安装器)** (`v0.3.1`) | 极简双协议 + 最小权限隔离 + 深度抗封锁 | `VLESS-Reality` + `Hysteria2`（可选 ECH / Salamander / 端口跳跃），固定版本 `Xray` + `Hysteria` | **无需域名**（默认自签，可选 ACME HTTP-01 或已有证书） |
| **2. [`sb-cf.sh`](#二sb-cfsh-脚本sing-box--cloudflare-一键部署)** (`v2.0.0`) | 多协议全家桶 + Cloudflare 全自动 + 新机调优加固 | `VLESS-Reality` / `VMess-WS-TLS` / `Hysteria2` / `TUIC v5` / `AnyTLS` + 可选第 6 个 `Argo` 固定隧道，官方 `Sing-box` + `cloudflared` | **需 Cloudflare 托管域名** + API Token（DNS-01 自动签发，不占 80 端口） |
| **3. [网页工具箱](#三网页工具箱的使用)** ([`docs/`](docs/)) | 本地生成安装命令 & 节点链接转 Clash / Mihomo YAML | [`#installer` 命令生成](https://topxiao.github.io/node-installer/)、[`#sb-cf` 命令生成](https://topxiao.github.io/node-installer/#sb-cf)、[`#yaml` 节点转 YAML](https://topxiao.github.io/node-installer/#yaml) | 纯浏览器本地运行，零后端、零凭据上传 |

> 完整参数细节、故障排查与验收清单见 [USAGE.md](USAGE.md)。两套脚本面向不同场景，**同一台 VPS 建议二选一部署**，避免 `443` 端口与内核 `sysctl` 配置重叠。

---

## 一、`install.sh` 脚本（双协议安全隔离安装器）

`install.sh`（`v0.3.1`）是一个可读、自包含的 Bash 单文件安装器，面向对**安全性、确定性与主机非侵入边界**要求较高的 Ubuntu / Debian 服务器。所有二进制均锁定固定版本并硬编码 SHA-256 校验，服务以独立无登录系统账户运行，绝不修改 SSH、Swap 或现有业务服务。

### 1. 支持环境与默认行为

- **支持系统**：Ubuntu 22.04 / 24.04、Debian 11 / 12（`amd64` / `arm64`，`systemd`）
- **默认部署**：
  - `VLESS-Reality`：优先 `443/TCP`，默认自动探测并校验 TLS 1.3 / `h2` 伪装目标（优先 `www.intel.com:443`）
  - `Hysteria2`：优先 `443/UDP`（TCP 与 UDP 独立检测，可与 Reality 共用数字端口 `443`），默认自签名证书（SNI `xiao.local`）与 `https://www.bing.com/` 反向代理伪装
  - **内核网络**：通过独立的 `/etc/sysctl.d/99-xiao-bbr.conf` 默认启用 `BBR + fq`（完整卸载时自动恢复原值）
  - **安全与回滚**：重配前自动创建 `/opt/xiao/backup` 快照，失败自动回滚；首次安装失败自动清理本次创建的全部资源

### 2. 快速安装

推荐先下载并检查脚本后执行（示例锁定 `v0.3.1` tag）：

```bash
curl -fL --proto '=https' --tlsv1.2 \
  -o install.sh \
  https://raw.githubusercontent.com/topxiao/node-installer/v0.3.1/install.sh
chmod +x install.sh
sudo bash install.sh install
```

或从标准输入直接执行：

```bash
curl -fsSL --proto '=https' --tlsv1.2 \
  https://raw.githubusercontent.com/topxiao/node-installer/v0.3.1/install.sh |
  sudo bash -s -- install
```

### 3. 常用安装示例与选项

**只安装单个协议**（后续可再次运行添加另一协议，已有凭据保留）：

```bash
sudo bash install.sh install --protocol reality
sudo bash install.sh install --protocol hysteria2   # 也支持简写 hy2
```

**自有域名 + 内置 ACME HTTP-01 公共证书**（需解析到本机并放行 `80/TCP`）：

```bash
sudo bash install.sh install \
  --server-host node.example.com \
  --hysteria-domain node.example.com \
  --hysteria-cert-mode acme-http \
  --hysteria-acme-email admin@example.com \
  --hysteria-masquerade-url https://www.bing.com/
```

**启用 ECH + 独立 Salamander 混淆备用服务 + UDP 端口跳跃**（需在云安全组额外放行 `8443/UDP` 与 `20000-20100/UDP`）：

```bash
sudo bash install.sh install \
  --server-host node.example.com \
  --hysteria-domain node.example.com \
  --hysteria-cert-mode acme-http \
  --hysteria-acme-email admin@example.com \
  --hysteria-ech-public-name cloudflare-ech.com \
  --hysteria-fallback salamander \
  --hysteria-fallback-port 8443 \
  --hysteria-hop-ports 20000-20100
```

**完整安装选项列表**：

```text
--protocol reality|hysteria2|all
--server-host IP_OR_DOMAIN
--reality-target HOST:PORT          --reality-sni HOST
--hysteria-domain DOMAIN            --hysteria-port PORT
--hysteria-cert-mode self-signed|acme-http|custom
--hysteria-acme-email EMAIL
--hysteria-cert FILE                --hysteria-key FILE
--hysteria-masquerade-url HTTPS_URL
--hysteria-ech-public-name DOMAIN   --hysteria-no-ech
--hysteria-fallback salamander      --no-hysteria-fallback
--hysteria-fallback-port PORT
--hysteria-hop-ports START-END      --no-hysteria-hop
--manage-firewall                   --no-firewall
--client shadowrocket|v2rayn|v2rayng|mihomo|sing-box|all|skip
--force-replace
```

### 4. 日常管理与文件目录

安装后会自动生成托管脚本 `/opt/xiao/app/install.sh` 与全局命令 `/usr/local/bin/xiao`（删除初始下载文件后仍可独立管理）：

```bash
xiao status                         # 只读检查服务、端口、BBR 与证书状态
xiao show                           # 交互式查看节点链接与配置
xiao show --client shadowrocket     # 按指定客户端输出（支持 mihomo / sing-box / all 等）
xiao repair                         # 校验二进制哈希并按 state.json 修复服务与防火墙，不轮换凭据
xiao uninstall --protocol reality   # 仅卸载单个协议并刷新剩余协议输出
xiao uninstall                      # 完整卸载项目资源并恢复主机状态
```

- **运行时与输出目录**：状态位于 `/opt/xiao`，订阅、二维码与客户端配置位于 `/opt/xiao/output`（权限 `0700`/`0600`，含节点凭据，切勿公开提交）。
- **上游溯源**：`install.sh` 的上游归档、校验哈希与下游改造记录见 [UPSTREAM.md](UPSTREAM.md)。

---

## 二、`sb-cf.sh` 脚本（Sing-box + Cloudflare 一键部署）

`sb-cf.sh`（`v2.0.0`）面向**域名已托管在 Cloudflare 的新开纯代理 VPS**，仅对接 4 个官方权威源（Cloudflare API v4、`get.acme.sh`、`SagerNet/sing-box` 官方 Release、`cloudflare/cloudflared` 官方 Release），一条命令完成系统调优、安全加固、DNS 解析、证书签发与 5/6 协议节点部署。

### 1. 核心特性与环境要求

- **支持系统**：Debian / Ubuntu / RHEL / AlmaLinux / Rocky / Alpine（支持 `systemd` 与 `OpenRC`，`amd64` / `arm64` / `armv7`）
- **Cloudflare API Token 权限**：
  - **基础五协议（必填）**：`Zone -> Zone -> Read` + `Zone -> DNS -> Edit`（自动创建主域名灰云 `A`/`AAAA` 解析并走 DNS-01 签发 EC-384 证书，无需占用 `80` 端口）
  - **第 6 个固定 Argo 节点（可选）**：额外勾选 `Account -> Cloudflare Tunnel -> Edit`（默认 `auto` 自动探测权限，有权限则创建独立一级子域名如 `argo-node1.example.com` 开启小黄云 CNAME 走 Argo 隧道，不影响主域名灰云直连）
- **默认协议栈**：`VLESS-Reality` (TCP)、`VMess-WS-TLS` (TCP)、`Hysteria2` (UDP)、`TUIC v5` (UDP)、`AnyTLS` (TCP) + 可选 `VMess-WS-Argo` (443/TLS)
- **默认 VPS 优化**（可用 `--no-optimize` 关闭）：`BBR + fq` 与 TCP/QUIC 缓冲区调优、小内存自动补建 1GB Swap、`journald` 100MB 日志上限、上海时区、双栈 VPS 出站 IPv4 优先

### 2. 快速部署

**方式 A：终端交互输入凭据（推荐，Token 不回显、不进 Shell 历史）**

```bash
curl -fsSL --proto '=https' --tlsv1.2 \
  'https://raw.githubusercontent.com/topxiao/node-installer/main/sb-cf.sh' |
  sudo bash -s -- --domain 'node1.example.com'
```

**方式 B：新机一步到位（固定 443 TCP/UDP + UFW 自动放行 + Fail2ban + SSH 仅密钥登录）**

```bash
curl -fsSL --proto '=https' --tlsv1.2 -o sb-cf.sh \
  'https://raw.githubusercontent.com/topxiao/node-installer/main/sb-cf.sh'
chmod +x sb-cf.sh
sudo bash sb-cf.sh \
  --domain 'node1.example.com' \
  --reality-port 443 \
  --hy2-port 443 \
  --ufw \
  --fail2ban \
  --ssh-pubkey 'ssh-ed25519 AAAA...'
```

**方式 C：环境变量非交互部署**

```bash
sudo CF_ACCOUNT_ID='<YOUR_CF_ACCOUNT_ID>' \
  CF_API_TOKEN='<YOUR_CF_API_TOKEN>' \
  DOMAIN='node1.example.com' \
  bash sb-cf.sh
```

### 3. 常用部署选项

```text
必填（参数 / 环境变量 / 交互输入三选一）：
  --cf-account-id ID          --cf-token TOKEN            --domain DOMAIN

协议与端口：
  --argo | --no-argo          --argo-domain DOMAIN        --argo-cdn-host HOST
  --ip-version auto|4|6       --reality-sni HOST          --vmess-no-tls
  --reality-port PORT         --hy2-port PORT             --vmess-port PORT
  --tuic-port PORT            --anytls-port PORT
  --singbox-version VER       --update-singbox

系统优化、安全加固与覆盖：
  --no-optimize               --timezone TZ               --email EMAIL
  --ufw                       --ufw-allow SPEC            --keep-firewall
  --fail2ban                  --ssh-pubkey KEY            --ssh-keep-password
  --skip-dns                  --force-cert
```

### 4. 日常管理与输出文件

从本地文件运行 `sb-cf.sh` 后会自动安装 `/usr/local/bin/sb-cf`，日常维护无需再次输入 Cloudflare Token：

```bash
sb-cf --status        # 查看服务状态、证书到期时间、端口监听体检与全部节点链接
sb-cf --refresh       # 重新检测公网 IP 并刷新全部链接与客户端配置
sb-cf --rotate-uuid   # 一键轮换全协议 UUID、Reality 密钥对与 WS 路径
sb-cf --uninstall     # 停止并卸载 sing-box 与 argo 服务及 /etc/sb-cf 目录
```

所有配置与客户端产物均位于 `/etc/sb-cf`：

- `/etc/sb-cf/links.txt`：五/六协议聚合分享链接（可直接整段复制到网页工具箱转为 Clash 配置）
- `/etc/sb-cf/mihomo.yaml`：Mihomo / Clash Verge Rev 客户端配置
- `/etc/sb-cf/sing-box-client.json`：Sing-box `v1.12+` / `v1.14+` 客户端配置
- `/etc/sb-cf/config.json`、`state.json`、`cert/`：服务端配置、部署元数据与域名证书

---

## 三、网页工具箱的使用

仓库 [`docs/`](docs/) 目录提供零构建、零外部依赖的纯静态网页工具箱，通过 URL Hash 直接切换三大工作台：

- **工作台 1 — `install.sh` 安装命令生成器**：[https://topxiao.github.io/node-installer/](https://topxiao.github.io/node-installer/)
- **工作台 2 — `sb-cf.sh` 一键命令生成器**：[https://topxiao.github.io/node-installer/#sb-cf](https://topxiao.github.io/node-installer/#sb-cf)
- **工作台 3 — 自建节点转 Clash YAML**：[https://topxiao.github.io/node-installer/#yaml](https://topxiao.github.io/node-installer/#yaml)

### 1. 三大工作台典型流程

1. **生成 `install.sh` 安装命令（`#installer`）**
   - 选择「默认双协议」「仅 Reality」「自有域名 ACME」或「ACME + ECH + 端口跳跃」快速预设。
   - 页面实时校验参数互斥关系（如 ECH 与自签证书互斥、跳跃端口范围上限等），并对所有输入做 POSIX Shell 单引号安全转义，支持一键切换**多行 / 单行**命令复制。
2. **生成 `sb-cf.sh` 部署命令（`#sb-cf`）**
   - **零凭据收集**：页面不设任何 Token 输入框，仅支持生成「VPS 终端交互输入（推荐）」或「环境变量占位符」两种安全模式的命令。
   - 按需勾选 `Reality 443/TCP`、`Hysteria2 443/UDP`、`UFW 自动放行`、`fail2ban` 或填入 OpenSSH 公钥，右侧胶囊条实时汇总生效策略。
3. **将节点链接转换为 Clash / Mihomo 配置（`#yaml`）**
   - 将 `install.sh` 或 `sb-cf.sh` 部署完成后输出的节点分享链接（支持 `vless://`、`hy2://` / `hysteria2://`、`tuic://`、`anytls://`、`vmess://`、`trojan://`、`ss://` 及 Base64 订阅）粘贴到左侧输入框。
   - 支持三种输出格式下载或复制：
     - **完整配置（`xiao-clash.yaml`）**：内置 Fake-IP 防泄漏 DNS、Sniffer、TUN、7 个代理组（含 Sukka 广告拦截）与 `.mrs` 分流规则，导入 Clash Verge Rev / FlClash / Mihomo Party 即可直接使用；高级项支持注入 EasyConnect 公司内网域名 / DNS / 网段与自定义前置规则。
     - **空壳模板（`XIAO.yaml`）**：仅输出 `proxies` 与空的 `proxy-groups` / `rules`，供已在 Clash Verge Rev 中启用全局扩展脚本的场景使用。
     - **仅 `proxies` 列表（`proxies.yaml`）**：方便追加到现有 YAML 或作为 `proxy-providers` 节点文件。

### 2. 本地离线运行与自建部署

- **本地离线使用**：无需安装任何依赖，直接克隆仓库后用浏览器打开 `docs/index.html`（或运行 `python3 -m http.server -d docs 8000` 访问 `http://127.0.0.1:8000`）即可完整使用。
- **GitHub Pages 部署**：在仓库 `Settings → Pages` 中将 `Source` 设为 `Deploy from a branch`，分支选择 `main`，目录选择 `/docs` 即可发布。
- **隐私与安全**：页面启用了严格的 `Content-Security-Policy`（`connect-src 'none'`），从浏览器底层禁止任何网络外发请求；所有域名、公钥、UUID 与节点链接均仅在本地内存中处理。
