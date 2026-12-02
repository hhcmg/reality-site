# reality-site：为 3x-ui 准备 REALITY 本机目标

当前版本 **2.0.0**。用于部署 REALITY“偷自己”所需的本机 HTTPS 网站，与 3x-ui 配套使用。

[下载启动脚本](https://github.com/hhcmg/reality-site/releases/latest/download/reality-site.sh) · [提交问题](https://github.com/hhcmg/reality-site/issues)

这个工具在 VPS 上准备一个带有效证书的本机 HTTPS 后端，供 3x-ui 管理的 Xray 使用。网页响应可选择**本地静态页面**或 **302 跳转到外部 HTTPS 网站**：

```text
公网 TCP 443 → 3x-ui 管理的 Xray
                 ├─ REALITY 认证通过 → 代理出口
                 └─ 普通浏览器连接   → 127.0.0.1:8003 → 静态页面 / 302 跳转
```

Xray 的安装、更新、节点配置和路由仍在 **3x-ui 面板**完成。本工具负责网站、证书和可选的当前内核 BBR 设置。

## 运行前准备

- VPS 使用 Debian 12、Ubuntu 22.04 或相应更新版本，以 systemd 管理服务。通过 SSH 登录，部署和管理网站需要 root 权限。
- 将网站域名的 A 记录指向 VPS。如有 AAAA 记录，IPv6 也要能访问这台 VPS。使用 Cloudflare DNS 时把记录设为 **仅 DNS（灰云）**。
- 面板可以和网站使用同一域名。3x-ui 使用自己的面板端口，将公网 TCP `443` 留给 Xray。

## 直接运行

在 VPS 的 **root Bash 终端**中运行下列命令即可打开菜单。使用普通 sudo 账户时，先执行 `sudo -i` 进入 root 终端。

```bash
bash <(curl -fsSL https://github.com/hhcmg/reality-site/releases/latest/download/reality-site.sh)
```

也可以从 [GitHub Releases](https://github.com/hhcmg/reality-site/releases/latest) 下载一个 `reality-site.sh` 上传到服务器，在文件所在目录运行：

```bash
bash reality-site.sh
```

两种方式都从 GitHub 下载与启动脚本匹配的发布包，用脚本内固定的 SHA-256 校验后，从临时目录运行，退出时清理。**上传单个脚本也需要 VPS 能连接 GitHub。** 需要固定使用 v2.0.0 时，将远程命令中的 `releases/latest/download/` 换成 `releases/download/v2.0.0/`。

首次部署选择菜单第 **1** 项。输入网站域名后，按下面的条件选择证书来源：

| 证书来源 | 何时使用 | 以后如何更新 |
|---|---|---|
| 跟随 3x-ui 面板 | 从本机 3x-ui SQLite 数据库读到证书和私钥路径，证书的 SAN 覆盖所填域名，且证书链、有效期和私钥匹配检查通过时默认选中 | 面板沿用原有续期方式，本站自动同步更新后的证书 |
| Cloudflare DNS-01 | 希望为网站单独签发，且域名的 DNS 由 Cloudflare 管理 | 由本站定时检查续期，无需占用公网 80 或 443 |
| 手动导入 | 已有覆盖网站域名的公信任完整证书链和私钥 | 更新后用 `import-cert` 再次导入 |

检测面板证书时只读本机面板设置。面板来源不可用时，向导提供 Cloudflare 或手动导入。**只有选择 Cloudflare 方式才需要 API Token**，权限为 `Zone / Zone / Read` 和 `Zone / DNS / Edit`（或 DNS Write），作用区域应包含网站域名。程序自动查询 Zone ID。手动导入应使用浏览器信任的证书，Cloudflare Origin CA 证书不适用。

按提示填写域名、证书方式和网页响应模式。本地静态模式可以导入自己的 HTML；302 模式填写完整的外部 HTTPS 地址。两种模式都需要自己域名的有效证书。Cloudflare API Token 使用隐藏输入，避免写入命令行历史。程序将需要用于续期的凭据保存在受限目录内，私有文件权限为 `0600`。

网站使用系统 Nginx 程序和独立的 `reality-site.service` 配置。它不会修改系统 Nginx 的已有站点配置。运行前会检查本机目标端口是否可用。

启动脚本使用 Bash、curl、tar、gzip、sha256sum 和系统 CA 证书。部署网站时按需通过 APT 安装 Nginx、OpenSSL、jq、Python 3、dnsutils 等工具。Cloudflare 模式另下载并校验固定版本的 acme.sh；不运行它的系统安装器、不创建其默认 cron 任务。脚本运行需要 `flock`；极简系统若缺少它，请先安装 `util-linux`。

首次安装 Nginx 包时，脚本临时阻止包的默认服务启动，并禁用这个新装的默认服务；只启动独立的网站服务。如果 Nginx 原本已经安装，其默认服务保持原状。如果已有管理员维护的 `policy-rc.d`，脚本会提示先按现有系统策略安装 Nginx，不覆盖该文件。

### 再次运行和更新

日常管理仍使用同一条启动命令。在本地脚本后追加 `status`、`check` 等参数即可直接执行操作，例如 `bash reality-site.sh status`。远程命令也可以在右括号后追加同样的参数。

远程的 `latest` 链接总是取最新发布的启动脚本。使用本地文件时，重新下载启动脚本即可换用新版本。旧版网站可以用 v2 启动菜单，再选第 **1** 项，沿用已有域名、端口、网页和证书，更新证书维护任务。要让已有站点改用可用的面板证书，选第 **11** 项，或执行 `bash reality-site.sh use-panel-cert`。

沿用已有 Cloudflare 配置时，程序更新本地 DNS 验证 hook，保留凭据和区域映射，无需重新输入 Token 或查询区域。只有 DNS Edit 权限的旧 Token 仍可为已配置的当前域名续期；新部署或更换域名时还需 Zone Read 权限。

## 在 3x-ui 中配置节点

在面板添加或编辑入站，设置如下：

| 项目 | 值 |
|---|---|
| 协议 | VLESS |
| 公网监听端口 | `443` |
| 传输 | TCP / RAW |
| 安全 | REALITY |
| 目标 / target | `127.0.0.1:8003`，以脚本实际输出为准 |
| SNI / serverNames | 部署时填写的网站域名，例如 `site.example.com` |
| Xver | `0` |
| 客户端流控 | `xtls-rprx-vision` |
| 密钥、Short ID、客户端 ID | 由面板生成或保留已有设置 |

脚本的 `panel` 命令会显示本站应填写的值。面板版本不同，字段名称可能略有差别。

**目标必须是本机 HTTPS 后端，不能填指向本 VPS 的公网域名加 `:443`，否则会把连接送回 Xray，形成循环。** 也不要填面板的管理端口。

如果 3x-ui 在 Docker 容器中运行，容器里的 `127.0.0.1` 未必是宿主机。上述地址适用于原生安装或共享宿主机网络的部署；其他网络模式需要另行安排 Xray 到网站后端的可达路径，不能直接照填。

保存并使节点配置生效后，浏览器访问 `https://site.example.com` 才能通过公网 `443` 到达本机网站。脚本不会设置防火墙或云平台安全组，请自行保证节点的 TCP `443` 可达。

本项目的网站入口依赖 Xray：停止 Xray，或者将 REALITY 的 `target` 改成外站后，原域名的网站访问会受到影响。这不是独立的网站公网入口。

## 日常操作

下表列出可追加到启动命令后的参数。示例使用 VPS 上的 root 终端和已上传的启动脚本。参数中的文件路径均位于 VPS 上。

| 操作 | 命令参数 |
|---|---|
| 查看状态 | `status` |
| 检查本机网站和证书 | `check` |
| 查看面板应填参数 | `panel` |
| 立即同步面板证书或检查 Cloudflare 证书续期 | `renew` |
| 已部署站点改用当前面板证书 | `use-panel-cert` |
| 导入/替换已有证书 | `import-cert /path/fullchain.pem /path/privkey.pem` |
| 替换静态首页 | `set-page /path/index.html` |
| 使用本地静态页面 | `set-mode static` |
| 使用 302 跳转 | `set-mode redirect 'https://www.example.com/'` |
| 更换域名（面板证书覆盖新域名，或 Cloudflare 自动证书） | `set-domain new.example.com` |
| 更换域名（手动证书） | `set-domain new.example.com /path/fullchain.pem /path/privkey.pem` |
| 开启当前内核 BBR + fq | `bbr` |
| 查看帮助、版本 | `help`、`version` |

例如：

```bash
bash reality-site.sh check
bash reality-site.sh panel
bash reality-site.sh set-page /root/index.html
bash reality-site.sh set-mode redirect 'https://www.example.com/path?from=site&lang=zh'
bash reality-site.sh set-mode static
```

默认首页是单个静态 HTML 文件。自定义页面应将 CSS、JavaScript、图片等资源内嵌在 HTML 中，或者自行使用可访问的外部资源；`set-page` 不会连带复制旁边的资源文件夹。这里不需要 WordPress、PHP 或数据库。

### 两种网页响应模式

| 模式 | 浏览器访问自己域名后发生什么 | 地址栏 |
|---|---|---|
| `static` | 本机 Nginx 返回 `/var/lib/reality-site/www/` 内的静态网页 | 保留自己的域名 |
| `redirect` | 本机 Nginx 返回 HTTP 302，浏览器再直接访问指定外站 | 变成外部地址 |

302 模式将每个请求跳转到所填写的**同一个完整地址**，不会自动拼接原请求的路径或查询参数。命令行中的 URL 应用单引号包围，尤其是包含 `&` 等字符时。仅接受带域名的绝对 `https://` 地址；不接受与本站相同的主机名，以免直接循环跳转。不支持用户名/密码、IP 地址或未经编码的空格等字符；中文路径请先转换成百分号编码。

切换到 302 后，本地 HTML 文件仍保留；`set-page` 仍可更新它，但不会自动改变模式。运行 `set-mode static` 后即可重新显示保存的页面。切换前会校验配置，切换失败时尝试恢复原配置和状态；切换要求网站已经安装完成且独立的网站服务正在运行。

**无论选择哪种模式，3x-ui 中的 REALITY `target` 仍为 `127.0.0.1:8003`，SNI 仍为自己的域名。** 外部跳转地址只写入 Nginx 的 302 响应，不是 REALITY 的目标。切换网页模式沿用当前证书来源，无需更换证书或重启 Xray。

**本地静态页和 302 模式的 REALITY 目标握手都发生在本机 Xray 与 Nginx 之间。** 前提是 `target` 始终指向上述本机 HTTPS 后端（内部端口如有修改，以实际配置为准）。这里说的是 Xray 向目标借用 TLS 握手特征的这一段；客户端与 VPS 上 Xray 的 REALITY 握手仍经过公网。

302 是 TLS 握手完成后才返回的 HTTP 响应。本脚本使用 Nginx 的 `return 302`，只把外部地址写入 `Location` 响应头；Nginx 不会为此连接、下载或等待该外站。普通浏览器收到响应后，才根据跳转地址另行发起请求。因此，**只更换 302 跳转地址，不会因外站距离远、响应慢或不可达而增加 REALITY 的目标握手延迟，也不会直接降低已认证代理连接的传输速度**。外站的选择影响的是浏览器跳转后的页面加载与可用性；如果浏览器通过该节点访问外站，那次访问仍受 VPS 到外站线路的影响。

这与修改面板中的 REALITY `target` 不同：把 `target` 改成外站后，每条新建 REALITY 连接就需要等待该外站的建连及握手响应。上述判断依据本脚本的 Nginx 配置、[Nginx `return` 官方说明](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#return)及 [REALITY 官方握手实现](https://github.com/XTLS/REALITY/blob/8cdf7bf9c7f0/tls.go#L153-L454)。

`check` 会校验本机 TLS 1.3、证书和 HTTP/2，并检查静态模式首页返回 `200`，或 302 模式返回 `302` 且 `Location` 与保存地址一致。检查不会跟随跳转，也不会访问外部目标，不能判断外站是否可用。

面板模式下，systemd 监控所选证书和私钥的源路径，另安排每小时补查。路径含特殊字符时仅使用定时检查。面板续期后，本站校验并同步新的证书，再重载独立的 `reality-site.service`。面板依然使用原来的续期任务。若在 3x-ui 中改用了另一对文件路径，再执行一次 `use-panel-cert` 读取新设置。

Cloudflare 模式配置 systemd 定时任务检查证书续期。`renew` 是检查并按需续期，不保证每次运行都会重新签发证书。导入已有证书后，需要自行提供更新后的 fullchain 和私钥，再运行 `import-cert`；导入模式不代替原证书提供方的续期工具。

### 更换网站域名

先完成网站部署，并给新域名添加指向同一 VPS 的 A 记录，设为 **仅 DNS（灰云）**；如有 AAAA 记录，也需正确指向该 VPS。保留旧域名的 DNS 记录，直到新域名的公网网站和客户端都验证通过。

面板证书模式和 Cloudflare 证书模式均可执行：

```bash
bash reality-site.sh set-domain new.example.com
bash reality-site.sh check
bash reality-site.sh panel
```

面板模式要求当前面板证书也覆盖新域名。Cloudflare 模式沿用已保存的 Cloudflare Token 和 ACME 账户邮箱，**自动查询新域名所属区域并申请证书，无需输入 Zone ID**。支持从 `node.example.org` 换到 `node.example.net` 等跨区域场景，前提是 Token 对新区域同时具有 Zone Read 和 DNS Edit 权限。查询、签发或网站切换失败时，旧站点和旧域名的续期仍保留。命令不会修改 Token 的权限范围。

这里的“不需要 Zone ID”指不需要用户提供它；Cloudflare API 内部仍使用区域 ID，程序负责自动查询与保存。程序在现有 ACME 目录中保存 `cloudflare-zones.json`，按域名分别记录区域 ID；不会在为新域名申请证书时覆盖旧域名的区域。该文件由程序维护，不需要手工编辑。切换失败可能保留新域名的映射和 ACME 候选文件，它们不会改变当前网站或定时续期所使用的域名。

手动证书模式必须同时提供覆盖**新域名**的公信任 fullchain 和私钥，文件要求与 `import-cert` 相同：

```bash
bash reality-site.sh set-domain new.example.com /root/new-fullchain.pem /root/new-key.pem
```

更换后仍保持手动证书模式。面板及 Cloudflare 模式直接使用新域名参数。需要切换证书来源时，使用 `use-panel-cert` 跟随面板，或用 `import-cert` 切到手动导入。

更换要求安装已完成、独立的网站服务正在运行。程序先准备并校验新证书与 Nginx 配置，再切换并检查本机 HTTPS；失败时恢复原状态文件、Nginx 配置和证书链接。如果进程中途退出，下次启动管理脚本会根据持久记录恢复未完成的切换。原配置与证书备份保留在受限的数据目录中。

内部端口、自定义 HTML、`static` / `redirect` 模式、完整的 302 目标和证书管理方式均保持不变。如果现有 302 目标的主机名恰好是新域名，会在申请证书前拒绝更换，避免循环跳转；应先用 `set-mode` 调整目标。输入当前域名会直接返回，不重新签发证书或 reload 网站。

本机更换成功后，还需在 **3x-ui 面板**中手动把 REALITY 的 `SNI / serverNames` 改为新域名；`target` 保持脚本输出的 `127.0.0.1:<内部端口>`。同步更新客户端的服务器地址和 SNI，并更新或重新导入订阅中的节点。脚本不会修改 3x-ui、Xray 或客户端配置。

确认 `check` 通过后，再验证 `https://new.example.com/` 的公网访问和客户端连接；都通过后，才删除不再需要的旧域名 DNS 记录。脚本不会自动删除旧 DNS 记录。Cloudflare 自动续期此后仅跟随当前新域名，停止为旧域名续期；旧 ACME 文件与证书代次保留备份，不会撤销（revoke）旧证书。若其他服务仍使用旧域名，请保留它们所需的 DNS 和续期安排。

`import-cert` 在证书初步校验通过后，先保存手动证书模式并停用自动续期，再发布新证书。如果此后发布或加载失败，旧证书会保留，但仍保持手动模式，防止自动续期覆盖人工导入；按报错修复后重新执行导入。

私钥必须与证书匹配，证书必须覆盖当前使用的域名。不要把私钥、Cloudflare Token 或包含它们的备份放到网站目录中。

导入的两个文件须为 root 所有、没有额外硬链接，且不能由组或其他用户写入；不直接接受符号链接。若已有证书使用 `/etc/letsencrypt/live/` 一类链接目录，可先复制为普通文件：

```bash
sudo install -m 600 /etc/letsencrypt/live/site.example.com/fullchain.pem /root/site-fullchain.pem
sudo install -m 600 /etc/letsencrypt/live/site.example.com/privkey.pem /root/site-key.pem
bash reality-site.sh import-cert /root/site-fullchain.pem /root/site-key.pem
```

这里的复制只用于本次导入，今后续期仍需重新导入更新后的文件。

## 端口与目录

| 服务 | 端口 | 管理者 |
|---|---|---|
| 本工具创建的 HTTPS 网站 | 默认 TCP `127.0.0.1:8003`，仅本机 | `reality-site.service` |
| REALITY 公网入口 | 建议 TCP `443` | 3x-ui / Xray |
| 3x-ui 面板 | 保持已有面板端口 | 3x-ui |

本工具不会给网站开放公网 `8003`，也不为它新增公网 `80` 或 `443` 监听。已有系统 Nginx 服务可能有自己的监听端口，应单独检查。

网站默认关闭访问日志（`access_log off`），保留 Nginx 错误日志用于排查。

站点配置、网页、证书和 acme.sh 数据保存在 `/var/lib/reality-site/`。面板及 Cloudflare 模式还在此保存后台证书维护脚本 `cert-worker.sh`，供 systemd 无人值守运行。部署和日常管理均无需在 `/opt` 安装管理程序。

systemd 单元和可选的 sysctl 配置写入 `/etc` 下的相应目录，APT 软件包使用发行版标准路径。

## BBR + fq

`bbr` 只开启 **当前内核已提供的 BBR**，并设置默认队列规则 `fq`；不下载内核、不安装 BBR v3、不修改引导器，也不会自动重启服务器。

默认队列规则的 sysctl 设置不保证立即替换已有网卡上的队列。程序不会强制覆盖现有队列配置；可通过 `tc qdisc show` 查看实际情况。`mq` 根队列下使用 `fq` 子队列也是正常情况。

## 排查

先检查本机准备工作：

```bash
bash reality-site.sh status
bash reality-site.sh check
sudo systemctl status reality-site.service
sudo journalctl -u reality-site.service -n 50 --no-pager
```

本机检查通过，表示本机 HTTPS 后端已准备好，**不代表 3x-ui 的公网入站、DNS、客户端和防火墙也已配置正确**。公网打不开时，继续检查面板中的 `target`、SNI、Xver、公网监听端口及节点运行状态。

本工具不包含 Xray 更新、路由规则导入或 3x-ui 配置同步功能；请继续通过面板管理这些内容。

## 本地验证

在完整的源码检出目录里，可用 `bash lib/manager.sh version` 检查当前开发版本，或以 root 执行 `bash lib/manager.sh` 打开本地源码菜单。该开发入口从相邻源码读取模块与页面。单文件发布入口始终按内置版本下载并校验发布包。

源码附带 `tests/run.sh`，在 Linux 测试环境以 root 运行，需要 Bash、Python 3、OpenSSL、curl、jq 等工具。安装 ShellCheck 后还会执行静态检查。

```bash
sudo bash tests/run.sh
```

系统操作测试使用临时目录和服务/sysctl 替身。网站测试在有 Nginx 时启动临时的 `127.0.0.1:18003` 实例，真实域名迁移测试使用 `127.0.0.1:18004`；结束后停止，不修改系统 Nginx 配置。没有 Nginx 时会明确跳过真实 TLS 测试。可用 `TEST_NGINX_BIN`、`TEST_NGINX_MIME_TYPES` 指定解包的测试程序和 MIME 文件，`TEST_JQ_BIN` 可指定单独的测试 jq 程序。

测试覆盖系统/状态/恢复、证书、网站、模式切换与域名更换。域名测试包括静态及 302 模式保留、Cloudflare 与手动证书参数、同域名无操作、自循环拒绝、证书与 Nginx 失败回滚、状态写入失败和中断恢复。网站测试可使用解包的 Ubuntu Nginx，验证实际 TLS 1.3、ALPN h2、静态页面与 302 的双向切换、准确的跳转地址、隐藏文件保护，以及网页和证书保留。真实域名迁移测试使用私有测试 CA，验证换域名后实际返回的新证书、静态页面与 302 响应，以及迁移后再次导入证书仍能正确生效。失败注入测试不会操作真实 systemd 服务或访问 Cloudflare。

Cloudflare 离线测试覆盖一个 Token 管理多个区域、独立子区域、多级域名后缀、区域查询失败、私有映射文件检查、旧版凭据无网络迁移、跨区域更换域名时保留旧凭据，以及验证 TXT 的创建/清理均使用对应域名的区域。升级 hook 写入失败时也会保留原 hook。

上述自动化测试不使用真实 Cloudflare Token，不验证生产环境的证书签发；部署后仍需检查实际续期和公网节点连通性。
