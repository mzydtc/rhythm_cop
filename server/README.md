# BeatPeck 联网后端

## 一键启动

在仓库根目录用 PowerShell 7 执行 `pwsh -File server/start-local.ps1`。脚本按需构建后端、安装前端依赖，复用已有的本机服务，并保留 SQLite 数据。联调云函数时执行 `pwsh -File server/start-local.ps1 -ApiProxyTarget 'https://你的函数域名'`，此模式只启动前端。若 Vite 已运行，更换代理地址前请先停止原进程。

## 本地启动

已配置的本地测试环境可从仓库根目录执行 `pwsh -File server/start-test.ps1`，
复用 `target/local-test-credentials.json` 中的管理员凭据。首次使用会生成随机凭据；
该文件及 MFA 密钥均在 Git 忽略目录内。此入口使用当前 `beatpeck.db`，不清空已有服务端数据。

启动后执行 `python server/seed-local-test-data.py`，通过正式注册和授权接口
创建 `tester@example.test`，再写入 2 个项目、4 个条目、当天及周计划、20 条练习记录、
3 份 MusicXML 谱例和 1 段 8 秒合成录音。账号密码见上述凭据文件。
脚本只连接本机模拟投递服务；固定的测试数据标识和日期保存在 `target/local-test-fixture.json`，
重复运行不会重复追加练习记录，但会恢复测试项目与计划的预设内容。
启用 MFA 并通过脚本绑定后，执行 `python server/seed-local-test-data.py --totp` 可获取测试管理员当前的六位验证码。


需要 Java 21 和 Maven 3.9。进入 `server` 后执行以下命令。设置一个至少 12 字符的管理员密码，密码以 UTF-8 编码后的长度上限为 72 字节。

```powershell
$env:RHYTHM_ADMIN_PASSWORD = '换成自己的长密码'
mvn package
java -jar target/beatpeck-server-0.1.0.jar
```

后端默认在 `http://127.0.0.1:8080` 提供 API。默认 `local` 配置只监听本机，数据库为当前目录的 `beatpeck.db`。新用户设置密码后注册成功，管理员在「注册审核」点击「通过」后即可登录。旧版未设置密码的申请需重新注册。

本地和 Docker Compose 默认关闭管理员 MFA，使用账号和密码即可进入管理台。
直接运行 `production` 配置时默认开启。可通过环境变量 `RHYTHM_ADMIN_MFA_ENABLED` 切换。

## 部署 JAR 和更新 Docker 运行环境

首次部署前，在服务器创建 `/srv/beatpeck/.env` 并设为 `0600`，填入
`RHYTHM_ADMIN_PASSWORD` 和 `RHYTHM_MFA_KEY`。如需首次绑定管理员 MFA，
再填入 `RHYTHM_MFA_BOOTSTRAP_TOKEN`。用 `openssl rand -hex 32` 生成独立的 MFA 加密密钥，
用 `openssl rand -base64 32 | tr '+/' '-_' | tr -d '='` 生成 43 字符的初始化凭据。
升级时保留原 MFA 加密密钥。旧安装器生成的 64 字符十六进制初始化凭据无法通过校验，
尚未绑定时重新生成该凭据，已绑定时移除它。首次绑定成功后从环境中移除初始化凭据并重建容器。

日常开发在本机使用 Java 21 和 Maven 3.9。从仓库根目录执行：

```powershell
pwsh -File server/deploy-docker.ps1
```

脚本在本地构建 Spring Boot JAR，然后按文件拆分依赖、应用类和资源。
首次通过 SSH 向 `root@47.93.227.43:22` 上传完整内容，后续按 SHA-256 上传服务器
缺少的文件及新版清单。服务器从清单组装独立版本，Compose 只读挂载当前版本并重建
API 容器。探活失败时恢复上一版本和 Compose 配置并重新探活。
服务器将同步缓存和发布目录分别保存在 `/srv/beatpeck/objects` 和
`/srv/beatpeck/releases`。SSH 和 SCP 可能分别提示输入密码。

首次部署或 Java 运行环境有变更时，执行 `pwsh -File server/deploy-docker.ps1 -FullImage`。
脚本同时上传运行时 Dockerfile 和构建上下文过滤文件，由服务器运行 `docker build --pull`。
镜像默认使用服务器架构，可通过 `-Platform` 指定。服务器需要 Docker Compose 和 flock，
构建时需要能访问基础镜像仓库及系统软件包源。

### 公网入口

1. 在升级旧实例前，先在云安全组关闭公网 TCP `18083`，避免部署回滚时恢复旧端口映射。
   新版 Compose 仅在宿主机 `127.0.0.1:18083` 提供 API，宿主机探活地址为
   `http://127.0.0.1:18083/healthz`。公网客户端使用 HTTPS 443。
2. 在宿主机配置 HTTPS 反向代理。参考 [Nginx 示例](nginx.conf.example)，在 `http` 块中加载，
   替换域名和证书路径，在 `deny all` 前添加管理员的可信 IP 或 VPN 网段。
   管理台使用同源部署，将 `admin-ui/dist/` 的内容放到 `/var/www/beatpeck-admin/`。
   运行 `nginx -t` 通过后再重载。安装脚本仅安装 API，代理和证书需要单独配置。
3. 示例仅公开 `/v1/`，限制管理台、登录和管理 API 的来源，并由代理覆盖转发头。
   示例假设 Nginx 直接接收公网流量，额外使用负载均衡时，需仅信任指定代理传递的客户端 IP。
   下载与版本查询按 IP 合计限制为每秒 2 次、突发 8 次、并发 4 个，全站并发 32 个。
4. Compose 使用 `production` 和原 SQLite 数据库，启用 Secure Cookie。
   测试阶段 Compose 默认关闭管理员 MFA。需要开启时，在 `/srv/beatpeck/.env` 设置
   `RHYTHM_ADMIN_MFA_ENABLED=true` 并重建 API 容器。
   注册审核无需配置邮件或短信服务。

宿主机挂载包括 `/srv/beatpeck/data`（SQLite 的 `beatpeck.db` 及其附属文件）、
`/srv/beatpeck/uploads`（其 `releases/` 子目录保存已上传的程序包）和
`/srv/beatpeck/logs`（应用日志 `beatpeck.log` 及轮转文件）。
数据库与程序包目录应一起备份。程序包目录保持私有，仅由 API 提供下载，确保下架后原链接失效。
录音、谱面和练习进度的持久化数据仍在 SQLite 里。程序回滚不会恢复数据库内容。

### 生成可手动上传的安装包

从本地仓库根目录执行 `pwsh -File server/deploy-docker.ps1 -PackageOnly`。
默认输出 `beatpeck-server-install.tar.gz`，可用 `-PackagePath` 指定输出路径，
或用 `-Jar` 打包已构建的 Spring Boot JAR。打包过程无需 SSH 或本地 Docker。

将压缩包上传到 Linux 服务器后，以 root 执行：

```sh
mkdir -p /root/beatpeck-install
tar -xzf /root/beatpeck-server-install.tar.gz -C /root/beatpeck-install
bash /root/beatpeck-install/install-docker.sh
```

安装包包含应用、依赖、Dockerfile、Compose 和安装脚本。服务器需要已启动的 Docker、
Docker Compose 及可访问的基础镜像仓库和软件包源。安装器在远端构建运行镜像，
创建宿主机挂载目录，启动容器并等待探活。首次安装使用 OpenSSL 生成管理员凭据，
保存在仅 root 可读的 `/srv/beatpeck/.env`。升级沿用已有配置和 SQLite 数据。

## Linux 部署与升级

首次配置好服务器后，从本地仓库根目录运行：

```powershell
pwsh -File server/deploy-remote.ps1 -User 你的SSH用户名
```

本地需要 PowerShell 7、OpenSSH、Java 21 和 Maven 3.9。脚本默认连接
`47.93.227.43:22`，构建后端 JAR、上传到临时目录并通过 sudo 执行升级。
可以用 `-Server` 和 `-Port` 指定其他目标，用 `-IdentityFile` 指定本机 SSH 私钥，
或用 `-Jar` 上传已构建的 JAR。服务器上的 SSH 用户需有部署所需的 sudo 权限。

首次部署先配置并执行 `systemctl daemon-reload`。以下是
`/etc/systemd/system/beatpeck.service` 示例。事先创建专用的 `beatpeck` 系统用户，
将生产变量写入仅管理员可读的 `/etc/beatpeck/server.env`。变量见[切换 PostgreSQL](#切换-postgresql)。

```ini
[Unit]
Description=BeatPeck API
After=network-online.target

[Service]
User=beatpeck
Environment=SERVER_ADDRESS=127.0.0.1
Environment=SERVER_FORWARD_HEADERS_STRATEGY=native
EnvironmentFile=/etc/beatpeck/server.env
WorkingDirectory=/opt/beatpeck
ExecStart=/usr/bin/java -jar /opt/beatpeck/beatpeck-server.jar
Restart=on-failure

[Install]
WantedBy=multi-user.target
```

需要直接在服务器上部署时，也可以手动上传 JAR 和脚本后执行：

```sh
sudo bash deploy.sh beatpeck-server-0.1.0.jar
```

脚本要求 Linux 上有 Bash、systemd、curl 和 flock。它原子替换 JAR，重启服务并检查
`/healthz`。失败时恢复旧 JAR 并再次检查服务。回滚只覆盖 JAR，涉及数据库变更的升级需要
事先备份数据库。首次部署成功后可执行 `sudo systemctl enable beatpeck.service`。

已有部署可以用 `BEATPECK_DEPLOY_DIR`、`BEATPECK_SERVICE` 和 `BEATPECK_HEALTH_URL`
覆盖默认目录、服务名和探活地址。systemd 的 `ExecStart` 应指向部署目录下的
`beatpeck-server.jar`。管理台和乐谱 worker 按各自的部署流程更新。

## 独立 React 管理台

在另一个终端进入 `server/admin-ui`，执行 `npm ci` 和 `npm run dev`，打开 [本地管理台](http://127.0.0.1:5173)。账号为 `admin`。启用 MFA 后，第一次登录需要输入[初始化凭据](#管理员首次绑定)，再用 TOTP 验证器扫码并输入六位验证码。后续登录需要密码和验证码。管理员的浏览器会话保存在数据库中，可跨函数实例续用。

- 本地 API 默认代理到 `http://127.0.0.1:8080`。要联调 SCF，将 `API_PROXY_TARGET` 设置为腾讯云函数 URL 后重启 Vite。对于启用安全 Cookie 的远程后端，设置 `DEV_TLS_KEY` 和 `DEV_TLS_CERT` 使用受本机信任的证书，然后通过 `https://127.0.0.1:5173` 打开管理台。
- 浏览器可以通过设置 `VITE_API_BASE_URL` 直接调用 API。后端的 `RHYTHM_ADMIN_ORIGINS` 填写允许的完整前端 Origin（逗号分隔）。跨站时需要 HTTPS 安全 Cookie 和 `RHYTHM_COOKIE_SAME_SITE=none`，同时受浏览器第三方 Cookie 策略约束。开发时优先使用 Vite 代理。
- `npm run build` 生成独立的 `dist/`，可单独托管。通过反向代理同源转发 `/admin/*`、`/login`、`/logout` 和 `/v1/*`，或在构建时设置直连地址。

分组默认规则可设置功能可用性和每日上限，用户可以单独覆盖。0 表示当天额度为零，用户配额输入留空表示继承。每日用量以 UTC 日期计算。真实云任务接入时，在创建任务的同一事务内扣减额度。

在独立测试数据库上，设置 `RHYTHM_ADMIN_PASSWORD` 后运行 `./smoke-test.ps1 -Channel EMAIL` 或 `./smoke-test.ps1 -Channel SMS`。脚本会创建测试账号并停用它。仅启用 MFA 时执行测试绑定，已绑定时需提供 `RHYTHM_TEST_MFA_SECRET`。

## 切换 PostgreSQL

使用同一个 JAR，将 `SPRING_PROFILES_ACTIVE` 设为 `production`，设置 `JDBC_DATABASE_URL`（例如 `jdbc:postgresql://db:5432/beatpeck`）、`JDBC_DATABASE_USER`、`JDBC_DATABASE_PASSWORD` 和 `RHYTHM_ADMIN_PASSWORD`。两个环境执行同一份建表 SQL。切换配置会连接目标数据库，既有 SQLite 数据需要另做迁移。

生产配置关闭模拟投递，并启用安全 Cookie，管理台通过 HTTPS 访问。部署时设置独立且稳定的高熵 `RHYTHM_MFA_KEY`，用于加密数据库中的 TOTP 密钥。MFA 恢复码和生产迁移版本管理属于后续工作。

## 接口清单

[后端接口清单](API.md)记录当前功能、客户端与管理端接口、鉴权条件和响应约定。

录音、谱面和详细进度当前保存在数据库中。单个录音或谱面包最大 32 MiB，每账号最多 512 MiB。部署网关需要允许相应的上传和下载大小。本地 SQLite 和生产 PostgreSQL 使用同一份建表脚本。

## 管理员首次绑定

启用 MFA 后，首次绑定前在后端进程环境中设置 `RHYTHM_MFA_BOOTSTRAP_TOKEN`。该值是独立生成的 32 字节随机密钥，以无填充 Base64URL 编码。用安全渠道把它交给负责绑定的管理员，在管理台输入后生成 TOTP 二维码。未配置时首次绑定关闭。绑定成功后可移除环境变量并重启，已绑定的验证器继续使用。

PowerShell 7 可用以下命令为本地启动生成凭据。

```powershell
$env:RHYTHM_ADMIN_MFA_ENABLED = 'true'
$env:RHYTHM_MFA_BOOTSTRAP_TOKEN = [Convert]::ToBase64String(
    [System.Security.Cryptography.RandomNumberGenerator]::GetBytes(32)
).TrimEnd('=').Replace('+', '-').Replace('/', '_')
pwsh -File server/start-local.ps1
```

代理部署时应为管理入口设置可信来源限制。应用按直接连接 IP 限制密码尝试，经过代理的请求可能共享同一个来源计数。

## 乐谱解析和排版 worker

Windows 一键启动会构建本地解析器。直接启动子进程只用于绑定 `127.0.0.1` 的 `local` 配置，子进程使用清理后的环境和独立临时目录。手动启动时设置 `RHYTHM_SCORE_PARSER`、`RHYTHM_SCORE_TOOLS` 和 `BEATPECK_NODE` 的绝对路径。

生产 API 使用 `RHYTHM_SCORE_WORKER_URL` 指定的私有 worker 解析和排版乐谱。首发桌面构建使用云端排版，需先部署包含排版路由的 API 和 worker。未配置 worker 时，生产解析和所有排版请求返回 503。从仓库根目录在目标 Linux 架构上构建 worker。

```sh
flutter pub get
mkdir -p server/score-worker/bin
dart compile exe tools/score_import/parse_score.dart -o server/score-worker/bin/parse-score
docker build -f server/score-worker/Dockerfile -t rhythm-score-worker:local .
docker compose -p beatpeck-parser -f server/score-worker/compose.yaml up -d
# 首次接入时，如已有 compose.override.yaml，请合并其中的服务和网络配置。
test -e /srv/beatpeck/compose.override.yaml || install -m 0644 server/score-worker/api.override.yaml /srv/beatpeck/compose.override.yaml
(cd /srv/beatpeck && docker compose up -d --no-deps --wait api)
```

将 API 接入内部网络 `rhythm-score-private`，并将 `RHYTHM_SCORE_WORKER_URL` 设为 `http://score-worker:8081`。worker 不发布公网端口，不需要数据库、SMTP 或管理员密钥。Compose 使用非 root 用户、只读根文件系统和受限临时盘，限制内存、CPU 和进程数。解析进程及其子进程由 seccomp 禁止创建网络套接字。API 网关应允许 8 MiB 乐谱上传、足够的响应时间，并对响应写入也设置超时。

在配置了解析器的独立测试后端上，可运行 `./smoke-test.ps1 -ScoreFiles @('test.musicxml', 'test.gp') -CheckSecurityLimits`，验证首次 MFA 绑定保护、密码限流、解析结果、权限及扣额。
