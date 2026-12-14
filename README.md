# KeyGo

一款专注、快速的 Android 聚合搜索工具。输入一次关键词，即可直接选择小红书、B 站、抖音、微博、美团、淘宝、京东、拼多多等平台进行搜索，也可以使用自定义 AI 接口整理答案，减少在信息流中反复打开应用和输入关键词的步骤。

[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter)](https://flutter.dev/)
[![Platform](https://img.shields.io/badge/platform-Android-3DDC84?logo=android&logoColor=white)](https://www.android.com/)
[![License](https://img.shields.io/badge/license-GPL--3.0-black.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/ecouus/KeyGo?include_prereleases)](https://github.com/ecouus/KeyGo/releases)

## 功能

- 一次输入关键词，直接跳转到已安装 App 的搜索结果
- 内置常用平台，并支持添加、编辑和删除自定义搜索平台
- 每个平台均可独立启用、停用、拖动排序、编辑和删除
- 内置平台动作模板库，支持搜索、分类、安装状态和同 App 多动作
- 可选仅显示当前手机已安装的平台
- 支持“全部”“内容”“购物”“本地生活”等多套搜索配置
- 提供动作列表和紧凑网格两种搜索结果展示方式
- 保存本地搜索历史，可随时清除
- 搜索历史支持单条删除和隐私模式
- 支持导出、分享、覆盖或合并导入 JSON 配置备份，可选择是否包含 AI 对话历史
- 支持从 Android 分享菜单和“处理文本”直接带入关键词
- 可选 AI 搜索：支持 OpenAI 兼容接口、模型自动发现、流式回答和 Markdown 渲染
- AI 回答支持上下文追问、多轮时间线、上滑回看、历史恢复、单个删除和请求取消
- AI 设置会实时保存；支持模型下拉选择或手动填写，并可最多同时测试 3 个模型的首字响应速度
- AI 流式回答具备首字与空闲超时保护，避免请求长时间无响应时一直停留在加载状态
- 应用仍在后台运行时，从桌面再次打开会保持之前的页面和对话状态
- AI 可选“必须联网”或“联网优先”；只有接口明确不支持联网工具时才允许降级
- AI 功能默认关闭，未启用时不会在首页显示 AI 搜索入口
- 支持系统、浅色和深色主题
- 启动图标自动跟随 Android 系统深浅色模式
- 使用 Shadcn UI 与 Lucide 图标构建简洁、统一的圆角界面

## 界面预览

<p align="center">
  <img src="docs/screenshots/home-v213.png" width="30%" alt="KeyGo 首页" />
  <img src="docs/screenshots/ai-settings-v213.png" width="30%" alt="KeyGo AI 设置" />
  <img src="docs/screenshots/settings-v213.png" width="30%" alt="KeyGo 设置" />
</p>

## 下载

前往 [GitHub Releases](https://github.com/ecouus/KeyGo/releases) 下载最新 APK。

当前稳定版本：`v2.1.4`（应用版本 `2.1.4+6129`）

当前提供的 APK 为 `arm64-v8a` 架构，适用于绝大多数现代 Android 真机。

> Android 安装第三方 APK 时可能需要允许浏览器或文件管理器“安装未知应用”。请只从本仓库的 Releases 页面下载安装包。

## 本地构建

### 环境要求

- Flutter SDK 3.x
- Dart SDK `^3.12.2`
- Android SDK
- Android 7.0（API 24）或更高版本

### 运行

```bash
git clone git@github.com:ecouus/KeyGo.git
cd KeyGo
flutter pub get
flutter run
```

### 构建 APK

```bash
flutter build apk --release --split-per-abi
```

arm64 构建结果位于：

```text
build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

## 自定义搜索平台

在“设置 → 搜索配置”中添加平台，并使用 `{keyword}` 作为关键词占位符。例如：

```text
https://example.com/search?q={keyword}
```

KeyGo 会在搜索时将占位符替换为经过编码的用户输入内容。

平台的 App 内跳转能力取决于目标应用公开或实际支持的 URL Scheme、Android Intent 和 Deep Link。不同版本的目标应用可能具有不同兼容性。

## AI 搜索

AI 搜索默认关闭。启用方式：

1. 打开“设置 → AI 搜索”。
2. 填写 OpenAI 兼容的 API URL 和 API Key。
3. 点击“获取可用模型”，在模型名称右侧下拉选择或直接手动填写模型。
4. 可选点击“测试连接”，最多同时测试 3 个模型的首字响应速度；测试可取消。
5. 返回首页输入问题，选择首个“使用 AI 回答”入口。

KeyGo 使用 Responses API 的 `web_search` 工具进行原生联网搜索。接口服务商和所选模型需要实际支持该能力；不支持时服务端可能返回错误。AI 回答会以 Markdown 渲染，来源链接直接显示在回答中。一次对话中的后续提问会携带之前的问答作为上下文；本地历史页可恢复或单个删除对话。配置字段实时保存，API Key 仍仅保存到设备安全存储。

## 项目结构

```text
lib/main.dart             应用界面与业务逻辑
android/                  Android 原生配置与平台跳转实现
assets/                   启动图标源文件
docs/screenshots/         README 界面截图
RELEASES.md               本地版本记录
```

## 隐私

搜索平台配置、搜索方案和搜索历史保存在设备本地偏好设置中；AI 对话与每条消息保存在本地 SQLite 数据库。API Key 使用 Android Keystore 支持的安全存储保存，不写入项目文件或普通偏好设置。导出配置备份时，可自行决定是否包含 AI 对话历史。

KeyGo 本身不提供账号系统或中转服务器。启用 AI 搜索后，用户输入和必要的上下文会直接发送至用户自行配置的第三方 API 服务；其数据处理方式由相应服务商决定。

## License

本项目基于 [GNU GPL v3.0](LICENSE) 开源。界面使用 [prism_ui](https://github.com/chen08209/prism_ui)（GPL-3.0），随附于 `packages/prism_ui`，其中改编的第三方代码保留原许可证，见 `packages/prism_ui/NOTICE`。
