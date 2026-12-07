# Authenticator验证

面向 HarmonyOS 5.0 及以上手机的原生 ArkTS 应用。支持标准 TOTP 二维码、手动设置密钥、Google Authenticator 迁移码、验证码倒计时和复制。账户与密钥由 HarmonyOS Asset Store 加密保存在本机。

## 运行

1. 用 DevEco Studio 26.0.1 Release 或更高版本打开此目录，同步工程。
2. 在 **File → Project Structure → Signing Configs** 为调试配置自动签名。
3. 连接鸿蒙手机，选择 `entry` 并点击 **Run**。应用内选 **扫描二维码** 或 **手动添加**。

## 绑定账户

- **Google**：打开 Google 账号的两步验证设置，选择验证器应用并扫描设置码。要迁移原 Google Authenticator 中保存的 TOTP 账户，在旧设备选择 **转移账号 → 导出账号**，在此应用逐张扫码并确认。
- **Microsoft**：在账户安全设置选择 **其他验证器应用**，扫描标准二维码或输入设置密钥。Microsoft Entra 工作或学校账号需要管理员允许第三方软件 OATH 令牌。推送批准、无密码登录、通行密钥及微软专用激活二维码由 Microsoft Authenticator 处理。
- **其他服务**：支持 `otpauth://totp/` 二维码或链接，支持 SHA-1、SHA-256、SHA-512 和 6/8 位数字。手输 Base32 密钥采用 SHA-1、6 位、30 秒。计数器验证码（HOTP）不在当前版本范围内。

验证码依赖设备时间，建议开启系统自动校时。应用无账号和云备份，换机或卸载前请保留各服务的恢复码，或先验证其他登录方式可用。

## 验证与构建

用 Node.js 22.15+ 运行协议测试：

```sh
node --disable-warning=ExperimentalWarning --import ./tests/arkts-loader.mjs --test tests/otp.test.mjs
```

用 DevEco Studio 的 **Build → Build Hap(s)/APP(s) → Build APP(s)** 构建。CLI 等效命令：

```sh
hvigorw assembleApp --mode project -p product=default -p buildMode=release --no-daemon
```

构建结果在 `build/outputs/default/`。正式包名为 `com.zhishui.authenticator`，应用名称为「Authenticator验证」。上传华为开发者中心前，需要使用对应的发布证书和发布 Profile 对应用包签名。

参考 [authenticator-sh/2fa](https://github.com/authenticator-sh/2fa)、[RFC 6238](https://www.rfc-editor.org/rfc/rfc6238) 和 [Google Key URI Format](https://github.com/google/google-authenticator/wiki/Key-Uri-Format)。

## 开源许可证

本项目采用 [Apache License 2.0](LICENSE)。
