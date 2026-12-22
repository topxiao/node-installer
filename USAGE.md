# Xiao Node Installer 单文件版使用手册

本文适用于 Xiao Node Installer `v0.3.1`。

生产环境只需要一个文件：

```text
install.sh
```

安装时不依赖原 installer 仓库、核心压缩包或仓库内的 `lib/` 目录。
脚本仍需要联网安装系统依赖，并从 Xray、Hysteria2 的官方固定版本
Release 下载二进制和校验文件。

## 1. 安装后会得到什么

不指定参数时会部署两种入站协议；也可以通过 `--protocol` 只部署其中一种：

| 协议 | 默认端口 | 传输 | 预期服务 |
|---|---:|---|---|
| VLESS Reality | 443 | TCP | `xiao-xray.service` |
| Hysteria2 | 443 | UDP | `xiao-hysteria2.service` |
| Hysteria2 Salamander 备用服务（可选） | 自动或指定 | UDP | `xiao-hysteria2-fallback.service` |

TCP 和 UDP 独立占用端口，因此 Reality 和 Hysteria2 可以同时使用数字端口
`443`。如果默认端口已被占用，脚本会按候选列表自动选择其他端口：

```text
Reality TCP:   443 8443 2083 2087 2096
Hysteria2 UDP: 443 8443 2053 2083 2087 2096
```

安装成功后还会生成：

- `/usr/local/bin/xiao`：日常管理命令。
- `/opt/xiao/app/install.sh`：独立的托管单文件脚本。
- `/opt/xiao/output`：节点链接、订阅、二维码和客户端配置。
- 每个已安装协议对应一个无登录权限的独立服务用户。
- 每个已安装协议对应一个开机自动启动的 systemd 服务；启用备用链路时增加第三个服务。

## 2. 环境要求

已验证的环境：

- Ubuntu 22.04、24.04。
- Debian 11、12。
- `amd64` 或 `arm64`。
- 使用 systemd。
- 能够使用 `apt-get`。
- 已切换到 root。

脚本会安装以下依赖：

```text
ca-certificates curl openssl jq iproute2 kmod procps tar unzip util-linux
```

`qrencode` 是可选依赖。安装失败不会影响节点运行，只会缺少 PNG 二维码。
启用端口跳跃时脚本按需安装 `nftables`。启用 ECH 时脚本下载并校验固定版本
sing-box，只用它生成 ECH 密钥，完成后不会把 sing-box 安装为运行时依赖。

服务器需要具备：

- 可用的公网 IPv4、IPv6 或解析到该服务器的域名。
- 能够访问 GitHub Release、系统软件源和 Reality 目标站点。
- 云防火墙或安全组允许最终选中的 TCP、UDP 端口入站。
- 正确的系统时间。

不在已验证版本列表中的 Ubuntu/Debian 会显示警告后继续。其他发行版会直接
停止安装。

## 3. 安装前检查

建议先给 VPS 创建快照。尤其不要在已有 3X-UI、Xray 或 Hysteria2 的生产
服务器上直接使用 `--force-replace`。

查看当前端口：

```bash
ss -lntup
```

查看可能冲突的服务：

```bash
systemctl status xray.service hysteria2.service x-ui.service \
  --no-pager 2>/dev/null
```

脚本会主动检查已有 Xray、Hysteria2、3X-UI、相关 systemd 服务和常见配置
目录。发现冲突时，默认预期结果是取消安装，不覆盖已有节点。

## 4. 获取并检查脚本

将 `install.sh` 上传到 VPS 后：

```bash
chmod +x install.sh
bash -n install.sh
sha256sum install.sh
```

预期结果：

- `bash -n` 不输出内容并返回退出码 `0`。
- `sha256sum` 输出文件哈希，应与发布方提供的同版本哈希一致。

查看帮助不需要 root：

```bash
bash install.sh --help
```

预期看到以下管理命令：

```text
install
status
show
repair
uninstall
```

## 5. 默认安装

```bash
bash ./install.sh install
```

安装过程预期依次完成：

1. 检查 root 权限、系统版本、CPU 架构和现有环境。
2. 安装最小系统依赖。
3. 检测服务器公网地址。
4. 下载所选协议的固定版本二进制并校验官方哈希；重装时也会复核已安装
   二进制的版本与 SHA-256。
5. 如果选择 Reality，生成或复用 UUID、X25519 密钥和 Short ID，并探测目标站点。
6. 如果选择 Hysteria2，按所选模式配置自签名证书、内置 ACME 或自定义公共证书。
7. 为所选协议选择空闲端口。
8. 创建隔离的服务账户、配置和 systemd unit；按需生成 ECH 和独立
   Salamander 备用服务。
9. 按防火墙模式处理入站端口。
10. 启动所有已安装协议及已启用的备用服务，并验证服务账户、配置和端口监听。
11. 安装 `xiao` 管理命令。
12. 生成并验证客户端链接、订阅、二维码和配置文件。

安装成功时，终端会出现类似结果：

```text
Xiao Node Installer 安装完成

系统网络
拥塞控制：bbr
默认队列：fq

Reality
状态：active
端口：443/TCP

Hysteria2
状态：active
端口：443/UDP
证书模式：self-signed
TLS 域名：xiao.local
HTTPS 伪装：https://www.bing.com/
ECH：false

再次查看：
xiao show

输出目录：
/opt/xiao/output
```

端口可能不是 `443`，应以脚本实际输出为准。只有所有已安装服务和已启用的
备用服务均为 `active`、相应端口都在监听且输出文件验证通过，
脚本才会显示安装完成。

如果首次安装在创建运行时资源后失败，脚本会停止并清理本次创建的 Xiao
服务、unit、服务账户、主机防火墙规则、管理命令和 `/opt/xiao`。使用
`--force-replace` 时还会按记录尝试恢复冲突备份。系统依赖包不会自动卸载。

如果安装前已经存在有效的 `/opt/xiao/state.json`，脚本会先在
`/opt/xiao/backup/reconfigure-*` 创建配置快照。重新配置失败时会恢复原
`state.json`、配置、证书、ACME 数据、客户端输出、托管脚本和 systemd
unit，并重新启动原服务。二进制可能已经升级到新固定版本，但原节点身份和
配置不会因此被轮换。

### 从标准输入安装

脚本支持管道执行：

```bash
curl -fsSL \
  'https://raw.githubusercontent.com/topxiao/node-installer/v0.3.1/install.sh' |
  bash -s -- install
```

示例固定使用已经发布的 `v0.3.1` tag。不要引用不存在的 tag；更稳妥的方式
是先下载、核对发布哈希，再本地执行。

## 6. 安装参数

完整格式：

```bash
bash ./install.sh install \
  [--protocol reality|hysteria2|all] \
  [--hysteria-domain DOMAIN] \
  [--hysteria-port PORT] \
  [--hysteria-cert-mode self-signed|acme-http|custom] \
  [--hysteria-acme-email EMAIL] \
  [--hysteria-cert FILE --hysteria-key FILE] \
  [--hysteria-masquerade-url HTTPS_URL] \
  [--hysteria-ech-public-name DOMAIN | --hysteria-no-ech] \
  [--hysteria-fallback salamander | --no-hysteria-fallback] \
  [--hysteria-fallback-port PORT] \
  [--hysteria-hop-ports START-END | --no-hysteria-hop] \
  [--client CLIENT] \
  [--force-replace] \
  [--server-host IP_OR_DOMAIN] \
  [--reality-target HOST:PORT] \
  [--reality-sni HOST] \
  [--manage-firewall | --no-firewall]
```

不指定 `--protocol` 时默认安装 Reality 和 Hysteria2。只安装一个协议：

```bash
bash ./install.sh install --protocol reality
bash ./install.sh install --protocol hysteria2
```

`hy2` 是 `hysteria2` 的简写。对已有单协议安装再次执行另一个协议的安装命令，
会添加新协议并保留原协议。Reality 专用参数不能与 `--protocol hysteria2`
组合，Hysteria2 专用参数不能与 `--protocol reality` 组合。

### `--server-host`

手动指定写入客户端配置的服务器地址：

```bash
bash ./install.sh install \
  --server-host 203.0.113.10
```

也可以使用域名或 IPv6：

```bash
bash ./install.sh install \
  --server-host node.example.com
```

适用场景：

- 自动公网 IP 检测失败。
- VPS 在 NAT 后面，需要填写外部地址。
- 希望客户端始终使用域名。

预期结果：生成的 VLESS、Hysteria2 链接中的服务器地址使用指定值。

### `--reality-target` 与 `--reality-sni`

未指定时，脚本按固定顺序探测内置候选列表，选择第一个同时满足以下条件的目标：

- TLS 1.3 握手成功。
- ALPN 协商结果为 `h2`。
- 目标证书 SAN 覆盖对应 SNI。

默认目标为 `www.intel.com:443`。已有 Reality 节点会继续使用
`state.json` 中记录的目标，`repair` 不会自动轮换。可以通过环境变量
`REALITY_TARGET_CANDIDATES` 覆盖默认目标；多个目标使用空格分隔，并按顺序探测。

自定义示例：

```bash
bash ./install.sh install \
  --reality-target www.example.com:443 \
  --reality-sni www.example.com
```

要求：

- target 必须为 `HOST:PORT`。
- IPv6 target 必须写成 `[IPv6]:PORT`。
- SNI 必须是 ASCII 或 Punycode 域名。
- SNI 必须存在于目标站点返回证书的 SAN 中。
- target 不得指向本机。
- 服务器必须能在 15 秒内完成目标站点 TCP/TLS 探测。

预期结果：探测通过后才生成 Xray 配置；证书不匹配、目标不可达或指向本机
时安装会停止。

### Hysteria2 证书、域名和伪装

不传新参数时保持兼容默认值：

```text
证书模式：self-signed
TLS SNI： xiao.local
主链路：  标准 QUIC/HTTP/3 外观
伪装目标：https://www.bing.com/
```

自签名模式依靠 `insecure=1` 与证书指纹/SPKI pin 组合生成客户端配置。
它能加密流量，但 `xiao.local` 不是公共可信域名，外观和可验证性都弱于自有
域名加公共证书。

拥有域名时，推荐使用内置 ACME HTTP-01：

```bash
bash ./install.sh install \
  --server-host node.example.com \
  --hysteria-domain node.example.com \
  --hysteria-cert-mode acme-http \
  --hysteria-acme-email admin@example.com \
  --hysteria-masquerade-url https://www.bing.com/
```

要求和预期结果：

- `node.example.com` 必须解析到这台 VPS，且公网能够访问 `80/TCP`。
- 本机和云防火墙都必须放行 `80/TCP`；端口被其他进程占用时安装停止。
- Hysteria2 自行申请并续期公共证书，ACME 数据保存在 `/opt/xiao/acme`。
- 客户端链接不再包含 `insecure=1` 或自签名 pin。
- 未通过 Hysteria2 认证的 HTTP/3 请求会反向代理到所设 HTTPS URL。

已有证书时可使用 custom 模式：

```bash
bash ./install.sh install \
  --server-host node.example.com \
  --hysteria-domain node.example.com \
  --hysteria-cert-mode custom \
  --hysteria-cert /root/certs/fullchain.pem \
  --hysteria-key /root/certs/privkey.pem
```

脚本会验证证书解析、SAN、剩余有效期和私钥匹配，然后把证书复制到
`/opt/xiao/certs`。源证书后续续期不会自动同步；续期后必须使用相同参数
重新运行 `install`。重新配置前会创建快照，失败时恢复原节点。

`--hysteria-port PORT` 可指定主服务 UDP 端口。主服务不启用混淆，保留标准
HTTP/3 外观和最低额外开销。`--hysteria-masquerade-url` 只接受不含用户密码
的 HTTPS URL。

### Hysteria2 ECH

ECH 用于加密 QUIC/TLS ClientHello 中的真实 SNI，只影响支持 ECH 的客户端：

```bash
bash ./install.sh install \
  --hysteria-domain node.example.com \
  --hysteria-cert-mode acme-http \
  --hysteria-acme-email admin@example.com \
  --hysteria-ech-public-name cloudflare-ech.com
```

约束和预期结果：

- ECH 不能与 `self-signed` 模式组合。
- public name 必须是 ASCII/Punycode 域名；它是外部可见的诱饵 SNI。
- 脚本下载固定 sing-box `v1.13.12`，验证内置 SHA-256 后生成 ECH 密钥；
  sing-box 不会常驻或成为管理依赖。
- `/opt/xiao/output/hysteria2-ech.txt` 单独保存带 `ech=` 参数的链接。
- 不带 ECH 的主节点仍可连接，因此通用订阅不会被强制改成 ECH。
- `--hysteria-no-ech` 可在重新配置时关闭 ECH。

ECH 只隐藏 SNI，不隐藏服务器 IP、UDP/QUIC 流量特征，也不承诺不会封锁。

### Salamander 备用服务和端口跳跃

备用服务独立于低延迟主链路，使用单独密码、自签名证书和 Salamander：

```bash
bash ./install.sh install \
  --hysteria-fallback salamander \
  --hysteria-fallback-port 8443 \
  --hysteria-hop-ports 20000-20100
```

预期结果：

- 新增 `xiao-hysteria2-fallback.service`，监听 `8443/UDP`。
- 创建安装器专属 nftables 表 `inet xiao_hysteria_hop`，把
  `20000-20100/UDP` 重定向到备用端口。
- 启用 `xiao-hysteria2-hop.service` oneshot 辅助单元，确保重启后恢复该表。
- 主 Hysteria2 服务和 Reality 不改变协议或延迟路径。
- 原生多端口链接写入 `hysteria2-fallback.txt`；Mihomo 和 sing-box 配置
  包含使用固定备用端口的节点。
- 云防火墙应放行 `8443/UDP` 和整个 `20000-20100/UDP` 范围。

端口范围最多 1000 个端口。脚本不会给长期运行的 Hysteria2 服务授予
`CAP_NET_ADMIN`，只有短时 oneshot 辅助单元拥有建立规则所需能力。卸载或
关闭跳跃时只删除该项目记录拥有的表和辅助 unit。

使用 `--no-hysteria-hop` 可保留备用服务但关闭跳跃；使用
`--no-hysteria-fallback` 可关闭备用服务。Salamander 会使该备用流量不再呈现
标准 HTTP/3 外观，所以它是网络封锁时的备选路径，不是主链路的“叠加增强”。

### `--client`

指定安装完成后展示哪类客户端信息：

```bash
bash ./install.sh install --client shadowrocket
```

支持值：

```text
shadowrocket
v2rayn
v2rayng
mihomo
sing-box
all
skip
```

该参数只控制终端展示内容，不会减少生成的输出文件。

- 交互终端未指定时，会显示客户端选择菜单。
- 非交互安装未指定时，默认展示 Shadowrocket 链接。
- `skip` 只跳过终端凭据展示，节点和配置仍会保存。

### `--manage-firewall`

这是默认模式：

```bash
bash ./install.sh install --manage-firewall
```

预期行为：

- 已启用 UFW：添加缺失的精确 `端口/协议` 规则。
- 已启用 firewalld：添加缺失的永久端口规则并 reload。
- 检测到自定义 nftables/iptables：只提示，不自动改动。
- 没有活动防火墙：只提示，不主动启用防火墙。

脚本不会操作 VPS 服务商的云防火墙或安全组。
重新配置已有 Xiao 安装且未显式传入这两个防火墙参数时，会沿用状态中记录的
`auto` 或 `none` 模式，并清理已不再需要的旧项目端口规则。

### `--no-firewall`

```bash
bash ./install.sh install --no-firewall
```

预期结果：不修改主机防火墙，并提示手动放行实际 TCP、UDP 端口。该参数也
不会修改云防火墙。

### 内核 BBR + `fq`

安装和修复默认加载内核 BBR，并写入独立的托管配置：

```text
/etc/sysctl.d/99-xiao-bbr.conf
```

运行时设置为 `net.ipv4.tcp_congestion_control=bbr` 和
`net.core.default_qdisc=fq`。脚本会在 `state.json` 中记录修改前的两个值；
首次安装失败或完整卸载时删除托管文件并恢复原值。若同名配置文件已存在但不在
Xiao 状态中，脚本会拒绝覆盖。只卸载单个协议时保留该配置。

### `--force-replace`

```bash
bash ./install.sh install --force-replace
```

仅用于明确接受处理现有 Xray、Hysteria2 或 3X-UI 冲突的场景。
它不会接管缺少有效 `state.json` 的 `/opt/xiao`；这种目录无法确认归属，
必须先人工核对并迁走。

预期行为：

- 列出检测到的冲突。
- 将可备份的现有配置或 unit 复制到
  `/opt/xiao/backup`。
- 首次安装失败时按状态记录尝试恢复备份并清理本次创建的 Xiao 资源。

它不是通用整机备份功能，不能替代 VPS 快照。

## 7. 验证安装结果

### 查看项目状态

```bash
xiao status
```

正常结果类似：

```text
Xiao Node Installer 状态

TCP congestion control: bbr
Default qdisc: fq
Reality service: active
Reality port: 443/TCP
Hysteria2 service: active
Hysteria2 port: 443/UDP
Hysteria2 证书：acme-http, SNI: node.example.com, ECH: true
输出目录：/opt/xiao/output
```

只安装一个协议时，另一个协议显示 `not installed`，且不会显示空端口。

启用备用服务时还会显示 `Hysteria2 fallback service`、备用 UDP 端口、
Salamander 和端口跳跃范围；启用跳跃时还会显示
`Hysteria2 hop service: active`。

`status` 只读取已有的 `/opt/xiao/state.json`，不会创建目录或空状态文件。
状态文件缺失、是符号链接、JSON 无效或记录的根目录不匹配时，命令会报错退出。

### 单独验证 systemd

```bash
systemctl is-active xiao-xray.service
systemctl is-active xiao-hysteria2.service
systemctl is-enabled xiao-xray.service
systemctl is-enabled xiao-hysteria2.service
```

默认双协议安装时，预期四条命令分别返回：

```text
active
active
enabled
enabled
```

启用备用服务时，再验证：

```bash
systemctl is-active xiao-hysteria2-fallback.service
systemctl is-enabled xiao-hysteria2-fallback.service
```

启用端口跳跃时，辅助单元也应为 `active`、`enabled`：

```bash
systemctl is-active xiao-hysteria2-hop.service
systemctl is-enabled xiao-hysteria2-hop.service
```

### 验证端口监听

先从 `status` 获取实际端口，再执行：

```bash
ss -lntup
```

预期（只检查已安装协议）：

- Reality 的实际端口出现在 TCP 监听中。
- Hysteria2 的实际端口出现在 UDP 监听中。

TCP 与 UDP 是两套独立监听，不能只检查其中一项。

### 验证管理脚本独立性

安装成功后：

```bash
test -x /opt/xiao/app/install.sh
test -x /usr/local/bin/xiao
xiao --help
```

预期三条命令均返回成功。此后最初上传的 `install.sh` 不再是日常管理
所必需的文件。

## 8. 查看和导入节点

交互式查看：

```bash
xiao show
```

指定客户端：

```bash
xiao show --client shadowrocket
xiao show --client v2rayn
xiao show --client v2rayng
xiao show --client mihomo
xiao show --client sing-box
xiao show --client all
```

各选项预期内容：

| 客户端值 | 预期展示 |
|---|---|
| `shadowrocket` | 已安装协议的链接及已启用的 Salamander 备用链接 |
| `v2rayn` | 已安装协议的推荐链接和推荐订阅路径 |
| `v2rayng` | 已安装协议的兼容链接和兼容订阅路径 |
| `mihomo` | 完整 Mihomo 配置和 Proxy Provider 路径 |
| `sing-box` | modern、legacy 完整配置及 outbounds 路径 |
| `all` | 全部链接（含已启用的 ECH/Salamander）、订阅、二维码和配置路径 |
| `skip` | 只显示输出目录和稍后查看提示 |

`show` 只读取已有凭据，不会轮换 UUID、密钥、密码或端口。

## 9. 输出文件

输出目录：

```text
/opt/xiao/output
```

主要文件：

| 文件 | 用途 |
|---|---|
| `reality.txt` | VLESS Reality 链接；仅安装 Reality 时存在 |
| `hysteria2-secure.txt` | Hysteria2 推荐链接；仅安装 Hysteria2 时存在 |
| `hysteria2-compat.txt` | Hysteria2 最大兼容链接；仅安装 Hysteria2 时存在 |
| `hysteria2-hy2-alias.txt` | `hy2://` 备用别名；仅安装 Hysteria2 时存在 |
| `hysteria2-ech.txt` | 可选的原生 ECH 链接，不进入通用订阅 |
| `hysteria2-fallback.txt` | 可选的 Salamander/多端口备用链接，不进入通用订阅 |
| `share-links.txt` | 所有已安装协议的推荐链接 |
| `subscription-recommended-raw.txt` | 已安装协议的推荐原始订阅 |
| `subscription-recommended-base64.txt` | 已安装协议的推荐 Base64 订阅 |
| `subscription-compat-raw.txt` | 已安装协议的兼容原始订阅 |
| `subscription-compat-base64.txt` | 已安装协议的兼容 Base64 订阅 |
| `mihomo-complete.yaml` | Mihomo 完整配置 |
| `mihomo-provider.yaml` | Mihomo Proxy Provider |
| `sing-box-complete-modern.json` | 现代 sing-box 完整配置 |
| `sing-box-complete-legacy.json` | 旧版 sing-box 兼容配置 |
| `sing-box-outbounds-modern.json` | 现代 sing-box outbounds |
| `sing-box-outbounds-legacy.json` | 旧版 sing-box outbounds |
| `install-summary.txt` | 安装端口、目标站点和兼容性摘要 |
| `*-qr.png` | 可选 PNG 二维码 |

`subscription-raw.txt`、`subscription-base64.txt` 是兼容版订阅别名；
`sing-box-complete.json`、`sing-box-outbounds.json` 是 modern 版别名。

输出目录预期权限为 `0700`，普通输出文件预期权限为 `0600`，归
`root:root` 所有。

这些文件包含节点凭据。不要把它们提交到 GitHub、公开 Issue、聊天群、
工单、截图或日志收集系统。

## 10. 日常管理

### 查看状态

```bash
xiao status
```

### 查看节点

```bash
xiao show --client all
```

### 修复安装

```bash
xiao repair
```

`repair` 会：

- 先校验 `state.json` 是否包含完整的节点身份、Reality 密钥和必要端口；
  状态缺失或不完整时直接停止，不用新凭据覆盖原节点。
- 将旧 `v0.1.0` 状态原子迁移到当前结构，不轮换已有节点凭据。
- 重新确保已安装协议对应的隔离服务用户存在。
- 复核固定版本二进制的 SHA-256；缺失、不匹配或版本不符时重新下载并校验。
- 根据 `state.json` 重写已安装协议和已启用的备用服务配置；
  自签名证书缺失时才重新生成，ACME 和 ECH 状态继续沿用。
- 重新应用权限和 systemd unit。
- 按原状态中的 `auto` 或 `none` 模式恢复主机防火墙处理。
- 重新启动并验证所有已安装协议，以及已启用的备用服务。
- 重新生成客户端输出。
- 恢复 `/opt/xiao/app/install.sh` 和 `/usr/local/bin/xiao` 管理入口。

现有 `state.json` 完整时，修复会保留已有 UUID、Reality 密钥、Short ID、
Hysteria2 密码和端口。Hysteria2 证书文件缺失时会生成新证书，其证书指纹
和 SPKI pin 会随之更新，随后客户端输出也会同步更新。

预期成功结果：

```text
修复完成。
```

随后再次运行：

```bash
xiao status
```

所有已安装协议和已启用的备用服务应恢复为 `active`。

### 手动重启

```bash
systemctl restart xiao-xray.service
systemctl restart xiao-hysteria2.service
systemctl restart xiao-hysteria2-fallback.service  # 仅启用时
```

手动重启不会重新生成节点凭据。

## 11. 日志与故障排查

查看 systemd 日志：

```bash
journalctl -u xiao-xray.service -n 100 --no-pager
journalctl -u xiao-hysteria2.service -n 100 --no-pager
journalctl -u xiao-hysteria2-fallback.service -n 100 --no-pager
```

安装器诊断日志位于：

```text
/opt/xiao/logs
```

### 服务 active，但客户端无法连接

依次检查：

1. `xiao status` 中的实际端口。
2. 云防火墙、安全组和前置 ACL。
3. 主机防火墙是否分别放行 TCP 和 UDP。
4. Reality 的 TCP 监听与 Hysteria2 的 UDP 监听。
5. 客户端是否导入了正确的推荐版或兼容版配置。
6. VPS 服务商或当前网络是否限制 UDP。
7. 域名是否解析到正确的 VPS 地址。

### 自动选择了非 443 端口

说明对应协议的 `443/TCP` 或 `443/UDP` 已被占用。脚本会显示占用者并选择
下一个空闲候选端口。

预期处理：

- 在云防火墙中放行脚本实际选择的端口。
- 确认客户端配置使用相同端口。
- 注意部分网络对非 443 端口的兼容性可能更差。

### Reality target 探测失败

常见原因：

- target 无法从 VPS 访问。
- SNI 与目标证书 SAN 不匹配。
- target 指向 VPS 自身。
- target 格式错误。
- 目标站点阻断服务器所在地区或 IP。

换用证书、SNI 和网络可达性均正常的站点后重新安装。

### ACME 服务启动失败

依次检查：

1. `--hysteria-domain` 的 A/AAAA 记录是否指向这台 VPS。
2. `80/TCP` 是否被 Web 服务占用。
3. 主机防火墙、云防火墙和安全组是否允许公网访问 `80/TCP`。
4. `journalctl -u xiao-hysteria2.service -n 100 --no-pager` 的 ACME 错误。
5. VPS 系统时间和 CA 网络可达性。

不要用 `insecure` 或关闭证书验证来掩盖 ACME 失败。需要保留现有 Web 服务
时，使用外部 DNS-01/证书工具签发证书，再选择 `custom` 模式。

### 备用链接无法连接

- 云防火墙必须放行客户端链接中的整个 UDP 跳跃范围。
- Mihomo/sing-box 生成配置使用固定备用端口，该端口也必须放行。
- 检查 nftables 表：`nft list table inet xiao_hysteria_hop`。
- 检查备用服务：`systemctl status xiao-hysteria2-fallback.service`。
- 如果客户端不支持 URI 的多端口格式，使用生成的 Mihomo/sing-box 固定端口
  配置，或重新安装时加 `--no-hysteria-hop`。

### 检测到已有 Xray、Hysteria2 或 3X-UI

默认结果是停止安装。这是保护行为，不是脚本故障。

优先选择一台干净 VPS。如果确实需要替换，应先做 VPS 快照，再审查冲突
清单和 `--force-replace` 的备份范围。

### 输出目录缺失

```bash
xiao repair
xiao show --client all
```

预期修复后重新生成输出文件。

### 哈希验证失败

脚本会停止安装，不会继续执行未经验证的二进制。不要关闭校验或使用
`curl -k` 绕过 TLS。检查网络代理、缓存、下载源和系统时间后重试。

## 12. 卸载

执行：

```bash
xiao uninstall
```

不带参数会完整卸载。只卸载一个协议并保留另一个：

```bash
xiao uninstall --protocol reality
xiao uninstall --protocol hysteria2
```

局部卸载会停止并删除所选协议的服务、二进制、配置和项目创建的服务账户，
然后重新建立剩余协议的防火墙规则、服务与客户端输出。卸载的是最后一个已安装
协议时，脚本自动转为完整卸载。`hy2` 可作为 `hysteria2` 的简写。

完整卸载预期删除或撤销：

- 脚本记录为自己创建的 UFW/firewalld 规则。
- 所有 Xiao systemd 服务、可选备用服务及其 unit。
- 安装器记录拥有的 `inet xiao_hysteria_hop` nftables 表及其 oneshot unit。
- 脚本记录为自己创建的服务账户。
- `/opt/xiao`。
- `/usr/local/bin/xiao`。

预期保留：

- 3X-UI。
- 用户原有的 Xray、Hysteria2 和 Web 服务。
- SSH、Fail2ban，以及 Xiao 未管理的其他 sysctl 配置。
- 未由本脚本记录创建的防火墙规则。
- VPS 服务商侧的云防火墙和安全组。

卸载需要有效的 `/opt/xiao/state.json` 来确认操作范围。如果状态
文件缺失或记录的根目录不匹配，脚本会拒绝卸载。

成功时预期看到：

```text
已卸载 Xiao Node Installer。
```

验证：

```bash
systemctl status xiao-xray.service \
  xiao-hysteria2.service \
  xiao-hysteria2-fallback.service \
  xiao-hysteria2-hop.service --no-pager
command -v xiao
test ! -e /opt/xiao
```

预期四个项目 unit 均不存在，`command -v` 无输出，最后一条命令返回成功。

## 13. 最终成功检查表

部署完成应同时满足：

- `xiao status` 显示所有已安装协议的服务都是 `active`。
- systemd 显示所有已安装协议的服务都是 `enabled`。
- 启用备用服务时，它也必须同时为 `active`、`enabled`。
- Reality 实际端口存在 TCP 监听。
- Hysteria2 实际端口存在 UDP 监听。
- 启用端口跳跃时，专属 nftables 表存在且云防火墙已放行整个 UDP 范围。
- 云防火墙放行对应的 TCP、UDP 端口。
- `/opt/xiao/output` 中存在非空节点和配置文件。
- 实际客户端能够连接每个已安装协议。
- 初始安装脚本移走后，`xiao status` 仍能正常运行。

只有最后的真实客户端连接测试能够验证运营商网络、云防火墙、UDP 可用性
和客户端兼容性。服务显示 `active` 只能证明服务器本地部署通过。

---

## 14. `sb-cf.sh`（原生 Sing-box 五/六协议 + Cloudflare 自动化）

仓库同时提供独立的 [`sb-cf.sh`](sb-cf.sh)（`v2.0.0`），适用于域名已托管在 Cloudflare、希望一次性部署 `Sing-box` 多协议并自动完成 DNS 解析、DNS-01 证书与可选固定 Argo 隧道的场景。

### 外部依赖与安全边界

`sb-cf.sh` 为纯原生单文件 Bash 脚本，不下载或调用任何第三方个人封装脚本，仅访问以下官方端点：

- Cloudflare API v4（`api.cloudflare.com`，API Token 写入 `0700` 临时 `curl -K` 文件，不暴露在进程命令行参数中）
- `acme.sh` 官方安装源（`get.acme.sh`，通过 Cloudflare DNS-01 签发 Let's Encrypt EC-384 证书，无需占用 `80/TCP`）
- `SagerNet/sing-box` 官方 GitHub Releases（支持 SHA-256 摘要校验与落盘前 `sing-box check` 配置验证）
- `cloudflare/cloudflared` 官方 GitHub Releases（仅在启用第 6 个 Argo 节点时按需下载）

### Cloudflare API Token 权限要求

- 基础五协议（必填）：`Zone -> Zone -> Read` + `Zone -> DNS -> Edit`
- 第 6 个固定 Argo 隧道节点（可选）：额外勾选 `Account -> Cloudflare Tunnel -> Edit`（默认 `--argo` 为 `auto`，有权限自动创建独立一级子域名小黄云 CNAME，无权限自动跳过且不影响其余五协议）

### 常用部署命令

交互输入凭据（推荐，不在 Shell 历史中留下 Token）：

```bash
curl -fsSL --proto '=https' --tlsv1.2 \
  'https://raw.githubusercontent.com/topxiao/node-installer/main/sb-cf.sh' |
  sudo bash -s -- \
    --domain 'node1.example.com' \
    --reality-port '443' \
    --hy2-port '443' \
    --ufw \
    --fail2ban
```

环境变量非交互部署：

```bash
sudo CF_ACCOUNT_ID='<YOUR_CF_ACCOUNT_ID>' \
  CF_API_TOKEN='<YOUR_CF_API_TOKEN>' \
  bash sb-cf.sh --domain 'node1.example.com'
```

### 运行时目录与输出文件

`sb-cf.sh` 的所有配置与产物集中存放在 `/etc/sb-cf`：

| 路径 | 用途 |
|---|---|
| `/etc/sb-cf/config.json` | 服务端 Sing-box 五协议配置 |
| `/etc/sb-cf/state.json` | 部署域名、IP 模式与 Argo 状态元数据 |
| `/etc/sb-cf/cert/cert.crt`、`private.key` | Let's Encrypt 域名证书与私钥（`0600`） |
| `/etc/sb-cf/links.txt` | 五/六协议聚合分享链接（可直接粘贴到 `#yaml` 转换工具） |
| `/etc/sb-cf/mihomo.yaml` | Mihomo / Clash Verge Rev 客户端配置 |
| `/etc/sb-cf/sing-box-client.json` | Sing-box `v1.12+` / `v1.14+` 客户端配置 |

### 日常运维与卸载

本地执行过 `sb-cf.sh` 后会自动安装 `/usr/local/bin/sb-cf`，后续日常运维无需再次提供 Cloudflare Token：

```bash
sb-cf --status        # 只读体检服务状态、证书到期时间、端口监听并打印全部链接
sb-cf --refresh       # 重新检测公网 IP 并刷新 links.txt / mihomo.yaml / sing-box-client.json
sb-cf --rotate-uuid   # 重置全协议 UUID、Reality 密钥对与 WS 路径
sb-cf --uninstall     # 停止并移除 sing-box / argo 服务与 /etc/sb-cf（保留 acme.sh、SSH、Swap 与防火墙规则）
```
