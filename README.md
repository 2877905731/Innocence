<p align="center">
  <img src="docs/design/logo/innocence-logo-v1-cutout.png" alt="Innocence Logo" width="180">
</p>

<h1 align="center">Innocence</h1>

<p align="center">面向学习、自律、陪伴和团队互助的双端应用</p>

<p align="center">
  <a href="README.md">简体中文</a> · <a href="README_EN.md">English</a>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-AGPL--3.0-blue" alt="License: AGPL-3.0"></a>
  <img src="https://img.shields.io/badge/Flutter-stable-02569B?logo=flutter&logoColor=white" alt="Flutter: stable">
  <img src="https://img.shields.io/badge/Dart-%3E%3D3.4-0175C2?logo=dart&logoColor=white" alt="Dart: >=3.4">
  <img src="https://img.shields.io/badge/Java-21-ED8B00?logo=openjdk&logoColor=white" alt="Java: 21">
  <img src="https://img.shields.io/badge/Spring_Boot-3.5.16-6DB33F?logo=springboot&logoColor=white" alt="Spring Boot: 3.5.16">
  <img src="https://img.shields.io/badge/platform-Windows%20%7C%20Android-lightgrey" alt="Platform: Windows and Android">
</p>

Innocence 当前以 Flutter + Spring Boot 为主线，覆盖 Windows 桌面端与移动端。

## 下载

| 平台 | 下载 | 范围 |
|---|---|---|
| Windows x64 · v1.3.9 | [安装器](https://github.com/2877905731/Innocence/releases/download/v1.3.9/Innocence-v1.3.9-windows-x64-setup.exe) · [便携 ZIP](https://github.com/2877905731/Innocence/releases/download/v1.3.9/Innocence-v1.3.9-windows-x64-portable.zip) | 联网版，安装器尚未代码签名 |
| Android 7.0+ · v1.3.9 | [联网 APK](https://github.com/2877905731/Innocence/releases/download/v1.3.9/Innocence-v1.3.9-android-online.apk) | 每日解析单日预览与今日任务存档导入，沿用原发行证书 |
| 鸿蒙平板联网版 · v1.3.10 | [ARM64 Release HAP](https://github.com/2877905731/Innocence/releases/tag/v1.3.10-harmonyos.1) | 未签名 AOT，需自己的设备 Profile／签名及 DevEco/HDC |

[Android v1.3.9 发布说明](https://github.com/2877905731/Innocence/releases/tag/v1.3.9) · [Android SHA256](https://github.com/2877905731/Innocence/releases/download/v1.3.9/SHA256SUMS.txt) · [Windows v1.3.9](https://github.com/2877905731/Innocence/releases/tag/v1.3.9) · [历史离线版](https://github.com/2877905731/Innocence/releases/tag/v1.2.6) · [更新日志](CHANGELOG.md)

v1.3.9 的每日解析默认显示最近一天，今日计划可查看和导入任务存档。鸿蒙平板 v1.3.10 可在实况窗内暂停或继续计时，不会打开应用主页。在线账号可在「设置 → 关于与维护 → 软件更新」检查更新。1.3.3 及以前的版本需先手动覆盖升级。

首次进入可登录服务器邮箱账号或选择本机模式。本机资料保存在设备，卸载／清除数据会丢失；此前开发Debug APK与正式版签名不同，不能直接覆盖。真实HTTPS登录/导入/跨用户拒绝和三类会话已核对，实体手机/OEM/Vulkan及长期容量矩阵继续待验。

## 当前状态

- Windows 端采用 Large / Medium / Small 自适应画布与 Focus Orb。
- Windows 应用、窗口和系统托盘，以及 Android 应用已使用正式 Innocence Logo。
- Windows 保留简约白色、侘寂、Mid-Century Modern 和液态玻璃四套主题；Android 已接入简约白色与液态玻璃视觉及 Material 3 交互基础。
- Android 提供原证书签名的联网版及历史离线版，短计划按24小时圆盘选取当天时间段。
- 已具备认证、资料、设置、备忘录、统计、通知、好友和团队等主要交互骨架。
- 后端业务数据按当前登录用户隔离。
- Windows 聊天助手支持填地址与 Key 获取模型、选择连接及经确认的本机工具操作；真实供应商与完整设备矩阵继续验收。
- 鸿蒙平板的专注与番茄实况窗可直接查看剩余时间、暂停、继续和结束，绑定番茄与总专注同步。公开 HAP 需在电脑签名后安装。[发布说明](https://github.com/2877905731/Innocence/releases/tag/v1.3.10-harmonyos.1)

## 仓库结构

```text
client/flutter_app/       Flutter 客户端
server/innocence-server/  Spring Boot 服务端
docs/                     产品、契约与排查文档
infra/docker/             MySQL / Redis 本地开发基础设施
progress/                 项目进度与检查点
```

## 技术栈

- 客户端：Flutter、Dart、Material 3、shared_preferences
- 服务端：Java21、Spring Boot3.5.16、MyBatis、MySQL8、Redis
- 平台：Windows、Android

## 本地开发

### 启动依赖

在 `infra/docker` 下启动 `docker-compose.dev.yml`，默认使用 MySQL `3306` 和 Redis `6379`。

### 启动服务端

```bash
cd server/innocence-server
mvn spring-boot:run
```

需要 JDK 21 和 Maven 3.9+。邮件密码通过 `INNOCENCE_MAIL_PASSWORD` 环境变量注入。

### 启动客户端

```bash
cd client/flutter_app
flutter pub get
flutter run -d windows
```

Windows 发布版本：

```bash
flutter build windows --release
```

产物位于 `build/windows/x64/runner/Release/`。

## 文档

- [文档索引](docs/README.md)
- [项目计划](docs/planning/Innocence-项目计划书.md)
- [Windows 自适应桌面体验](docs/planning/Innocence-Windows自适应桌面体验.md)
- [前端修改未生效排查](docs/troubleshooting/Innocence-前端修改未生效排查.md)

## 项目地址

[github.com/2877905731/Innocence](https://github.com/2877905731/Innocence)
