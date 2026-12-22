# Xiao Node Installer 开发约定

## 项目目标

本仓库维护 Xiao Node Installer 单文件 Bash 安装器，以及用于生成安装命令的 GitHub Pages 静态网页。

## 目录职责

- `install.sh`：Xiao Node Installer 单文件实现（Xray Reality + Hysteria2），必须保持为可独立执行的 Bash 单文件。
- `sb-cf.sh`：原生 Sing-box 五/六协议 + Cloudflare DNS/ACME/Argo + VPS 优化单文件实现，仅对接官方权威源，零第三方个人脚本依赖。
- `docs/`：GitHub Pages 发布目录，只放无需构建即可运行的静态资源。
- `tests/`：自动化测试；Shell 测试和网页命令生成器测试都放在这里。
- `README.md`：项目概览和最短使用路径。
- `USAGE.md`：完整安装、参数、维护和排障说明。
- `UPSTREAM.md`：上游版本及校验信息。

## 命名与结构

- `install.sh` 函数和变量沿用 `xiao_` / `XIAO_` 前缀约定；`sb-cf.sh` 函数和变量沿用 `sbcf_` / `SBCF_` 前缀约定。
- 网页文件使用 kebab-case；JavaScript 标识符使用 camelCase。
- 网页参数定义和命令生成逻辑集中在 `docs/assets/command-generator.js`，DOM 交互放在 `docs/assets/app.js`。
- 页面使用相对路径，确保能部署在 `https://<user>.github.io/<repo>/` 子路径下。

## 前端约束

- 使用原生 HTML、CSS 和 JavaScript，不引入框架、构建工具、CDN 或运行时依赖。
- 页面必须可在 GitHub Pages 上纯静态运行，不依赖后端服务。
- 用户输入进入 Shell 命令前必须通过统一的 POSIX Shell 单引号转义函数处理。
- 表单必须表达 `install.sh` 的参数互斥和依赖关系，不能生成脚本拒绝的组合。
- 不在页面中收集、保存或上传密钥、密码、Token 等敏感信息。
- 支持键盘操作、清晰焦点样式、移动端布局及 `prefers-reduced-motion`。

## 文档同步

- 新增或修改 `install.sh` 参数时，同步更新 `README.md`、`USAGE.md` 和网页参数定义。
- 调整网页部署目录或方式时，同步更新 `README.md` 的 GitHub Pages 说明。

## 验证命令

修改完成后按影响范围运行：

```bash
bash -n install.sh sb-cf.sh
bash tests/validate_static.sh
bats tests/*.bats
node --test tests/command-generator.test.mjs tests/node-converter.test.mjs
```

网页改动还需在本地静态服务器中检查桌面和移动端布局、参数联动、错误提示及复制按钮。

## 安全边界

- 不提交密钥、Token、密码或真实节点凭据。
- 不通过注释错误、跳过测试或弱化校验来让验证通过。
- 删除文件、修改 CI/CD、发布、部署、推送和历史重写必须先获得用户明确授权。
