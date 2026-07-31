# Xiao Node Installer — Single Script

Xiao Node Installer `v0.1.0` 是一个可读、独立的 Bash 单文件安装器，
用于在 Ubuntu/Debian VPS 上部署 VLESS Reality 和 Hysteria2。完整核心
逻辑已经合并进 `install.sh`，安装时不下载或执行其他项目的脚本源码。

完整安装、验证、客户端导入、维护、排障和卸载说明见
[USAGE.md](USAGE.md)。

Xray 与 Hysteria2 二进制仍按上游设计从各自官方固定 release 下载，
并在安装前验证官方校验文件。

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
  https://raw.githubusercontent.com/topxiao/node-installer/v0.1.0/install.sh
chmod +x install.sh
sudo bash install.sh install
```

脚本也支持从标准输入执行：

```bash
curl -fsSL \
  https://raw.githubusercontent.com/topxiao/node-installer/v0.1.0/install.sh |
  sudo bash -s -- install
```

示例固定到 `v0.1.0` tag，不建议把 `main` 分支用于无人值守安装。

## 安装选项

```text
--client CLIENT
--force-replace
--server-host IP_OR_DOMAIN
--reality-target HOST:PORT
--reality-sni HOST
--manage-firewall
--no-firewall
```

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

TCP 和 UDP 独立检测，因此两种协议可以同时使用数字端口 `443`。

## 安装后管理

```bash
sudo xiao status
sudo xiao show
sudo xiao show --client shadowrocket
sudo xiao repair
sudo xiao uninstall
```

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
- 独立无登录 systemd 服务账户
- systemd 最小能力与文件权限隔离
- 端口冲突检测与候选端口回退
- UFW/firewalld 精确规则管理
- 自定义 nftables/iptables 只提示、不修改
- 强制替换前备份与失败回滚；首次安装失败时清理本次创建的资源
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

## 来源

来源归档、哈希和结构变更见 [UPSTREAM.md](UPSTREAM.md)。
