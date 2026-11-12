# Rhythm Cop 微信登录调研

调研日期 2026-11-12。按当前 Windows 交付范围评估，兼顾后续移动端。

## 建议

如果账号用于跨设备身份、云备份或授权权益，Windows 首版优先验证**微信开放平台网站应用登录**。桌面端打开系统浏览器，用户用手机微信扫码授权，Rhythm Cop 后端接收回调，再把本次登录结果交给发起请求的桌面客户端。网站审核是否接受这种产品登录页及桌面会话交接，需要用实际申请主体和域名向微信开放平台确认。 [微信网站应用登录指南](https://developers.weixin.qq.com/doc/oplatform/Website_App/WeChat_Login/Wechat_Login.html) · [微信网站应用审核规范](https://developers.weixin.qq.com/doc/oplatform/Website_App/operation.html)

如果近期只有本机练习功能，可以延后账号接入。现有 Windows 交付直接进入练习主页，练习数据、录音历史和设置分别保存在本机 `APPDATA/RhythmCop` 下的 `practice`、`history` 和 `settings.json`。仓库里暂无用户账号、登录服务端或同步层。建议把登录入口放在主页的账号设置，游客可离线使用本地功能，登录、退出或切换账号时继续访问原有本机数据。首次登录不自动上传、移动或归属历史记录。 [Windows 交付说明](../../README.md#运行和构建) · [应用入口](../../lib/main.dart#L23) · [练习与录音目录](../../lib/src/services/audio_controller.dart#L309) · [设置路径](../../lib/src/services/audio_controller.dart#L1942)

## 个人主体申请

**只有身份证的中国大陆普通自然人，按当前控制台标准流程，无法为 Rhythm Cop 开通网站应用微信扫码登录。** 个人可注册开放平台并创建网站应用。开通网站应用登录时，控制台要求应用通过审核且开发者已通过资质认证。认证表单列出企业法人、非法人企业、个体工商户等类型，未提供普通自然人选项。控制台里未认证个人开发者每日 20 次的微信登录分支明确排除了网站应用。此结论来自微信官网公开加载的控制台逻辑和认证表单。 [微信开放平台注册指南](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/operation/open/create.html) · [官网微信登录权限流程](https://res.wx.qq.com/open/zh_CN/htmledition/js/manage/detail80b319.js) · [官网认证主体表单](https://res.wx.qq.com/open/zh_CN/htmledition/js/tpl/public/wxverify/step2.html80b319.js)

### 需要准备的材料

1. **开放平台账号及资质认证。** 注册准备未占用邮箱、个人姓名和身份证信息、中国大陆手机号，按页面完成邮箱激活和身份核验。由个体工商户或企业运营时，准备营业执照、经营者或经办人的身份资料和手机号，以及对应签署或盖章的认证申请公函。银行信息按主体表单填写。已有个人开发者账号可以通过资质认证变更为组织类账号。 [微信开放平台注册指南](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/operation/open/create.html) · [微信开放平台运营规范第 2 节](https://mp.weixin.qq.com/cgi-bin/announce?action=getannouncement&announce_id=1512986091&version=1&lang=zh_CN&platform=2) · [个体工商户认证公函](https://res.wx.qq.com/open/zh_CN/htmledition/res/assets/public/wxverify/open/sqh_person.doc) · [企业认证公函](https://res.wx.qq.com/open/zh_CN/htmledition/res/assets/public/wxverify/open/sqh_enterprise.doc) · [官网认证资料表单](https://res.wx.qq.com/open/zh_CN/htmledition/js/tpl/public/wxverify/commonreg.html80b319.js)
2. **网站应用提审。** 准备应用名称、简介、图标、可访问的产品官网及《微信开放平台网站信息登记表》扫描件。官网展示实际服务、用户协议、版权所有者、网站备案信息和联系方式。登记表填写网址、备案号、主办者、平台账号及应用信息、联系人等，与提交的主体信息匹配，并按模板签署、盖章。明确说明网页授权会用于建立 Windows 客户端会话，必要时补充操作截图和流程说明。配置与申请时登记的授权回调域名一致的 HTTPS 回调。 [微信网站应用审核规范](https://developers.weixin.qq.com/doc/oplatform/Website_App/operation.html) · [官网网站信息登记表](https://open.weixin.qq.com/zh_CN/htmledition/res/assets/manage/Website_Information_Form.doc) · [官网网站应用创建表单](https://res.wx.qq.com/open/zh_CN/htmledition/js/manage/createStep180b319.js) · [微信网站应用登录指南](https://developers.weixin.qq.com/doc/oplatform/Website_App/WeChat_Login/Wechat_Login.html)
3. **核对盖章和软著。** 公开审核规范第 8 节要求登记表公章与主办单位、认证主体一致，明确港澳及海外无公章主体的签字例外。大陆个体工商户遇到公章问题时，以后台模板和微信审核口径为准。第 2.2 节列出的软著证书、手持身份证照片及匹配的应用市场链接适用于未认证个人提交已上架应用的审核材料。网站应用开通微信登录还要走资质认证流程。 [微信网站应用审核规范第 2、8 节](https://developers.weixin.qq.com/doc/oplatform/Website_App/operation.html) · [官网微信登录权限流程](https://res.wx.qq.com/open/zh_CN/htmledition/js/manage/detail80b319.js)

### 备案和费用

| 项目 | Rhythm Cop 需要核对的事项 |
| --- | --- |
| 官网 ICP 备案 | 中国大陆的非经营性官网经接入商向住所地通信管理局提交网站 ICP 备案。准备实名域名、符合备案条件的接入资源、主体证明、联系方式、网站名称和服务内容，完成真实性核验。个人可以办理个人网站备案。若拟以个体工商户或企业申请微信登录，应按实际运营主体准备备案，以符合微信登记表的主体一致要求。管局收齐材料后的办理时限为 20 个工作日，官网上线时在首页底部展示并链接备案号。 [工信部网站备案办法第 3、5、7、12、13 条](https://www.miit.gov.cn/gyhxxhb/jgsj/cyzcyfgs/bmgz/xxtxl/art/2024/art_84a0cfa0ebd049bbbe751dca9a008e56.html) · [工信部域名实名要求](https://www.miit.gov.cn/jgsj/xgj/hlwgl/art/2020/art_f4e6b2b5bc6b400ea35b5d7294a960bd.html) · [腾讯云备案材料](https://cloud.tencent.com/document/product/243/18914) · [微信网站应用审核规范第 8 节](https://developers.weixin.qq.com/doc/oplatform/Website_App/operation.html) |
| 微信授权回调 | 微信审核规范要求官网展示备案信息，登录指南要求回调域名与审核时登记的一致。可优先在已备案的产品官网域名上部署回调。若要用其他域名或境外托管，先确认微信对该域名的备案与申请材料要求。 [微信网站应用审核规范第 4、8 节](https://developers.weixin.qq.com/doc/oplatform/Website_App/operation.html) · [微信网站应用登录指南](https://developers.weixin.qq.com/doc/oplatform/Website_App/WeChat_Login/Wechat_Login.html) |
| 公安联网备案 | 大陆官网开通后按属地公安机关要求办理。公安部有个人国际联网备案入口，深圳公安网站办事指南列明网站开通后 30 日内提交。 [公安部个人国际联网备案](https://ywtb.mps.gov.cn/newhome/portal/fw/ssqd/000709114001) · [深圳市公安局网站备案指南](https://ga.sz.gov.cn/ZT/HLWSYSQ/) |
| 移动 APP 备案 | 工信部通知适用于移动互联网应用程序，包括小程序和快应用。当前仅交付 Windows 桌面版，本次未查到要求该 Windows 安装包为网站扫码登录单独办理移动 APP 备案的官方条款。若接入商或分发平台提出 APP 备案要求，按具体分发与联网场景向其和属地管局确认。 [工信部移动 APP 备案通知](https://www.miit.gov.cn/jgsj/xgj/wjfb/art/2023/art_dd783a581c9644a4aee10afa582811db.html) · [Windows 交付说明](../../README.md#运行和构建) |
| 费用 | 开放平台认证人民币支付页面标示标准审核费 **300 元/次**，实付以认证申请页为准。协议按认证订单收费，费用通常不因审核失败退还，继续保留认证状态及高级权限应按协议办理年审。工信部非经营性互联网信息服务备案不收费。域名注册或续费、服务器和可选托管服务按选用资源计费。公开网站登录指南未列按扫码次数收费的项目。 [官网认证费用支付模板](https://res.wx.qq.com/open/zh_CN/htmledition/js/tpl/public/wxverify/step5.html80b319.js) · [微信认证服务协议第 5、6 节](https://mp.weixin.qq.com/cgi-bin/announce?action=getannouncement&key=11734342863oXJj4&version=1&lang=zh_CN&platform=2) · [工信部备案办事指南](https://ythzxfw.miit.gov.cn/bssx/alx/dxhhlw/art/2025/art_88c400fc83904008bcf5b11bc08ec18f.html) · [腾讯云备案计费](https://cloud.tencent.com/document/product/243/45097) · [微信网站应用登录指南](https://developers.weixin.qq.com/doc/oplatform/Website_App/WeChat_Login/Wechat_Login.html) |

如果已有实际运营的个体工商户或企业，先向微信说明「Rhythm Cop 只发布 Windows 客户端。用户在系统浏览器访问网站应用 `qrconnect`，授权回调给自有 HTTPS 后端，再建立桌面会话」，核对场景、备案主体、盖章和材料要求后再投入接入。只有自然人身份时，可先保留离线练习，等可用的运营主体确定后再接入。调研核对了公开文档和控制台静态资源，未登录实际申请账号、联系微信客服或提交申请。 [微信客服](https://mp.weixin.qq.com/webpoc/customerService?type=16&c1=&c2=&c3=) · [微信网站应用审核规范](https://developers.weixin.qq.com/doc/oplatform/Website_App/operation.html)

## 按运行环境选接口

| 场景 | 登录方式 | 对 Rhythm Cop 的意义 |
| --- | --- | --- |
| Windows 或未来的 macOS 桌面端、普通浏览器 | 微信开放平台网站应用，授权后返回已配置的网站回调 | Windows 首选验证项。桌面会话由 Rhythm Cop 后端交接。微信 PC OpenSDK 面向网页，公开能力为拉起和分享 PC 小程序。 [微信网站应用登录指南](https://developers.weixin.qq.com/doc/oplatform/Website_App/WeChat_Login/Wechat_Login.html) · [微信 PC OpenSDK](https://developers.weixin.qq.com/doc/oplatform/Website_App/WeChat_PC_APIs/guideline.html) |
| Android / iOS 原生 App | 微信开放平台移动应用 + 微信 OpenSDK，App 拉起微信，以 `snsapi_userinfo` 发起授权，接收临时 `code`，由后端兑换身份 | 等移动端上线计划明确后接入。Android 核对应用包名、实际分发包的签名和 `WXEntryActivity` 回调，iOS 核对 Bundle ID、Universal Links 与 Associated Domains。真机覆盖微信未安装、拒绝授权和冷启动回调。当前仓库只有 Windows 和 macOS Runner，移动端音频另有适配工作。 [微信移动应用登录指南](https://developers.weixin.qq.com/doc/oplatform/Mobile_App/WeChat_Login/Development_Guide.html) · [Android 接入](https://developers.weixin.qq.com/doc/oplatform/Mobile_App/Access_Guide/Android.html) · [iOS 接入](https://developers.weixin.qq.com/doc/oplatform/Mobile_App/Access_Guide/iOS.html) · [Apple Associated Domains](https://developer.apple.com/documentation/xcode/supporting-associated-domains) · [移动端音频方案](../mobile-audio-plan.md) |
| 微信内 H5 | 已认证服务号配置网页授权域名，在微信内浏览器发起网页授权。仅需 `openid` 时可用 `snsapi_base`，需要用户授权获取资料时用 `snsapi_userinfo` | 适合未来在微信内打开的独立页面。 [微信网页授权指南](https://developers.weixin.qq.com/doc/service/guide/h5/auth.html) |
| 微信小程序 | 小程序调用 `wx.login()`，后端用 `code2Session` 换取小程序 `openid` 和 `session_key`，再建立业务会话 | 适合独立的小程序入口。小程序 `session_key` 留在后端。 [微信小程序登录](https://developers.weixin.qq.com/miniprogram/dev/framework/open-ability/login.html) · [腾讯云小程序登录插件](https://cloud.tencent.com/document/product/649/54710) · [腾讯 OneID 小程序登录](https://cloud.tencent.com/document/product/1441/68677) |

Android/iOS 接入时可评估 Flutter 插件 `fluwx` 或直接封装官方 SDK。候选插件提供授权码回调，仍需要开放平台配置和服务端换码。若 iOS 通过 App Store 发布并用微信建立或认证主账号，除非符合豁免，审核条款 4.8 要求提供满足其隐私条件的等效登录方式，可评估 Sign in with Apple。支持创建账号时，条款 5.1.1(v) 还要求用户能在 App 内发起账号删除。 [fluwx 包文档](https://pub.dev/packages/fluwx) · [Apple 审核指南](https://developer.apple.com/app-store/review/guidelines/)

## Windows 最小验证方案

1. **确认平台准入。** 依据[个人主体申请](#个人主体申请)核对主体、网站应用及登录权限，配置与授权域名匹配的公网 HTTPS 回调。通过网站应用审核并取得微信登录权限后，用 `AppID` 和 `AppSecret` 跑通浏览器授权。 [微信网站应用登录指南](https://developers.weixin.qq.com/doc/oplatform/Website_App/WeChat_Login/Wechat_Login.html)
2. **启动一次登录。** Windows 向后端创建短期登录请求，得到浏览器登录地址及仅用于本次请求的高熵领取凭证。应用打开默认浏览器。建议浏览器要求用户输入桌面端显示的短确认码，并对尝试次数限频，降低转发登录链接后误授权的风险。后端将浏览器会话、随机 `state`、回调地址与本次请求绑定，再跳转到微信 `qrconnect`，使用 `snsapi_login`。短确认码和领取凭证都避开浏览器地址，领取凭证保存在发起登录的桌面进程里。 [微信网站应用登录指南](https://developers.weixin.qq.com/doc/oplatform/Website_App/WeChat_Login/Wechat_Login.html) · [IETF RFC 8252](https://www.rfc-editor.org/rfc/rfc8252.html#section-6) · [IETF RFC 8628 远程钓鱼风险](https://www.rfc-editor.org/rfc/rfc8628.html#section-5.4) · [IETF RFC 9700](https://www.rfc-editor.org/rfc/rfc9700.html#section-2.1)
3. **确认授权。** 用户用手机微信扫码，或在符合条件的桌面微信上直接确认。官方指南列出的快速登录条件是微信 Windows 3.9.11 及以上或 Mac 4.0.0 及以上，且已登录、未锁定，用户仍可切换账号或扫码。同意后微信带 `code` 和 `state` 返回产品回调，拒绝授权时不重定向。后端先校验 `state` 与浏览器会话、请求有效期和一次性状态，再用 `AppID`、`AppSecret` 和 `code` 调微信接口换取身份并映射到内部用户。微信网站授权码有效期为 10 分钟，只能成功兑换一次。浏览器展示授权结果和返回桌面提示。 [微信网站应用登录指南](https://developers.weixin.qq.com/doc/oplatform/Website_App/WeChat_Login/Wechat_Login.html) · [IETF RFC 9700](https://www.rfc-editor.org/rfc/rfc9700.html#section-4.7)
4. **领取桌面会话。** Windows 通过 HTTPS 凭领取凭证限频查询结果，成功时原子领取一次 Rhythm Cop 会话。过期、取消或领取后关闭本次请求，重新扫码从新请求开始。长期会话凭据使用系统凭据存储。浏览器 URL、回调响应和日志避开桌面凭据，日志脱敏微信授权码和令牌。这段交接是项目自己的接口，可参考设备授权协议的限频与凭证分离设计。 [IETF RFC 8628](https://www.rfc-editor.org/rfc/rfc8628.html#section-3.5) · [IETF RFC 9700](https://www.rfc-editor.org/rfc/rfc9700.html#section-4.3) · [Windows 凭据管理](https://learn.microsoft.com/windows/win32/secauthn/credentials-management)

后端最小范围是一次性登录请求、微信回调与换码、用户及外部身份映射、可续期和撤销的桌面会话。可用小型 HTTPS 服务或托管身份服务，技术栈可随账号功能确定。腾讯 OneID 文档描述了首次识别身份后建用户的行为。CloudBase 文档里的 `signInWithProvider` 首次登录返回 `not_found` 时需要先通过其他方式注册再绑定微信，若目标是仅扫码即可注册，应把这个流程当作选型验证项。 [腾讯 OneID 微信授权登录](https://cloud.tencent.com/document/product/1441/68675) · [CloudBase 微信注册流程](https://docs.cloudbase.net/authentication-v2/method/wechat-login#注册流程)

## 身份与本地数据

- Rhythm Cop 使用自己的 `user_id` 关联用户和业务数据。微信身份绑定表按 `(provider, app_id, openid)` 唯一约束，单个 AppID 的首登和重复登录可用 `openid` 识别用户。`unionid` 返回时可用于同一微信开放平台账号下的跨应用关联，按开放平台账号记录其作用域，允许缺失。需要跨应用关联但缺少 `unionid`，或发现身份归属冲突时，由用户验证并确认绑定，避免依据昵称或头像合并账号。 [微信网站应用 UnionID 接口](https://developers.weixin.qq.com/doc/oplatform/Website_App/WeChat_Login/Authorized_Interface_Calling_UnionID.html) · [微信小程序 UnionID 机制](https://developers.weixin.qq.com/miniprogram/dev/framework/open-ability/union-id.html)
- 首版按登录所需保留身份标识，头像、昵称和手机号根据业务需求另行评估。隐私政策写明收集项、用途和共享对象。服务端保管 `AppSecret`，只向客户端签发业务会话。退出时清理客户端会话并撤销服务端对应凭据，练习仍可离线使用。 [微信开放平台开发者协议第 2.7 节](https://open.weixin.qq.com/cgi-bin/frame?t=news/protocol_developer_tmpl) · [IETF RFC 8252 原生应用密钥说明](https://www.rfc-editor.org/rfc/rfc8252.html#section-8.5) · [IETF RFC 9700 刷新令牌保护](https://www.rfc-editor.org/rfc/rfc9700.html#section-4.14)
- 如果要做云同步，先定义本地项目、计划和练习统计如何由用户选择导入，以及重复、冲突和换号的处理。录音文件单独征得上传确认，明确存储和删除规则。当前本机文件路径不含账号标识，登录成功本身不会解决数据归属或同步冲突。 [当前练习和录音目录](../../lib/src/services/audio_controller.dart#L309) · [练习数据读写](../../lib/src/services/practice_log.dart#L397) · [录音历史读写](../../lib/src/services/recording_history.dart#L34)

## 验证与待确认项

- **先验证真实回调。** 拿到已开通的自有网站应用后，从目标 Windows 电脑的系统浏览器验证扫码和快速登录。 [微信网站应用登录指南](https://developers.weixin.qq.com/doc/oplatform/Website_App/WeChat_Login/Wechat_Login.html)
- **再验证桌面交接。** 用真实账号测试首登、重复登录识别同一用户、拒绝授权或关闭浏览器后的超时、网络恢复、不同账号并发扫码、转发登录链接、错误 `state`、重复回调、重复领取以及退出和本地离线练习。移动端上线前，再用同一微信账号验证各 AppID 返回的 `openid`、`unionid` 及绑定行为。本次查阅了官方公开文档，未进入申请主体的控制台或执行扫码实测。
