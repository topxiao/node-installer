# Xiao Node Installer — Single Script

Xiao Node Installer `v0.3.1` 是一个可读、独立的 Bash 单文件安装器，
用于在 Ubuntu/Debian VPS 上部署 VLESS Reality 和 Hysteria2。完整核心
逻辑已经合并进 `install.sh`，安装时不下载或执行其他项目的脚本源码。

完整安装、验证、客户端导入、维护、排障和卸载说明见
[USAGE.md](USAGE.md)。

## 网页工具箱（命令生成与 Clash YAML 转换）

仓库的 [`docs/`](docs/) 目录提供无需后端和构建步骤的纯静态网页，包含三个标签页：

- **安装命令**（`#installer`）：在浏览器本地校验参数、支持常用部署预设与单/多行格式切换，生成经过 Shell 转义的 `install.sh` 安装命令。
- **sb-cf 一键**（`#sb-cf`）：为仓库内独立脚本 [`sb-cf.sh`](sb-cf.sh)（原生部署官方 `Sing-box` 五协议内核 + Cloudflare DNS/ACME/Argo 固定隧道 + 原生 VPS 优化 + 可选 443 端口与 SSH/UFW 加固）生成一键执行命令，页面不收集任何 Cloudflare Token 或凭据。
- **节点转 Clash YAML**（`#yaml`）：将 `vless://`（含 Reality）、`hy2://` / `hysteria2://`、`tuic://`、`anytls://`、`vmess://`、`trojan://`、`ss://` 及 Base64 订阅在浏览器本地转换为 Mihomo / Clash Verge Rev 标准 YAML，支持「完整配置（内置 DNS / 7 代理组 / Sukka 广告拦截与分流规则）」「空壳模板」「仅 proxies 列表」三种模式及可选公司内网联动。

所有校验与转换均在浏览器本地完成，不会上传或保存任何参数与节点凭据。

启用 GitHub Pages 时，在仓库 `Settings → Pages` 中选择 `Deploy from a branch`，
发布源设置为 `main` 分支的 `/docs` 目录。站点地址为：

```text
https://topxiao.github.io/node-installer/
https://topxiao.github.io/node-installer/#sb-cf
https://topxiao.github.io/node-installer/#yaml
```

Xray 与 Hysteria2 二进制仍按上游设计从各自官方固定 release 下载，
并在安装前验证官方校验文件。

`v0.3.1` 在 `v0.3.0` 的 Hysteria2 公共证书、内置 ACME HTTP-01、ECH、HTTPS 伪装
目标、Salamander 备用服务、UDP 端口跳跃、按协议安装/卸载和默认内核 BBR + `fq`
基础上，新增网页「节点转 Clash YAML」转换器、全面安全加固与固定二进制 SHA-256，
并将默认 Reality 目标调整为 `www.intel.com:443`、Hysteria2 默认伪装目标调整为
`https://www.bing.com/`。不指定 `--protocol` 时仍同时部署 Reality 和 Hysteria2。

## 支持环境

- Ubuntu 22.04 / 24.04
- Debian 11 / 12
- amd64 / arm64
- systemd

## 安装

建议先下载、检查，再执行：

```bash
curl -fL --proto '=https' --tlsv1.2 \
  -o install.sh \
  https://raw.githubusercontent.com/topxiao/node-installer/v0.3.1/install.sh
chmod +x install.sh
bash install.sh install
```

脚本也支持从标准输入执行：

```bash
curl -fsSL \
  https://raw.githubusercontent.com/topxiao/node-installer/v0.3.1/install.sh |
  bash -s -- install
```

示例固定使用 `v0.3.1` tag，避免 `main` 后续变化影响已复制的安装命令。
执行前建议核对发布页提供的 SHA-256。

## 安装选项

```text
--protocol reality|hysteria2|all
--hysteria-domain DOMAIN
--hysteria-port PORT
--hysteria-cert-mode self-signed|acme-http|custom
--hysteria-acme-email EMAIL
--hysteria-cert FILE
--hysteria-key FILE
--hysteria-masquerade-url HTTPS_URL
--hysteria-ech-public-name DOMAIN
--hysteria-no-ech
--hysteria-fallback salamander
--no-hysteria-fallback
--hysteria-fallback-port PORT
--hysteria-hop-ports START-END
--no-hysteria-hop
--client CLIENT
--force-replace
--server-host IP_OR_DOMAIN
--reality-target HOST:PORT
--reality-sni HOST
--manage-firewall
--no-firewall
```

不指定 `--protocol` 时保持原行为，同时安装 Reality 和 Hysteria2。只安装一个协议：

```bash
bash install.sh install --protocol reality
bash install.sh install --protocol hysteria2
```

`hy2` 可作为 `hysteria2` 的简写。以后可再次运行安装命令添加另一个协议，已有协议会保留。

未提供 `--reality-target` 和 `--reality-sni` 时，新安装会按固定顺序探测内置候选目标，要求 TLS 1.3、ALPN `h2` 和证书 SAN 校验全部通过。已有节点继续使用 `state.json` 中记录的 Reality target，不会在 `repair` 时自动轮换。

默认目标为 `www.intel.com:443`。也可通过环境变量 `REALITY_TARGET_CANDIDATES` 提供以空格分隔的 `HOST:PORT` 列表进行覆盖；提供多个目标时，脚本按列表顺序探测并选择第一个通过校验的目标。

支持的客户端输出：

```text
shadowrocket
v2rayn
v2rayng
mihomo
sing-box
all
skip
```

默认部署：

- VLESS Reality：优先 `443/TCP`
- Hysteria2：优先 `443/UDP`
- Hysteria2 证书：自签名，SNI 为 `xiao.local`
- Hysteria2 主链路：标准 HTTP/3 外观，不启用混淆
- ECH、Salamander 备用服务和端口跳跃：默认关闭
- Linux 内核网络：默认启用 TCP BBR，并将默认队列规则设为 `fq`

TCP 和 UDP 独立检测，因此两种协议可以同时使用数字端口 `443`。

使用自有域名和内置 ACME 的推荐主链路示例：

```bash
bash install.sh install \
  --server-host node.example.com \
  --hysteria-domain node.example.com \
  --hysteria-cert-mode acme-http \
  --hysteria-acme-email admin@example.com \
  --hysteria-masquerade-url https://www.bing.com/
```

在此基础上启用 ECH，并增加不影响主链路延迟的 Salamander 备用服务：

```bash
bash install.sh install \
  --server-host node.example.com \
  --hysteria-domain node.example.com \
  --hysteria-cert-mode acme-http \
  --hysteria-acme-email admin@example.com \
  --hysteria-ech-public-name cloudflare-ech.com \
  --hysteria-fallback salamander \
  --hysteria-fallback-port 8443 \
  --hysteria-hop-ports 20000-20100
```

第二个示例需要同时在云防火墙中放行 `8443/UDP` 和
`20000-20100/UDP`。ECH 与端口跳跃的客户端支持情况不同；同时安装两个协议时，
通用订阅只包含 Reality 和 Hysteria2 主节点，专项链接单独保存在输出目录。

## 安装后管理

```bash
xiao status
xiao show
xiao show --client shadowrocket
xiao repair
xiao uninstall
xiao uninstall --protocol reality
xiao uninstall --protocol hysteria2
```

不带 `--protocol` 的卸载会删除两个协议和 Xiao 管理目录。指定单个协议时，另一个协议、服务和重新生成的客户端输出会保留；如果卸载的是最后一个协议，则自动执行完整卸载。

安装时会生成独立的托管单文件：

```text
/opt/xiao/app/install.sh
```

命令入口为：

```text
/usr/local/bin/xiao
```

因此初次下载的脚本删除后，管理命令仍然可以独立工作。

## 保留的上游行为

- 固定 Xray、Hysteria2 版本，不请求 `latest`
- 校验 Xray release `.dgst`
- 校验 Hysteria release `hashes.txt`
- 重装和修复时复核已安装二进制的固定版本与 SHA-256
- Reality UUID、密钥和 Short ID 持久化
- Hysteria2 密码、证书指纹与 SPKI pin 持久化
- 公共证书、自签名证书和内置 ACME HTTP-01 三种 Hysteria2 TLS 模式
- 可配置 HTTPS 反向代理伪装目标
- 可选 ECH；固定并校验 sing-box `v1.13.12` 后仅用于生成密钥，不形成运行时依赖
- 可选的独立 Salamander 备用服务，以及由最小权限 oneshot 单元在开机时
  恢复的安装器自有 nftables 端口跳跃表
- Hysteria2 固定为 `v2.10.0`
- 独立无登录 systemd 服务账户
- systemd 最小能力与文件权限隔离
- 端口冲突检测与候选端口回退
- UFW/firewalld 精确规则管理
- 自定义 nftables/iptables 只提示、不修改
- 强制替换前备份与失败回滚；首次安装失败时清理本次创建的资源
- 已安装项目重新配置前创建快照，失败时恢复原状态、配置、证书、输出和 unit
- 通过独立的 `/etc/sysctl.d/99-xiao-bbr.conf` 管理 BBR + `fq`，首次安装失败或完整卸载时恢复安装前状态
- `status` 只读校验已有状态，不会创建空的 `state.json`
- `repair` 要求完整状态，不主动轮换已有凭据，并恢复配置、管理命令和已记录的防火墙模式
- 卸载只处理 `state.json` 记录的项目资源
- Shadowrocket、v2rayN、v2rayNG、Mihomo、sing-box 输出
- 分享链接、订阅、二维码和完整客户端配置

## 文件与凭据

运行时状态位于：

```text
/opt/xiao
```

客户端输出位于：

```text
/opt/xiao/output
```

这些文件包含 Reality UUID、公钥参数、Short ID 和 Hysteria2 密码。
不要提交到 GitHub、公开 Issue、聊天群或录屏。

## `sb-cf.sh` — 原生 Sing-box 五/六协议 + Cloudflare 一键部署

[`sb-cf.sh`](sb-cf.sh)（`v2.0.0`）是仓库内另一套独立的单文件 Bash 部署器，100% 原生对接官方权威源（Cloudflare API v4、`get.acme.sh`、`SagerNet/sing-box` 官方 Release、`cloudflare/cloudflared` 官方 Release），不依赖任何第三方个人脚本：

- **自动化 Cloudflare 解析与证书**：预检 Token，自动创建/更新主域名灰云 `A`/`AAAA` 解析，并通过 `acme.sh` DNS-01 签发 Let's Encrypt EC-384 证书（自动配置 cron 续期重载）。
- **原生 Sing-box 五协议 + 可选第 6 个固定 Argo 节点**：一次部署 `VLESS-Reality`、`VMess-WS-TLS`、`Hysteria2`、`TUIC v5`、`AnyTLS`（校验 SHA-256 与 `sing-box check`）；当 Token 具备 `Account:Cloudflare Tunnel:Edit` 权限时，自动创建独立一级子域名小黄云 CNAME 与固定 Argo 隧道生成第 6 个 `VMess-WS-Argo` 节点，不影响主域名直连协议。
- **默认 VPS 优化与可选安全加固**：默认启用 `BBR+fq` 与 TCP/UDP 缓冲区调优、小内存自动创建 1GB Swap、`journald` 100MB 限流、双栈出站 IPv4 优先（可用 `--no-optimize` 关闭）；支持可选 `--reality-port 443`、`--hy2-port 443`、`--ufw`、`--fail2ban` 与 `--ssh-pubkey` 仅密钥登录加固（带防锁死 `sshd -T` 校验与自动回滚）。

快速运行（交互输入 Account ID 与 API Token，或使用[网页 `#sb-cf` 工作台](https://topxiao.github.io/node-installer/#sb-cf)生成命令）：

```bash
curl -fsSL --proto '=https' --tlsv1.2 \
  'https://raw.githubusercontent.com/topxiao/node-installer/main/sb-cf.sh' |
  sudo bash -s -- --domain 'node1.example.com'
```

部署完成后输出位于 `/etc/sb-cf`（`links.txt`、`mihomo.yaml`、`sing-box-client.json`），从本地脚本执行时还会安装 `/usr/local/bin/sb-cf` 快捷运维命令：

```bash
sb-cf --status        # 查看服务状态、证书到期时间、端口监听与全部链接
sb-cf --refresh       # 重检公网 IP 并刷新全部链接与客户端配置
sb-cf --rotate-uuid   # 轮换全协议 UUID / Reality 密钥对 / WS 路径
sb-cf --uninstall     # 停止并卸载 sing-box 与 argo 服务及 /etc/sb-cf
```

完整参数与维护说明见 [USAGE.md](USAGE.md)。

## 来源

`install.sh` 的来源归档、哈希和结构变更见 [UPSTREAM.md](UPSTREAM.md)。
