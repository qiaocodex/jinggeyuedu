# 静阁阅读 · JingGe Reader

> 本地优先的 Flutter 阅读器：本地 / 云盘 / 书源三种书源，支持流式阅读、翻页阅读、高亮笔记、语音朗读与 EPUB 图文排版。

静阁阅读（仓库名：`jinggeyuedu`）是一个用 Flutter 编写的阅读应用，核心数据全部保存在本地（Hive CE），无自建后端。当前主要交付平台为 Android，同时保留 Windows / Web 工程能力。

---

## 功能特性

### 阅读

- **本地导入**：TXT / EPUB，自动识别 UTF-8 / GBK 编码，自动切分章节。
- **EPUB 还原**：读取 EPUB3 `nav` 与 EPUB2 `toc.ncx` 目录作为真实章节标题；解析内嵌封面；正文插图按原位置排版（滚动与翻页模式均支持）。
- **云盘书库（WebDAV）**：填写坚果云等 WebDAV 账号后可浏览目录；TXT 按章 Range 流式读取，EPUB 下载后本地解析。
- **书源搜索**：支持非 JS 规则书源的搜索、详情、目录、正文抓取；支持 Legado JSON 书源原样导入；正文按章懒加载，入架不卡顿。
- **翻页阅读**：`PageView` + 自研分页测量，左右点击翻页，章节末页继续点击自动进入下一章；也支持上下滚动模式。
- **阅读设置**：4 套主题、字号 / 行距 / 字距 / 页边距、首行缩进、日夜模式。

### 精读与辅助

- 选词高亮（4 色）、高亮笔记、按章节查看笔记并跳回原文。
- 本地词典查词、在线翻译（失败自动降级）、生词本。
- TTS 语音朗读：按句朗读、播放 / 暂停 / 继续、上一句 / 下一句、语速调节、当前句高亮跟随。

### 发现与数据

- 分类导航、猜你喜欢、热门榜单、编辑精选、新书速递。
- 本地搜索 + 多书源聚合搜索，按「书名 + 作者」去重合并，失败源友好降级。
- 阅读统计、书签、成就系统、模拟云同步（本地快照）。
- 全部书籍、章节、进度、书签、高亮、笔记、生词、设置保存在本地 Hive。

---

## 技术栈

| 项 | 说明 |
| --- | --- |
| 框架 | Flutter 3.50 / Dart 3.14 |
| 状态管理 | Provider（`AppState` 单一状态中枢） |
| 持久化 | Hive CE（JSON 字符串 Box，封面 / 插图使用二进制 Box） |
| 解析 | `archive`（ZIP）、`xml`（OPF / nav / ncx） |
| 网络 | `http` / WebDAV、可配置超时与失败降级 |
| 平台 | Android、Windows、Web；iOS 提供工程（需 macOS 构建） |

---

## 快速开始

```bash
# 安装依赖
flutter pub get

# 运行（自动选择已连接设备）
flutter run

# 静态检查与测试
flutter analyze
flutter test

# Android
flutter build apk --release

# Windows
flutter build windows --release

# Web
flutter build web --release
```

构建产物：

- Android：`build/app/outputs/flutter-apk/app-release.apk`
- Windows：`build/windows/x64/runner/Release/`
- Web：`build/web/`

iOS 工程位于 `ios/`，需在 macOS + Xcode 环境下构建（Windows 无法构建 iOS）。

---

## 平台支持与下载

| 平台 | 状态 | 获取方式 |
| --- | --- | --- |
| Android | 完整支持 | [Releases](https://github.com/qiaocodex/jinggeyuedu/releases) 下载 `*.apk` |
| Windows | 完整支持 | Releases 下载 `*-windows-x64.zip`，解压后运行 `jinggeyuedu.exe` |
| Web | 支持（TTS 除外） | Releases 下载 `*-web.zip`，用 HTTP 服务托管 `build/web` |
| iOS | 提供工程，未构建 | 仓库内 `ios/`，需 macOS + Xcode 编译 |

所有版本的安装包与阶段说明统一放在 [Releases](https://github.com/qiaocodex/jinggeyuedu/releases) 页面。

## 版本与已解决的问题

> 每个大版本只保留该分支最新的子版本。完整记录见 [CHANGELOG.md](CHANGELOG.md)。

### 1.3 分支（当前主线，最新 v1.3.11）

| 版本 | 解决的问题 |
| --- | --- |
| 1.3.1 | 书源验证通过但搜索无结果：修正书源地址规范化与搜索请求判断。 |
| 1.3.2 | 搜索结果混入 `{"code":200,...}`、`{{book.book_name}}` 等模板垃圾；过滤占位符与配置 JSON。 |
| 1.3.3 | 书源只能逐个删除：新增批量删除。 |
| 1.3.4 | 误删全部书源后无法恢复：新增「恢复内置书源」。 |
| 1.3.5 | 书源“假搜索”排查：补充请求诊断信息，定位超时 / 解析失败。 |
| 1.3.6 | 网络异常缺少可读提示：增加网络诊断输出。 |
| 1.3.7 | 上千章书源入架卡住：目录先入架，正文按章懒加载并缓存。 |
| 1.3.8 | 阅读器缺少基本体验：新增翻页阅读、阅读主题、日夜模式、排版设置。 |
| 1.3.9 | 本地 EPUB 封面不显示：解析内嵌封面并持久化到二进制 Box，书架渲染封面。 |
| 1.3.10 | 翻页末页点屏幕无法进入下一章；夜间按钮与阅读主题重复；阅读页上下空白过多。 |
| 1.3.11 | 插图版 EPUB 章节识别失败且图片不显示：改用 nav / ncx 目录识别章节，合并 spine 兜底；解析并渲染正文插图，图片按宽高比参与分页，朗读 / 书签 / 字数统计剔除图片标记。 |

### 1.2 阶段

非 JS 书源引擎与 Legado JSON 书源导入：搜索、详情、目录、正文抓取，按章懒加载。

### 1.1 阶段

云盘书库（WebDAV）：账号配置、目录浏览、TXT 按章流式读取、EPUB 下载解析入架。

### 1.0（第二阶段基线）

本地导入、流式阅读、阅读设置、进度书签、高亮笔记、成就、推荐、聚合搜索、TTS、词典与生词本。

---

## 项目结构

```text
lib/
├── main.dart                  # 入口：初始化存储与全局状态
├── app.dart                   # MaterialApp 与主题装配
├── core/
│   ├── app_theme.dart         # 设计令牌与主题
│   ├── reader_palette.dart    # 阅读器主题
│   └── utils/                 # 章节切分 / 文本解码 / 格式化
├── data/
│   ├── models/                # Book / Highlight / VocabEntry / Achievement ...
│   └── services/              # 存储、导入解析、书源引擎、WebDAV、TTS、词典
├── state/
│   └── app_state.dart         # 状态中枢（ChangeNotifier）
└── ui/
    ├── screens/               # 书架 / 阅读器 / 发现 / 搜索 / 我的 / 生词本
    ├── widgets/               # 通用卡片、词典面板、成就提示等
    └── actions/               # 阅读器入口等复用动作
test/                          # 单元测试
```

---

## 数据与隐私

- 书籍、章节、进度、书签、高亮、笔记、生词、封面、插图均保存在本地 Hive。
- 无账号、无登录、无自建后端。
- 仅在以下操作联网：WebDAV 云盘、聚合搜索 / 书源验证、在线翻译。

---

## 已知限制

- PDF 暂不支持。
- 书源引擎仅支持非 JS 规则；含 JS 的 Legado 规则会明确提示不可用。
- 云同步为本地快照模拟，非多设备实时同步。
- Web 端不支持 TTS（友好降级）。
- 旧版本导入的 EPUB 未保存插图数据，需删除后重新导入。

---

## License

个人阅读工具，样章内容为原创示例。欢迎 Issue 与建议。
