# 动态验证令牌

动态验证令牌是一款面向 HarmonyOS 5.0 及以上手机的离线两步验证器，使用 ArkTS 和 ArkUI 开发。添加服务的设置密钥后，即可在手机上生成基于时间的一次性验证码（TOTP）。

## 应用截图

| 首页 | 深色设置 | Google Authenticator 迁移 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/codes.png" width="200" alt="首页的搜索框、明暗主题切换和两个演示账户的动态验证码"> | <img src="docs/screenshots/settings.png" width="200" alt="深色设置页，包含本地导入、导出、Google 迁移和华为托管隐私入口"> | <img src="docs/screenshots/google-migration.png" width="200" alt="Google Authenticator 迁移步骤和扫描迁移二维码按钮"> |

| 从本地导入 | 导出到本地 |
| :---: | :---: |
| <img src="docs/screenshots/local-import.png" width="200" alt="本地导入页面和选择 .h2fa 备份文件的按钮"> | <img src="docs/screenshots/local-export.png" width="200" alt="本地导出页面的备份密码和确认密码输入框"> |

截图来自当前版本的 HarmonyOS 手机模拟器，首页使用演示账户。

## 功能介绍

- **离线生成验证码**。支持 SHA-1、SHA-256、SHA-512 和 6 位或 8 位 TOTP，显示刷新倒计时，可复制当前验证码。
- **扫码或手动添加**。支持相机扫描和从相册选择二维码，也可以手动输入 Base32 设置密钥或粘贴 `otpauth://totp/` 链接。手输密钥默认使用 SHA-1、6 位验证码，每 30 秒刷新。
- **迁移 Google Authenticator 账户**。从设置页扫描迁移二维码，批量导入 TOTP 账户。
- **本地备份和恢复**。支持将全部账户保存为密码加密的 `.h2fa` 文件，并从该文件恢复。
- **管理本地账户**。首页支持按服务商或账户名称搜索、删除账户和切换明暗主题。账户信息和设置密钥加密存放在本机 HarmonyOS Asset Store 中。
- **华为托管隐私声明**。启用隐私托管的分发版本首次打开时，由 HarmonyOS 提示阅读并选择是否同意。应用内可从「设置 → 隐私政策」查看托管声明，也可在设置中撤回同意。

## 绑定账户

1. 在要绑定的服务中打开两步验证设置，选择验证器应用，获取设置二维码或密钥。
2. 在动态验证令牌中选择 **扫描二维码** 或 **手动添加**，保存账户。
3. 把生成的验证码填回服务的设置页面，完成绑定。

Google 账号初次绑定时，可直接扫描账号安全设置中的验证器二维码。

Microsoft 账号请在安全设置中选择 **其他验证器应用**。Microsoft Entra 工作或学校账号需要管理员允许第三方软件 OATH 令牌。推送批准、无密码登录、通行密钥及微软专用激活二维码由 Microsoft Authenticator 处理。当前版本仅支持基于时间的验证码，计数器验证码（HOTP）暂不支持。

验证码依赖设备时间，建议开启系统自动校时。

## 迁移与备份

### 从 Google Authenticator 导入

1. 在旧设备的 Google Authenticator 中选择「转移账号 → 导出账号」，选中要迁移的账户并生成二维码。
2. 在动态验证令牌中打开「设置 → 从 Google Authenticator 导入」，扫描迁移二维码，核对账户后确认导入。
3. 如果生成了多张二维码，请逐张扫描并确认导入。

### 本地备份和恢复

- **导出**。打开「设置 → 导出到本地」，设置至少 12 个字符的备份密码，选择保存位置。应用会将全部账户写入加密的 `.h2fa` 文件。
- **恢复**。打开「设置 → 从本地导入」，选择备份文件并输入导出时的密码。核对账户后确认导入。已有账户会保留，重复账户会跳过。

换机或卸载前，请保管好备份文件、备份密码和各服务的恢复码。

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

在仓库根目录使用 Node.js 22.15 或更高版本运行 TOTP、设置链接、迁移码和备份数据测试。

```sh
node --disable-warning=ExperimentalWarning --import ./tests/arkts-loader.mjs --test tests/otp.test.mjs
```

参考 [authenticator-sh/2fa](https://github.com/authenticator-sh/2fa)、[RFC 6238](https://www.rfc-editor.org/rfc/rfc6238) 和 [Google Key URI Format](https://github.com/google/google-authenticator/wiki/Key-Uri-Format)。

## 开源许可证

本项目采用 [Apache License 2.0](LICENSE)。

## 友情链接
- [LINUX DO](https://linux.do)：新的理想型社区
