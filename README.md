# KeyGo

一款专注、快速的 Android 聚合搜索工具。输入一次关键词，即可直接选择小红书、B 站、抖音、微博、美团、淘宝、京东、拼多多等平台进行搜索，减少在信息流中反复打开应用和输入关键词的步骤。

[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter)](https://flutter.dev/)
[![Platform](https://img.shields.io/badge/platform-Android-3DDC84?logo=android&logoColor=white)](https://www.android.com/)
[![License](https://img.shields.io/badge/license-MIT-black.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/nanoxxs/KeyGo?include_prereleases)](https://github.com/nanoxxs/KeyGo/releases)

## 功能

- 一次输入关键词，快速跳转到多个平台搜索结果
- 内置 8 个常用平台，并支持添加自定义搜索平台
- 支持编辑、删除和拖动排序平台
- 提供动作列表和紧凑网格两种展示方式
- 保存本地搜索历史，可随时清除
- 支持系统、浅色和深色主题
- 启动图标自动跟随 Android 系统深浅色模式
- 使用 Shadcn UI 与 Lucide 图标构建简洁统一的界面

## 界面预览

<p align="center">
  <img src="docs/screenshots/home.png" width="30%" alt="KeyGo 首页" />
  <img src="docs/screenshots/results.png" width="30%" alt="KeyGo 搜索结果" />
  <img src="docs/screenshots/settings.png" width="30%" alt="KeyGo 设置" />
</p>

## 下载

前往 [GitHub Releases](https://github.com/nanoxxs/KeyGo/releases) 下载最新 APK。

当前版本：`v1.17.1`

> Android 安装第三方 APK 时可能需要允许浏览器或文件管理器“安装未知应用”。请只从本仓库的 Releases 页面下载安装包。

## 本地构建

### 环境要求

- Flutter SDK 3.x
- Dart SDK `^3.12.2`
- Android SDK
- Android 5.0（API 21）或更高版本

### 运行

```bash
git clone git@github.com:nanoxxs/KeyGo.git
cd KeyGo
flutter pub get
flutter run
```

### 构建 APK

```bash
flutter build apk --release
```

构建结果位于：

```text
build/app/outputs/flutter-apk/app-release.apk
```

## 自定义搜索平台

在“设置 → 搜索配置”中添加平台，并使用 `{keyword}` 作为关键词占位符。例如：

```text
https://example.com/search?q={keyword}
```

KeyGo 会在搜索时将占位符替换为经过编码的用户输入内容。

## 项目结构

```text
lib/main.dart             应用界面与业务逻辑
android/                  Android 原生配置与平台跳转实现
assets/                   启动图标源文件
docs/screenshots/         README 界面截图
RELEASES.md               本地版本记录
```

## 隐私

搜索平台配置和搜索历史保存在设备本地。KeyGo 本身不提供账号系统，也不会将这些数据上传到 KeyGo 服务器。

## License

本项目基于 [MIT License](LICENSE) 开源。
