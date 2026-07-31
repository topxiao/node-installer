# Xiao Node Installer 单文件版使用手册

本文适用于 Xiao Node Installer `v0.1.0`。

生产环境只需要一个文件：

```text
install.sh
```

安装时不依赖原 installer 仓库、核心压缩包或仓库内的 `lib/` 目录。
脚本仍需要联网安装系统依赖，并从 Xray、Hysteria2 的官方固定版本
Release 下载二进制和校验文件。

## 1. 安装后会得到什么

一次正常安装会部署两种入站协议：

| 协议 | 默认端口 | 传输 | 预期服务 |
|---|---:|---|---|
| VLESS Reality | 443 | TCP | `xiao-xray.service` |
| Hysteria2 | 443 | UDP | `xiao-hysteria2.service` |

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
- 两个无登录权限的独立服务用户：`xiao-xray`、`xiao-hysteria`。
- 两个开机自动启动的 systemd 服务。

## 2. 环境要求

已验证的环境：

- Ubuntu 22.04、24.04。
- Debian 11、12。
- `amd64` 或 `arm64`。
- 使用 systemd。
- 能够使用 `apt-get`。
- 拥有 root 权限或可使用 `sudo`。

脚本会安装以下依赖：

```text
ca-certificates curl openssl jq iproute2 tar unzip util-linux
```

`qrencode` 是可选依赖。安装失败不会影响节点运行，只会缺少 PNG 二维码。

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
sudo ss -lntup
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
sudo bash ./install.sh install
```

安装过程预期依次完成：

1. 检查 root 权限、系统版本、CPU 架构和现有环境。
2. 安装最小系统依赖。
3. 检测服务器公网地址。
4. 下载固定版本 Xray、Hysteria2，并校验官方哈希；重装时也会复核已安装
   二进制的版本与 SHA-256。
5. 生成 Reality UUID、X25519 密钥和 Short ID。
6. 探测 Reality 目标站点及其 TLS 证书。
7. 生成 Hysteria2 密码、自签名证书、证书指纹和 SPKI pin。
8. 选择空闲的 TCP、UDP 端口。
9. 创建隔离的服务账户、配置和 systemd unit。
10. 按防火墙模式处理入站端口。
11. 启动两个服务并验证服务账户、配置和端口监听。
12. 安装 `xiao` 管理命令。
13. 生成并验证客户端链接、订阅、二维码和配置文件。

安装成功时，终端会出现类似结果：

```text
Xiao Node Installer 安装完成

Reality
状态：active
端口：443/TCP

Hysteria2
状态：active
端口：443/UDP

再次查看：
sudo xiao show

输出目录：
/opt/xiao/output
```

端口可能不是 `443`，应以脚本实际输出为准。只有两个服务均为 `active`、
相应 TCP/UDP 端口都在监听且输出文件验证通过，脚本才会显示安装完成。

如果首次安装在创建运行时资源后失败，脚本会停止并清理本次创建的 Xiao
服务、unit、服务账户、主机防火墙规则、管理命令和 `/opt/xiao`。使用
`--force-replace` 时还会按记录尝试恢复冲突备份。系统依赖包不会自动卸载。

如果安装前已经存在有效的 `/opt/xiao/state.json`，失败后脚本不会自动删除
现有 Xiao 数据，避免把一次重装故障扩大为卸载；终端会提示检查日志并运行
`sudo xiao repair`。

### 从标准输入安装

脚本支持管道执行：

```bash
curl -fsSL \
  'https://raw.githubusercontent.com/topxiao/node-installer/v0.1.0/install.sh' |
  sudo bash -s -- install
```

不要把 `main`、`latest` 等可变分支地址用于无人值守安装。更稳妥的方式是
先下载、核对哈希，再本地执行。

## 6. 安装参数

完整格式：

```bash
sudo bash ./install.sh install \
  [--client CLIENT] \
  [--force-replace] \
  [--server-host IP_OR_DOMAIN] \
  [--reality-target HOST:PORT] \
  [--reality-sni HOST] \
  [--manage-firewall | --no-firewall]
```

### `--server-host`

手动指定写入客户端配置的服务器地址：

```bash
sudo bash ./install.sh install \
  --server-host 203.0.113.10
```

也可以使用域名或 IPv6：

```bash
sudo bash ./install.sh install \
  --server-host node.example.com
```

适用场景：

- 自动公网 IP 检测失败。
- VPS 在 NAT 后面，需要填写外部地址。
- 希望客户端始终使用域名。

预期结果：生成的 VLESS、Hysteria2 链接中的服务器地址使用指定值。

### `--reality-target` 与 `--reality-sni`

默认值：

```text
target: www.cloudflare.com:443
SNI:    www.cloudflare.com
```

自定义示例：

```bash
sudo bash ./install.sh install \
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

### `--client`

指定安装完成后展示哪类客户端信息：

```bash
sudo bash ./install.sh install --client shadowrocket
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
sudo bash ./install.sh install --manage-firewall
```

预期行为：

- 已启用 UFW：添加缺失的精确 `端口/协议` 规则。
- 已启用 firewalld：添加缺失的永久端口规则并 reload。
- 检测到自定义 nftables/iptables：只提示，不自动改动。
- 没有活动防火墙：只提示，不主动启用防火墙。

脚本不会操作 VPS 服务商的云防火墙或安全组。

### `--no-firewall`

```bash
sudo bash ./install.sh install --no-firewall
```

预期结果：不修改主机防火墙，并提示手动放行实际 TCP、UDP 端口。该参数也
不会修改云防火墙。

### `--force-replace`

```bash
sudo bash ./install.sh install --force-replace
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
sudo xiao status
```

正常结果类似：

```text
Xiao Node Installer 状态

Reality service: active
Hysteria2 service: active

端口：Reality 443/TCP, Hysteria2 443/UDP
输出目录：/opt/xiao/output
```

`status` 只读取已有的 `/opt/xiao/state.json`，不会创建目录或空状态文件。
状态文件缺失、是符号链接、JSON 无效或记录的根目录不匹配时，命令会报错退出。

### 单独验证 systemd

```bash
systemctl is-active xiao-xray.service
systemctl is-active xiao-hysteria2.service
systemctl is-enabled xiao-xray.service
systemctl is-enabled xiao-hysteria2.service
```

预期四条命令分别返回：

```text
active
active
enabled
enabled
```

### 验证端口监听

先从 `status` 获取实际端口，再执行：

```bash
sudo ss -lntup
```

预期：

- Reality 的实际端口出现在 TCP 监听中。
- Hysteria2 的实际端口出现在 UDP 监听中。

TCP 与 UDP 是两套独立监听，不能只检查其中一项。

### 验证管理脚本独立性

安装成功后：

```bash
sudo test -x /opt/xiao/app/install.sh
sudo test -x /usr/local/bin/xiao
sudo xiao --help
```

预期三条命令均返回成功。此后最初上传的 `install.sh` 不再是日常管理
所必需的文件。

## 8. 查看和导入节点

交互式查看：

```bash
sudo xiao show
```

指定客户端：

```bash
sudo xiao show --client shadowrocket
sudo xiao show --client v2rayn
sudo xiao show --client v2rayng
sudo xiao show --client mihomo
sudo xiao show --client sing-box
sudo xiao show --client all
```

各选项预期内容：

| 客户端值 | 预期展示 |
|---|---|
| `shadowrocket` | Reality、Hysteria2 推荐链接；终端条件允许时显示二维码 |
| `v2rayn` | Reality、Hysteria2 推荐链接和推荐订阅路径 |
| `v2rayng` | Reality、Hysteria2 兼容链接和兼容订阅路径 |
| `mihomo` | 完整 Mihomo 配置和 Proxy Provider 路径 |
| `sing-box` | modern、legacy 完整配置及 outbounds 路径 |
| `all` | 全部链接、订阅、二维码和配置路径 |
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
| `reality.txt` | VLESS Reality 链接 |
| `hysteria2-secure.txt` | Hysteria2 推荐链接，包含证书校验信息 |
| `hysteria2-compat.txt` | Hysteria2 最大兼容链接 |
| `hysteria2-hy2-alias.txt` | `hy2://` 备用别名 |
| `share-links.txt` | Reality 与推荐 Hysteria2 链接 |
| `subscription-recommended-raw.txt` | 两节点推荐原始订阅 |
| `subscription-recommended-base64.txt` | 两节点推荐 Base64 订阅 |
| `subscription-compat-raw.txt` | 两节点兼容原始订阅 |
| `subscription-compat-base64.txt` | 两节点兼容 Base64 订阅 |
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
sudo xiao status
```

### 查看节点

```bash
sudo xiao show --client all
```

### 修复安装

```bash
sudo xiao repair
```

`repair` 会：

- 先校验 `state.json` 是否包含完整的节点身份、Reality 密钥和两个端口；
  状态缺失或不完整时直接停止，不用新凭据覆盖原节点。
- 重新确保两个服务用户存在。
- 复核固定版本二进制的 SHA-256；缺失、不匹配或版本不符时重新下载并校验。
- 根据 `state.json` 重写 Reality 与 Hysteria2 配置；仅在 Hysteria2 证书或
  私钥缺失时重新生成证书。
- 重新应用权限和 systemd unit。
- 按原状态中的 `auto` 或 `none` 模式恢复主机防火墙处理。
- 重新启动并验证两个服务。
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
sudo xiao status
```

两个服务应恢复为 `active`。

### 手动重启

```bash
sudo systemctl restart xiao-xray.service
sudo systemctl restart xiao-hysteria2.service
```

手动重启不会重新生成节点凭据。

## 11. 日志与故障排查

查看 systemd 日志：

```bash
sudo journalctl -u xiao-xray.service -n 100 --no-pager
sudo journalctl -u xiao-hysteria2.service -n 100 --no-pager
```

安装器诊断日志位于：

```text
/opt/xiao/logs
```

### 服务 active，但客户端无法连接

依次检查：

1. `sudo xiao status` 中的实际端口。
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

### 检测到已有 Xray、Hysteria2 或 3X-UI

默认结果是停止安装。这是保护行为，不是脚本故障。

优先选择一台干净 VPS。如果确实需要替换，应先做 VPS 快照，再审查冲突
清单和 `--force-replace` 的备份范围。

### 输出目录缺失

```bash
sudo xiao repair
sudo xiao show --client all
```

预期修复后重新生成输出文件。

### 哈希验证失败

脚本会停止安装，不会继续执行未经验证的二进制。不要关闭校验或使用
`curl -k` 绕过 TLS。检查网络代理、缓存、下载源和系统时间后重试。

## 12. 卸载

执行：

```bash
sudo xiao uninstall
```

预期删除或撤销：

- 脚本记录为自己创建的 UFW/firewalld 规则。
- 两个 Xiao systemd 服务及其 unit。
- 脚本记录为自己创建的服务账户。
- `/opt/xiao`。
- `/usr/local/bin/xiao`。

预期保留：

- 3X-UI。
- 用户原有的 Xray、Hysteria2 和 Web 服务。
- SSH、Fail2ban、sysctl。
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
  xiao-hysteria2.service --no-pager
command -v xiao
test ! -e /opt/xiao
```

预期两个服务均不存在，`command -v` 无输出，最后一条命令返回成功。

## 13. 最终成功检查表

部署完成应同时满足：

- `sudo xiao status` 显示两个服务都是 `active`。
- systemd 显示两个服务都是 `enabled`。
- Reality 实际端口存在 TCP 监听。
- Hysteria2 实际端口存在 UDP 监听。
- 云防火墙放行对应的 TCP、UDP 端口。
- `/opt/xiao/output` 中存在非空节点和配置文件。
- 实际客户端能够分别连接 Reality 和 Hysteria2。
- 初始安装脚本移走后，`sudo xiao status` 仍能正常运行。

只有最后的真实客户端连接测试能够验证运营商网络、云防火墙、UDP 可用性
和客户端兼容性。服务显示 `active` 只能证明服务器本地部署通过。
