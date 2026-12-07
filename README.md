# Authenticator验证

Harmony2FA 是一款面向 HarmonyOS 5.0 及以上手机的离线两步验证器，使用 ArkTS 和 ArkUI 开发。添加服务的设置密钥后，即可在手机上生成基于时间的一次性验证码（TOTP）。

## 应用截图

| 验证码列表 | 手动添加 | 隐私与数据 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/codes.png" width="230" alt="演示账户的动态验证码、刷新倒计时和复制按钮"> | <img src="docs/screenshots/manual-add.png" width="230" alt="手动添加账户的服务商、账户名称和设置密钥输入框"> | <img src="docs/screenshots/privacy.png" width="230" alt="说明本机存储、扫码、复制和删除账户的隐私与数据页面"> |

截图来自 HarmonyOS 手机模拟器，列表中的账户为演示数据。

## 功能介绍

- **离线生成验证码**。支持 SHA-1、SHA-256、SHA-512 和 6 位或 8 位 TOTP，显示刷新倒计时，可复制当前验证码。
- **扫码或手动添加**。支持相机扫描和从相册选择二维码，也可以手动输入 Base32 设置密钥或粘贴 `otpauth://totp/` 链接。手输密钥默认使用 SHA-1、6 位验证码，每 30 秒刷新。
- **迁移 Google Authenticator 账户**。支持扫描导出二维码，在确认页核对账户后批量导入其中的 TOTP 账户。多张迁移码需要逐张扫描。
- **管理本地账户**。支持按服务商或账户名称搜索，并可删除账户。账户信息和设置密钥加密存放在本机 HarmonyOS Asset Store 中，无需登录，也不会同步到云端。

## 绑定账户

1. 在要绑定的服务中打开两步验证设置，选择验证器应用，获取设置二维码或密钥。
2. 在 Harmony2FA 选择 **扫描二维码** 或 **手动添加**，保存账户。
3. 把生成的验证码填回服务的设置页面，完成绑定。

Google 账号可使用标准设置二维码。迁移已有账户时，在旧设备的 Google Authenticator 中选择 **转移账号 → 导出账号**。

Microsoft 账号请在安全设置中选择 **其他验证器应用**。Microsoft Entra 工作或学校账号需要管理员允许第三方软件 OATH 令牌。推送批准、无密码登录、通行密钥及微软专用激活二维码由 Microsoft Authenticator 处理。当前版本仅支持基于时间的验证码，计数器验证码（HOTP）暂不支持。

验证码依赖设备时间，建议开启系统自动校时。应用无账号和云备份，换机或卸载前请保留各服务的恢复码，或先验证其他登录方式可用。

## 鸿蒙构建

项目最低兼容 HarmonyOS 5.0.0（API 12），目标 SDK 为 26.0.1。请使用配套的 [DevEco Studio 26.0.1 Release 和 HarmonyOS SDK](https://developer.huawei.com/consumer/cn/doc/harmonyos-releases/deveco-studio-new-features-2601)。

### 在 DevEco Studio 中运行

```sh
git clone https://github.com/monoplasty/harmony2fa.git
cd harmony2fa
```

1. 用 DevEco Studio 打开仓库根目录，等待工程同步完成。
2. 打开 **File → Project Structure → Project → Signing Configs**，为 `default` 产品配置调试签名。使用自动签名时，按 IDE 提示登录华为开发者账号。
3. 启动 HarmonyOS 手机模拟器，或连接已开启 USB 调试的鸿蒙手机。选择 `entry` 和目标设备，点击 **Run**。
4. 如需从 IDE 打包，在菜单选择 **Build → Build Hap(s)/APP(s) → Build APP(s)**。

### 使用命令行构建 APP 包

下载并解压与 SDK 26.0.1 配套的 DevEco Command Line Tools，准备 JDK 21。以下以 macOS 为例，在仓库根目录运行命令，并把示例路径换成本机路径。其他平台的工具配置见 [华为命令行构建指南](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-command-line-building-app/)。

```sh
export DEVECO_TOOLS="/path/to/command-line-tools"
export JAVA_HOME="/path/to/jdk-21"
export PATH="$DEVECO_TOOLS/bin:$JAVA_HOME/bin:$PATH"

ohpm install --all
hvigorw assembleApp --mode project -p product=default -p buildMode=release --no-daemon
```

命令行产物位于 `build/outputs/default/`。使用仓库默认配置会生成 `harmony2fa-default-unsigned.app`。上传 AppGallery Connect 前，请使用与包名 `com.zhishui.authenticator` 匹配的发布证书和 Profile 配置签名，并在本地保管签名材料。[华为应用签名与打包指南](https://developer.huawei.com/consumer/en/doc/doccenter-deveco-studio/ide-publish-app)

## 协议测试

在仓库根目录使用 Node.js 22.15 或更高版本运行 TOTP、设置链接和迁移码测试。

```sh
node --disable-warning=ExperimentalWarning --import ./tests/arkts-loader.mjs --test tests/otp.test.mjs
```

参考 [authenticator-sh/2fa](https://github.com/authenticator-sh/2fa)、[RFC 6238](https://www.rfc-editor.org/rfc/rfc6238) 和 [Google Key URI Format](https://github.com/google/google-authenticator/wiki/Key-Uri-Format)。

## 开源许可证

本项目采用 [Apache License 2.0](LICENSE)。
