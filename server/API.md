# 后端接口清单

本地 API 地址为 `http://127.0.0.1:8080`。以下列出当前实现的 44 个 HTTP 方法和路径组合。请求体默认使用 JSON，登录表单和文件上传使用各自指定的类型。表格中的状态码为成功响应。

## 功能状态

| 功能 | 当前实现 |
| --- | --- |
| 用户注册 | 用户提交联系方式和密码后创建待审核账号。管理员通过后即可登录，功能按权限开放。 |
| 用户会话 | 密码登录、轮换令牌、续验并读取权限、退出。管理员可停用账号及撤销其所有设备会话。 |
| React 管理台 | 管理员密码登录和 TOTP 二次验证，管理申请、用户、分组、功能授权、配额，并查看审计记录。当前使用一个配置式 `admin` 账号。 |
| 功能授权与配额 | 全局默认权限、分组规则、用户权限与配额覆盖，以及服务端配额扣减逻辑。 |
| 桌面端联网 | 启动时必须登录，运行期间定期向后端续验并应用权限。校验失败、会话撤销或超时后返回登录页。 |
| 业务功能 | 练习摘要、录音、谱面文件和详细练习进度按账号同步。服务端提供分页历史、累计统计和乐谱节奏解析。旧设备的本机记录尚未自动迁移。 |

## 健康检查和客户端

访问令牌通过 `Authorization: Bearer <token>` 发送。刷新令牌放在请求体。注册和设备接口无需浏览器 Cookie 或 CSRF。

| 方法和路径 | 凭据 | 请求体 | 成功响应 |
| --- | --- | --- | --- |
| `GET /healthz` | 公开 | — | 200，`{"status":"UP"}` |
| `POST /v1/registrations` | 公开 | `channel`（`EMAIL` 或 `SMS`）、`contact`、`password`（至少 12 字符，最多 72 字节，重复账号返回 409 ACCOUNT_EXISTS） | 202，`id`、`state=PENDING_REVIEW`。密码必填，未提交密码不会创建申请 |
| `POST /v1/sessions` | 密码 | `channel`、`identifier`、`password` | 审核前或拒绝后返回 403 `PENDING_REVIEW` 或 `REGISTRATION_REJECTED`，通过后返回 200，`accessToken`、`refreshToken`、`accessExpiresIn`（秒）、`workspace` |
| `POST /v1/sessions/refresh` | 刷新令牌 | `refreshToken` | 200，返回与登录相同的字段并轮换令牌 |
| `GET /v1/session` | 访问令牌 | — | 200，返回 `workspace` 对象 |
| `DELETE /v1/session` | 访问令牌 | — | 204，撤销当前设备会话 |

申请状态为 `PENDING_REVIEW`、`APPROVED`、`REJECTED` 或 `ACTIVATED`。 `workspace` 含 `accountId`、`accountStatus`、`renewAfterSeconds`、`workspaceValidForSeconds` 和 `capabilities`。每个功能项提供 `enabled`、`expiresAt`、`dailyLimit` 和 `remainingToday`。

## 云端练习

使用设备访问令牌。账号由服务端从令牌解析，读取和写入均限该账号。首次写入扣减一单位 `history.sync` 当日配额，相同账号与 ID 重试返回 204，无重复写入或扣额。两种读取均不扣配额。

| 方法和路径 | 权限 | 请求 | 成功响应 |
| --- | --- | --- | --- |
| `POST /v1/history/practices` | `history.sync` | `id`（UUID）、`endedAt`（Unix 秒）、`durationMs`（1 至 86400000）、`label`（最多 160 字符）、`hits`、`onTime`（非负，准时数不超过总数） | 204 |
| `GET /v1/history/practices` | `history.sync` | 可选查询参数 `before` 与 `beforeId`，两者同时传入 | 200，`entries`（同写入字段，每页最多 50 条）、`nextBefore` 和 `nextId` |
| `GET /v1/statistics/practices` | `statistics.advanced` | — | 200，`sessions`、`durationMs`、`hits`、`onTime`，按该账号的全部云端练习摘要汇总 |

无权限时返回 `403 FEATURE_FORBIDDEN`，写入配额耗尽返回 `429 QUOTA_EXHAUSTED`。输入或分页参数无效时返回 400。

## 云端乐谱解析与排版

| 方法和路径 | 权限 | 请求 | 成功响应 |
| --- | --- | --- | --- |
| `POST /v1/scores/parse/{format}` | 设备访问令牌、`score.parse` | `application/octet-stream` 原始文件，最多 8 MiB。格式为 `musicxml`、`xml`、`mxl`、`gp`、`gpx`、`gp3`、`gp4`、`gp5` | 200，`title`（可为空）和 `tracks`。每个声部含 `id`、`name`、从 0 开始的 `notationTrackIndex` 和与桌面端 `RhythmScore` 兼容的 `score` |
| `POST /v1/scores/render/{format}/{track}/{notation}/{mode}` | 设备访问令牌、`score.parse` | 与解析接口相同的文件上传。`track` 为从 0 开始的声部索引，`notation` 为 `standard`、`tablature` 或 `combined`，`mode` 为 `preview`、`playback`、`practice` 或 `practice-preview` | 200，排版 JSON，最多 32 MiB。包含标题、轨道、显示模式及谱页宽高和谱行边界。每页含 `svg`（SVG 字符串）。回放模式同时返回定位数据 |

成功返回解析结果扣一次 `score.parse` 日配额。失败不扣额。客户端在当前登录会话内缓存最近四份解析结果，按内容和格式复用。服务端每次成功请求单独计费。上传文件仅用于本次解析，服务端不建立乐谱库。

排版请求不扣解析配额，使用独立的账号限流计数，与解析共用上传和执行并发限制。排版由 `RHYTHM_SCORE_WORKER_URL` 指定的私有 worker 执行。

缺少权限返回 403，超额返回 `429 QUOTA_EXHAUSTED`。格式不支持返回 400，上传过大返回 413，无法解析返回 422。上传阶段最多 4 个并发请求，读取预算为 15 秒，上传超时返回 `408 UPLOAD_TIMEOUT`。解析阶段最多 2 个并发请求，解析器不可用或繁忙返回 503，执行超时返回 504。并发限制按 API 实例计算。生产模式只调用独立解析服务。

## 云端练习库、日历和看板

以下接口使用设备访问令牌，服务端从令牌确定账号。练习库属于登录后的基础功能。

| 方法和路径 | 请求 | 成功响应 |
| --- | --- | --- |
| `GET /v1/library` | — | 200，`revision`、`projects`、`items`、`documents`。新账号返回版本 0 和空库 |
| `PUT /v1/library` | 完整练习库及读取时的 `revision` | 200，保存后的练习库，版本递增 |

项目含 `id`、`name`、`currentBpm`、`targetBpm`，条目含 `id`、`name`、`projectId`，两者均含 `archived`、`deleted`、`pinned`。项目和条目 ID 分别以 `project-`、`item-` 开头，后接 32 位小写十六进制字符。`standalone-practice` 是内置条目容器。项目与条目名称最多 160 字符。

`documents` 保存计划与版本、跳过、打卡和生成日程数据。键为项目 ID、条目 ID 或 `generated` 加斜杠和 JSON 文档名，值为 JSON 对象。条目的日历文档按条目 ID 保存，移动条目时保留。看板由云端项目、条目和计划推导。请求上限为 2 MiB，最多 500 个项目、5000 个条目、10000 个文档。快照版本冲突返回 `409 LIBRARY_CHANGED`，无效结构返回 400，超出请求大小返回 413。

## 云端录音、谱面文件和进度

所有请求使用设备访问令牌。账号只从令牌解析。录音需要 `history.sync`，谱面文件需要 `score.parse`，详细练习进度属于登录后的基础功能。文件传输不另扣功能配额。每账号上限为 512 MiB 和 5000 个对象，录音和谱面文件包上限为 32 MiB，单条进度上限为 2 MiB。已存在的相同对象重传不增加对象数。

每个 API 实例最多允许 4 个并发上传或下载，其中同一账号最多 2 个。超限返回 `429 ASSET_TRANSFER_BUSY`。按账号在每个 15 分钟窗口最多列出 3000 次、上传 600 次、下载 600 次，超限返回 `429 RATE_LIMITED`。上传读取预算为 60 秒，超时返回 `408 UPLOAD_TIMEOUT`。对象数量达到上限时新增对象返回 `409 CLOUD_OBJECT_LIMIT`。

连接层在上传期间连续 5 秒没有收到数据时终止请求。此时可能只有 HTTP 408 状态码。

| 方法和路径 | 请求 | 成功响应 |
| --- | --- | --- |
| `GET /v1/assets/{kind}/{scope}` | 可选查询参数 `after` | 200，`entries`（最多 100 条）和 `next`。每条含 `id`、`digest`（SHA-256）、`size` 和可空的 `summary` |
| `GET /v1/assets/{kind}/{scope}/{id}` | — | 200，`application/octet-stream` 原始内容，`ETag` 为 SHA-256 |
| `PUT /v1/assets/{kind}/{scope}/{id}` | `application/octet-stream`。替换谱面包需提供 `X-Asset-Base`（此前摘要）。录音可提供 `X-Asset-Summary`（Base64URL 编码的 UTF-8 JSON） | 200，返回文件条目 |

`recording` 固定使用 `scope=all`，ID 为 `take-…`，内容为包含音频、摘要和回放参数的 ZIP 包。新版客户端上传 `recording.mp3` 或 `recording.m4a`（AAC），并在摘要的 `audioFormat` 字段标记 `mp3` 或 `aac`。客户端仍可读取历史包中的 `recording.wav`。服务端按原样存储文件包。`score` 的范围是项目或条目 ID，资源 ID 为 `files`，内容为包含原始谱面、预处理数据和声部选择的 ZIP 包。`progress` 的范围是项目或条目 ID，资源 ID 为 `session-….json`，内容为单条详细练习记录。相同内容重传幂等，录音和进度不可覆盖。版本冲突或存储用尽返回 409，上传超限返回 413。

## 管理员认证

管理台先调用 `GET /admin/csrf`，保留会话 Cookie，并按返回的 `header` 名在写请求中发送 `token`。登录后重新读取 CSRF。通过密码验证可访问 MFA 接口；`rhythm.mfa.enabled=true` 时还需通过 MFA 才能访问管理业务接口，关闭时密码验证后即可访问。

| 方法和路径 | 条件 | 请求体 | 成功响应 |
| --- | --- | --- | --- |
| `GET /admin/csrf` | 公开 | — | 200，`token`、`header` |
| `POST /login` | CSRF | 表单 `username`、`password`（`application/x-www-form-urlencoded`） | 204，建立管理员会话 |
| `POST /logout` | CSRF | — | 204，结束管理员会话 |
| `GET /admin/mfa/status` | 管理员会话 | — | 200，`enrolled`、`verified` |
| `POST /admin/mfa/enroll` | 管理员会话、CSRF、初始化凭据 | JSON `bootstrapToken` | 200，返回待绑定的 TOTP `secret` |
| `POST /admin/mfa/verify` | 管理员会话、CSRF | 六位 TOTP 字符串 `code` | 204，完成本次会话的 MFA 验证，首次验证成功时保存绑定 |

首次绑定凭据由部署端通过 `RHYTHM_MFA_BOOTSTRAP_TOKEN` 配置。提交 JSON 对象但凭据缺少或不匹配时返回 `403 MFA_BOOTSTRAP_REQUIRED`，已绑定返回 409。每 15 分钟最多 5 次首次绑定尝试。管理员密码登录在执行密码校验前按来源限制 8 次、全局限制 30 次，均以 15 分钟为窗口，超出返回 429。

## 管理业务

所有 `/admin/api/**` 接口需要管理员会话。本地和仓库自带的 Docker Compose 默认关闭 MFA，直接运行 `production` 配置时默认开启。可用 `RHYTHM_ADMIN_MFA_ENABLED` 切换，启用时会话还需完成 MFA。写请求还需 CSRF。

| 方法和路径 | 请求体 | 成功响应 |
| --- | --- | --- |
| `GET /admin/api/dashboard` | — | 200，`registrations`（管理员可见完整邮箱，优先显示待审核账号，旧版无密码申请需重新注册）、`users`、`audit`、`defaults`、`simulated`、`groups`、`groupRules` |
| `POST /admin/api/registrations/{id}/review` | `approve`、可选 `reason` | 200 空，通过后立即启用账号，拒绝后仍可改为通过 |
| `POST /admin/api/users/{id}/status` | `enabled` | 200 空，启用或停用账号 |
| `DELETE /admin/api/users/{id}/sessions` | — | 200 空，撤销该用户所有设备会话 |
| `POST /admin/api/users/{id}/entitlements` | `capability`、`enabled`、`days`（0–365，0 表示长期） | 200 空，设置用户权限覆盖 |
| `DELETE /admin/api/users/{id}/entitlements/{capability}` | — | 200 空，清除用户权限覆盖 |
| `PUT /admin/api/defaults/{capability}` | `enabled` | 200 空，设置全局默认权限 |
| `POST /admin/api/groups` | `name` | 200，`id`、`name` |
| `PUT /admin/api/groups/{id}` | `name` | 200 空，重命名分组 |
| `DELETE /admin/api/groups/{id}` | — | 200 空，删除分组及其成员关系和规则 |
| `PUT /admin/api/users/{id}/group` | `groupId`（`null` 或空字符串清除分组） | 200 空，设置用户唯一分组 |
| `PUT /admin/api/groups/{id}/rules/{capability}` | `enabled`、`dailyLimit` | 200 空，设置分组权限和每日配额 |
| `DELETE /admin/api/groups/{id}/rules/{capability}` | — | 200 空，删除分组规则 |
| `PUT /admin/api/users/{id}/quotas/{capability}` | `dailyLimit`（`null` 清除覆盖） | 200 空，设置或清除个人配额 |

权限键为 `history.sync`、`statistics.advanced`、`score.parse`。有效的个人授权优先于分组规则，分组规则优先于全局默认。配额先取个人覆盖，再取分组配额，两者均未设置时不限额。配额按 UTC 日期计算，允许的设置范围为 0–1,000,000，0 表示零次。

## 错误响应

控制器处理的业务异常使用 `application/problem+json`，扩展字段 `code` 提供机器可读错误码。常见组合有 `401 INVALID_CREDENTIALS`、`403 ACCOUNT_DISABLED`、`409 STATE_CONFLICT`、`429 RATE_LIMITED`。Spring Security 拦截的认证和 CSRF 请求可能只有 HTTP 状态码。

## 程序包发布与下载

支持平台 `windows-x64`、`windows-arm64`（ZIP），以及 `macos-universal`（DMG）。版本采用三段数字版本号，例如 `1.2.3`。每个平台及版本组合唯一。

| 方法和路径 | 凭据 | 请求 | 成功响应 |
| --- | --- | --- | --- |
| `GET /admin/api/releases` | 管理员会话及 MFA（如启用） | — | 200，发布记录数组 |
| `POST /admin/api/releases/{platform}/{version}/draft`（原路径去掉 `/draft` 也只保存草稿） | 管理员会话及 MFA（如启用）、CSRF | `application/octet-stream` 原始程序包，最大 512 MiB，可选查询参数 `notes`（最多 500 字符） | 201，草稿记录，`published=false`、`publishedAt=0` |
| `PUT /admin/api/releases/{platform}/{version}` | 管理员会话及 MFA（如启用）、CSRF | JSON `{"published":false}` 下架，`true` 显式发布草稿或重新发布 | 204 |
| `GET /v1/releases/{platform}/latest` | 公开 | — | 200，该平台最高已发布数字版本 |
| `GET /v1/releases/{platform}/{version}/download` | 公开 | 可选单段 `Range` | 200 全量或 206 部分内容，附件文件名与 SHA-256 ETag |

发布记录含 `platform`、`version`、`filename`、`size`（字节）、`sha256`、`notes`、`publishedAt`（Unix 秒）、`published`、`downloadPath`（相对 API 根地址）。上传后仅管理员可见。草稿不参与版本检查，直链返回 404。管理员显式发布时复核文件与摘要，设置发布时间并公开更新说明。下架保留最后发布时间和文件。程序包保存在 `RHYTHM_RELEASE_DIRECTORY`（默认工作目录下 `release-packages`），数据库记录元数据和发布审计。

发布记录的 `filename` 与下载响应的 `Content-Disposition` 附件名一致，按平台和发布版本生成，已有版本也适用。例如 `BeatPeck-Windows-x64-0.1.3.zip`、`BeatPeck-Windows-arm64-0.1.3.zip`、`BeatPeck-macOS-Universal-0.1.3.dmg`。下载路径和包内容不变。

- Windows 检查 ZIP 目录、条目路径及非空内容。带 `BeatPeck/1` 注释的更新包还会比对平台、三段版本号和更新器文件，标记不匹配返回 `400 RELEASE_MISMATCH`。客户端在安装前用内置发布公钥验证签名。旧 ZIP 仍可供手动下载。macOS 检查 UDIF 镜像尾部标识、版本和头长度。首次发布及重新发布时额外比对上传时的 SHA-256。格式或摘要不符返回 `400 INVALID_PACKAGE`。
- 空文件、缺少发布状态或参数无效返回 400，版本重复返回 409，超出大小返回 413。单实例同时接受一次上传，超限返回 429。读入预算 15 分钟，连接空闲上限 5 秒，超时返回 408。写入前按文件大小加 512 MiB 预留空间检查可用磁盘，长度未知时按最大文件大小计算，不足返回 `507 RELEASE_STORAGE_LOW`。
- 公开查询与下载每实例合计最多 32 个并发，超限返回 429。多段或不可满足的字节范围返回 416。下架、找不到版本、文件缺失或大小不符返回 404。下架保留文件，后续可重新发布。
