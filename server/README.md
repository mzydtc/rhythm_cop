# BeatPeck 联网后端

## 一键启动

在仓库根目录用 PowerShell 7 执行 `pwsh -File server/start-local.ps1`。脚本按需构建后端、安装前端依赖，复用已有的本机服务，并保留 SQLite 数据。联调云函数时执行 `pwsh -File server/start-local.ps1 -ApiProxyTarget 'https://你的函数域名'`，此模式只启动前端。若 Vite 已运行，更换代理地址前请先停止原进程。

## 本地启动

已配置的本地测试环境可从仓库根目录执行 `pwsh -File server/start-test.ps1`，
复用 `target/local-test-credentials.json` 中的管理员凭据。首次使用会生成随机凭据；
该文件及 MFA 密钥均在 Git 忽略目录内。此入口使用当前 `beatpeck.db`，不清空已有服务端数据。

启动后执行 `python server/seed-local-test-data.py`，通过正式注册、审核、模拟验证和授权接口
创建 `tester@example.test`，再写入 2 个项目、4 个条目、当天及周计划、20 条练习记录、
3 份 MusicXML 谱例和 1 段 8 秒合成录音。账号密码见上述凭据文件。
脚本只连接本机模拟投递服务；固定的测试数据标识和日期保存在 `target/local-test-fixture.json`，
重复运行不会重复追加练习记录，但会恢复测试项目与计划的预设内容。
执行 `python server/seed-local-test-data.py --totp` 可获取测试管理员当前的六位 MFA 验证码。


需要 Java 21 和 Maven 3.9。进入 `server` 后执行以下命令。设置一个至少 12 字符的管理员密码，密码以 UTF-8 编码后的长度上限为 72 字节。

```powershell
$env:RHYTHM_ADMIN_PASSWORD = '换成自己的长密码'
mvn package
java -jar target/beatpeck-server-0.1.0.jar
```

后端默认在 `http://127.0.0.1:8080` 提供 API。默认 `local` 配置只监听本机，数据库为当前目录的 `beatpeck.db`。邮件和手机号渠道使用模拟投递，验证码在管理员手动发送后显示一次。

## 独立 React 管理台

在另一个终端进入 `server/admin-ui`，执行 `npm ci` 和 `npm run dev`，打开 [本地管理台](http://127.0.0.1:5173)。账号为 `admin`。第一次登录需要输入[初始化凭据](#管理员首次绑定)，再用 TOTP 验证器扫码并输入六位验证码。后续登录需要密码和验证码。管理员的浏览器会话保存在数据库中，可跨函数实例续用。

- 本地 API 默认代理到 `http://127.0.0.1:8080`。要联调 SCF，将 `API_PROXY_TARGET` 设置为腾讯云函数 URL 后重启 Vite。对于启用安全 Cookie 的远程后端，设置 `DEV_TLS_KEY` 和 `DEV_TLS_CERT` 使用受本机信任的证书，然后通过 `https://127.0.0.1:5173` 打开管理台。
- 浏览器可以通过设置 `VITE_API_BASE_URL` 直接调用 API。后端的 `RHYTHM_ADMIN_ORIGINS` 填写允许的完整前端 Origin（逗号分隔）。跨站时需要 HTTPS 安全 Cookie 和 `RHYTHM_COOKIE_SAME_SITE=none`，同时受浏览器第三方 Cookie 策略约束。开发时优先使用 Vite 代理。
- `npm run build` 生成独立的 `dist/`，可单独托管。通过反向代理同源转发 `/admin/*`、`/login`、`/logout` 和 `/v1/*`，或在构建时设置直连地址。

分组默认规则可设置功能可用性和每日上限，用户可以单独覆盖。0 表示当天额度为零，用户配额输入留空表示继承。每日用量以 UTC 日期计算。真实云任务接入时，在创建任务的同一事务内扣减额度。

在独立测试数据库上，设置 `RHYTHM_ADMIN_PASSWORD` 后运行 `./smoke-test.ps1 -Channel EMAIL` 或 `./smoke-test.ps1 -Channel SMS`。脚本会绑定测试 MFA、创建测试账号并停用它。重复运行需要该测试环境的 `RHYTHM_TEST_MFA_SECRET`，或使用新的测试数据库。

## 切换 PostgreSQL

使用同一个 JAR，将 `SPRING_PROFILES_ACTIVE` 设为 `production`，设置 `JDBC_DATABASE_URL`（例如 `jdbc:postgresql://db:5432/beatpeck`）、`JDBC_DATABASE_USER`、`JDBC_DATABASE_PASSWORD` 和 `RHYTHM_ADMIN_PASSWORD`。两个环境执行同一份建表 SQL。切换配置会连接目标数据库，既有 SQLite 数据需要另做迁移。

生产配置关闭模拟投递，并启用安全 Cookie，管理台通过 HTTPS 访问。部署时设置独立且稳定的高熵 `RHYTHM_MFA_KEY`，用于加密数据库中的 TOTP 密钥。邮件发送需要配置 `SPRING_MAIL_HOST`、端口、账号凭据、SMTP 加密选项和 `RHYTHM_EMAIL_FROM`。生产短信供应商、MFA 恢复码和生产迁移版本管理属于后续工作。

## 接口清单

[后端接口清单](API.md)记录当前功能、客户端与管理端接口、鉴权条件和响应约定。

录音、谱面和详细进度当前保存在数据库中。单个录音或谱面包最大 32 MiB，每账号最多 512 MiB。部署网关需要允许相应的上传和下载大小。本地 SQLite 和生产 PostgreSQL 使用同一份建表脚本。

## 管理员首次绑定

首次绑定前，在后端进程环境中设置 `RHYTHM_MFA_BOOTSTRAP_TOKEN`。该值是独立生成的 32 字节随机密钥，以无填充 Base64URL 编码。用安全渠道把它交给负责绑定的管理员，在管理台输入后生成 TOTP 二维码。未配置时首次绑定关闭。绑定成功后可移除环境变量并重启，已绑定的验证器继续使用。

PowerShell 7 可用以下命令为本地启动生成凭据。

```powershell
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
docker compose -f server/score-worker/compose.yaml up -d
```

将 API 接入内部网络 `rhythm-score-private`，并将 `RHYTHM_SCORE_WORKER_URL` 设为 `http://score-worker:8081`。worker 不发布公网端口，不需要数据库、SMTP 或管理员密钥。Compose 使用非 root 用户、只读根文件系统和受限临时盘，限制内存、CPU 和进程数。解析进程及其子进程由 seccomp 禁止创建网络套接字。API 网关应允许 8 MiB 乐谱上传、足够的响应时间，并对响应写入也设置超时。

在配置了解析器的独立测试后端上，可运行 `./smoke-test.ps1 -ScoreFiles @('test.musicxml', 'test.gp') -CheckSecurityLimits`，验证首次 MFA 绑定保护、密码限流、解析结果、权限及扣额。
