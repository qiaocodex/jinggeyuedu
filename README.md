# 静阁阅读 · JingGe Reader

> 本地优先的 Flutter 阅读器：本地 / 云盘 / 书源三种书源，支持流式阅读、翻页阅读、高亮笔记、语音朗读与 EPUB 图文排版。

静阁阅读是一个用 Flutter 编写的阅读应用。书籍、章节、进度、书签、高亮与笔记全部保存在本机（Hive CE），没有账号、没有登录、没有自建后端。当前主要交付 Android，同时支持 Windows / Web；iOS 工程已保留，需在 macOS 上构建。

## 为什么没有账号和云端书架？

个人阅读器的核心是「打开就能读」。注册、登录、同步书架这些步骤，对只想安静看书的场景反而是负担；而阅读记录又是很私人的数据，没必要上传到别人的服务器。

所以静阁阅读做了三个取舍：

- **打开即读**：不注册、不联网也能导入本地 TXT / EPUB。
- **内容来源自己决定**：本地文件、坚果云等 WebDAV 云盘、非 JS 规则书源，三种入口并存。
- **数据留在本机**：所有阅读数据存在本地 Hive；只有打开 WebDAV、执行书源搜索 / 验证、使用在线翻译时才会联网。

## 工作原理

```text
本地 TXT / EPUB ─┐
WebDAV 云盘 ─────┼─→ 解析（编码识别 / nav·ncx 目录 / 书源规则）
书源搜索 ────────┘            ↓
                        按章切分与懒加载
                              ↓
                Hive CE 本地存储（书籍 / 章节 / 进度 / 笔记）
                              ↓
              阅读器渲染（上下滚动 / 左右翻页 / TTS 朗读）
```

## 功能一览

### 阅读

- **本地导入**：TXT / EPUB，自动识别 UTF-8 / GBK 编码，自动切分章节。
- **EPUB 还原**：读取 EPUB3 `nav` 与 EPUB2 `toc.ncx` 目录作为真实章节标题；解析内嵌封面；正文插图按原位置排版，滚动与翻页模式都支持。
- **云盘书库（WebDAV）**：填写坚果云等 WebDAV 账号后浏览目录；TXT 按章 Range 流式读取，EPUB 下载后本地解析。
- **书源搜索**：支持非 JS 规则书源的搜索、详情、目录、正文抓取；支持 Legado JSON 书源原样导入；正文按章懒加载，上千章入架不卡顿。
- **翻页阅读**：`PageView` + 自研分页测量，左右点击翻页，章节末页继续点击自动进入下一章；也支持上下滚动模式。
- **阅读设置**：4 套主题、字号 / 行距 / 字距 / 页边距、首行缩进、日夜模式。

### 精读与辅助

- 选词高亮（4 色）、高亮笔记、按章节查看笔记并跳回原文。
- 本地词典查词、在线翻译（失败自动降级）、生词本。
- TTS 语音朗读：按句朗读、播放 / 暂停 / 继续、上一句 / 下一句、语速调节、当前句高亮跟随。
- 内置离线语音包：系统没有中文语音时，可下载约 30MB 的离线模型（sherpa-onnx VITS），之后断网也能朗读，不再依赖手机系统语音。

### 发现与数据

- 分类导航、猜你喜欢、热门榜单、编辑精选、新书速递。
- 本地搜索 + 多书源聚合搜索，按「书名 + 作者」去重合并，失败源友好降级。
- 阅读统计、书签、成就系统、本地快照式云同步。
- 全部书籍、章节、进度、书签、高亮、笔记、生词、设置保存在本地 Hive。

## 下载与安装

所有安装包都在 [Releases](https://github.com/qiaocodex/jinggeyuedu/releases) 页面，当前最新为 **v1.3.11**：

| 平台 | 产物 | 安装方式 |
| --- | --- | --- |
| Android | `jinggeyuedu-1.3.11-epub-images.apk` | 传到手机直接安装（需允许安装未知来源应用） |
| Windows | `jinggeyuedu-1.3.11-windows-x64.zip` | 解压后运行 `jinggeyuedu.exe` |
| Web | `jinggeyuedu-1.3.11-web.zip` | 解压后用任意静态 HTTP 服务托管（TTS 除外） |
| iOS | 源码 `ios/` | 需 macOS + Xcode 自行编译 |

Releases 里也保留了 1.0 / 1.1 / 1.2 各阶段的历史包。

## 从源码运行

要求 Flutter 3.50 stable（Dart ^3.14）。

```bash
# 1. 安装依赖
flutter pub get

# 2. 运行（自动选择已连接设备）
flutter run

# 3. 静态检查与测试
flutter analyze
flutter test

# 4. 按平台构建
flutter build apk --release          # Android → build/app/outputs/flutter-apk/app-release.apk
flutter build windows --release      # Windows → build/windows/x64/runner/Release/
flutter build web --release          # Web     → build/web/
```

iOS 工程位于 `ios/`，需在 macOS + Xcode 环境下构建（Windows 无法构建 iOS）。

## 书源与云盘怎么填

**WebDAV（坚果云等）**：在「云盘书库」里填服务地址、账号和应用密码。坚果云需在官网「安全设置」里生成应用密码，不要直接填登录密码。TXT 支持按章 Range 流式读取，EPUB 会先下载再解析。

**书源**：支持非 JS 规则的 Legado 书源，可整份 JSON 原样导入。含 JS 规则的源会在导入时明确提示不可用。搜索失败时优先看书源页的诊断信息，能区分超时、地址错误与解析失败。

## 平台支持

| 平台 | 状态 | 说明 |
| --- | --- | --- |
| Android | 完整支持 | 主要交付平台，含 TTS 与全部阅读功能 |
| Windows | 完整支持 | 桌面端阅读、导入、WebDAV、书源搜索 |
| Web | 支持（TTS 除外） | 浏览器托管，朗读功能友好降级 |
| iOS | 提供工程，未构建 | 需 macOS + Xcode，功能与 Android 对齐 |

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

## 常见问题

| 现象 | 原因 / 解决 |
| --- | --- |
| 书源验证通过但搜索无结果 | 检查书源地址与网络超时；书源页有请求诊断信息。1.3.1 起已修正地址规范化与搜索请求判断，先升级到最新版 |
| 搜索结果里混入 `{"code":200}`、`{{book.book_name}}` | 模板占位符与配置 JSON 已过滤（1.3.2），升级即可 |
| 上千章的书入架卡住 | 1.3.7 起目录先入架、正文按章懒加载并缓存，不会一次性抓全文 |
| 翻页模式末页点屏幕进不了下一章 | 1.3.10 已修复；仍异常请确认版本 |
| 插图版 EPUB 章节错乱或图片不显示 | 1.3.11 改用 nav / ncx 识别章节并解析插图；旧版本导入的书需删除后重新导入 |
| 导入的书源不能搜索 | 含 JS 规则的 Legado 书源暂不支持，导入时会提示 |
| PDF 打不开 | 暂不支持 PDF |
| Web 端没有朗读声音 | Web 端不支持 TTS，功能已友好降级 |
| 「云同步」不是多设备实时同步 | 当前是本地快照模拟，不是联网实时同步 |

## 数据与隐私

- 书籍、章节、进度、书签、高亮、笔记、生词、封面、插图均保存在本地 Hive。
- 无账号、无登录、无自建后端。
- 仅在以下操作联网：WebDAV 云盘、聚合搜索 / 书源验证、在线翻译。

## 已知限制

- PDF 暂不支持。
- 书源引擎仅支持非 JS 规则；含 JS 的 Legado 规则会明确提示不可用。
- 云同步为本地快照模拟，非多设备实时同步。
- Web 端不支持 TTS（友好降级）。
- 旧版本导入的 EPUB 未保存插图数据，需删除后重新导入。

## 版本与更新

当前版本 **v1.5.1**（修复内置书源无法搜索、朗读无缝衔接、多发音人、搜索封面），完整版本记录见 [CHANGELOG.md](CHANGELOG.md)，历史阶段包见 [Releases](https://github.com/qiaocodex/jinggeyuedu/releases)。

## License

个人阅读工具，样章内容为原创示例。欢迎 Issue 与建议。
