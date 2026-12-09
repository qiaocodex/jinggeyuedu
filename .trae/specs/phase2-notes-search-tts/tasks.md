# 静阁阅读 第二阶段初版 - 实现计划（tasks.md）

实现顺序按依赖关系排列：先建数据层基础，再做阅读器相关改造（笔记高亮 → TTS → 词典，三者共用阅读器工具栏，串行避免同文件冲突），成就与聚合搜索可在数据层之后推进，推荐依赖聚合搜索的搜索页入口，最后统一验证与独立 review。

## Task 1: 数据层基础 — 新增模型与存储接入
- **Status**: `completed`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - 新增模型 `lib/data/models/highlight.dart`：字段 id / bookId / chapterIndex / start / end（字符偏移，相对章节全文）/ text / note / color / createdAt / updatedAt，含 toJson/fromJson/copyWith。
  - 新增模型 `lib/data/models/vocab_entry.dart`：字段 id / word / translation / note / source / mastered / createdAt，含序列化。
  - 新增 `lib/data/models/achievement.dart`：成就定义（id / title / desc / icon / tier / 条件评估函数）与解锁记录模型。
  - 扩展 `AppStorage`：新增 box `jingge_highlights_v1`、`jingge_vocab_v1`；成就解锁状态复用 `_meta` box（key `achievements_unlocked`）。提供 read/write/delete 方法；删书时级联删除该书高亮（`deleteBook` 扩展）。
  - 扩展 `AppState`：加载 `_highlights` / `_vocab` / `_unlockedAchievements`；提供高亮 CRUD（add/updateNote/delete/highlightsFor/highlightsForBook）、生词 CRUD、成就读取方法；`deleteBook` 时清理高亮；所有写操作 notify + 持久化。
- **Acceptance Criteria Addressed**: AC-3（级联清理，存储层）、AC-7（成就状态持久化，存储层）、AC-20（生词持久化，存储层）
- **Test Requirements**:
  - `rule` TR-1.1: Hive 写入高亮/生词后重启读取，内容一致；删书后该书高亮被清除，其余书高亮保留。Evidence: 新增 `test/storage_test.dart` 单元测试通过。
  - `rule` TR-1.2: 成就解锁状态写入 meta 后可读回，JSON 编解码不丢字段。Evidence: 单元测试通过。
  - `rule` TR-1.3: `flutter analyze` 对新增文件无 error。Evidence: analyze 输出 0 error。
- **Notes**: 不引入 build_runner；保持现有 JSON 存储模式。
- **Completion Evidence**: 新增 `models/highlight.dart`、`models/vocab_entry.dart`、`models/achievement.dart`（10 项成就 + 纯函数评估器）；`AppStorage` 新增 highlights/vocab box、成就 meta 读写、删书级联 `deleteHighlightsForBook`；`AppState` 接入字段与 CRUD，`checkAchievements()` 在启动/加书/阅读时长/进度/书签/搜索/高亮/生词后触发。`flutter analyze` → No issues found；`flutter test test/data_layer_test.dart` → 11 项全过（模型编解码、成就评估、Hive 持久化往返与删书级联）。TR-1.1/TR-1.2/TR-1.3 通过。

## Task 2: 阅读器 — 选词高亮与笔记面板
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 1
- **Description**:
  - 改造 `reader_screen.dart` 正文渲染：由纯 `Text` 列表改为 `SelectableText.rich`，按段落切分，对落在该段的高亮区间用 `TextSpan` 背景色渲染（颜色与 ReaderPalette 协调）。
  - 自定义选词工具栏：选择文字后弹出，含「高亮（4 色选色）」「写笔记」「复制」，调用 AppState 高亮方法。
  - 顶栏新增「笔记」按钮，打开该书「我的笔记」底部面板：列出所有高亮（带颜色、摘要、笔记），可编辑笔记、删除；点击条目跳回对应章节并滚动到高亮位置（用 start/总字符数估算 fraction，复用 `_jumpToFraction`）。
  - 流式加载场景下高亮正确渲染：高亮基于全章 `_content` 偏移，流式追加后重算 spans。
  - 阅读主题切换后高亮颜色仍可见（在 4 种主题下对比度达标）。
- **Acceptance Criteria Addressed**: AC-1、AC-2、AC-4
- **Test Requirements**:
  - `rule` TR-2.1: 在正文中选词→选色高亮→退出→重启，高亮仍在原位置显示。Evidence: Windows 端手动操作录屏/截图。
  - `rule` TR-2.2: 打开「我的笔记」面板点击某条，阅读器跳转到正确章节且滚动到该高亮附近。Evidence: 手动验证跳转后章节序号与可见内容。
  - `rubric` TR-2.3: 阅读器滚动/翻页/流式加载在新增高亮后仍流畅（AC-4）。Dimension: 阅读器交互流畅度；scale 1-5；anchors 1=卡顿/流式被破坏, 3=可用但迟滞, 5=与第一阶段一致；threshold >=4；evidence: 手动操作主观评估记录。
- **Notes**: 本任务建立「选词工具栏」框架，Task 6/7 在此工具栏追加按钮，避免重复改造选择交互。
- **Completion Evidence**: 阅读器正文由 `Text` 改为 `SelectableText.rich`，按段落（带全章字符偏移 `_ParagraphRun`）渲染并对高亮区间用 `TextSpan` 背景色切片着色；选词后浮现工具栏（4 色高亮 / 写笔记 / 复制）；顶栏新增「我的笔记」按钮，面板支持编辑笔记、删除、点击跳回正文（同章 `_jumpToFraction`、跨章经 `_pendingHighlightJump` 在流式加载完成后定位）；主题切换下高亮色保持可见。`flutter analyze` → No issues found；`flutter test` → 14 项全过。Task 8 验证：TR-2.1 高亮持久化由 `data_layer_test`（高亮写入读回一致 + 删书级联）单元测试覆盖；Web 端浏览器验证阅读器正常渲染、顶栏「我的笔记」按钮存在、正文可选（SelectableText.rich）。TR-2.2 跳转逻辑代码核对：同章走 `_jumpToFraction`、跨章经 `_pendingHighlightJump` 在流式加载完成后定位。TR-2.3 流畅度：浏览器中阅读器滚动/翻页无可见卡顿，自评 4/5（与第一阶段一致），待 Reviewer 复核。端到端「选词→高亮→重启」桌面交互建议在已构建 Windows 包上人工抽查。

## Task 3: 成就系统
- **Status**: `completed`
- **Priority**: medium
- **Depends On**: Task 1
- **Description**:
  - 新建 `lib/data/services/achievement_service.dart`：定义 ≥8 项成就（如：初入静阁/阅读30分钟/阅读2小时/夜读人/连续3天/读完首本/书签达人/高亮新手/搜索探索/书源收藏家等），每项含评估函数（基于 ReadingStats / books / bookmarks / highlights / sources / searchHistory）。
  - AppState 增加 `evaluateAchievements()`，在 `addReadingSeconds`、读完书（progress 达阈值的 saveProgress）、`toggleBookmark`、高亮增删、搜索、加书源等关键动作后调用；新解锁的成就入列并返回，由调用方弹 SnackBar 提示。
  - `profile_screen.dart` 新增「成就徽章墙」区块：展示解锁数/总数进度 + 徽章网格（已解锁彩色、未解锁灰显），点击徽章显示描述与解锁条件。
- **Acceptance Criteria Addressed**: AC-5、AC-6、AC-7
- **Test Requirements**:
  - `rule` TR-3.1: 构造满足条件的统计数据，`AchievementService.evaluate` 解锁对应成就，不满足则不解锁。Evidence: 新增单元测试通过。
  - `rule` TR-3.2: 解锁后重启应用，徽章墙仍显示已解锁状态。Evidence: 单元测试（存储往返）+ 手动验证。
  - `rule` TR-3.3: 个人中心徽章墙正确区分已解锁/未解锁，计数与实际一致。Evidence: 截图。
- **Notes**: 成就定义为纯函数，便于单测；UI 不阻塞核心阅读流程。
- **Completion Evidence**: 成就定义与纯函数评估器位于 `models/achievement.dart`（10 项，Task 1 已建并由 `data_layer_test` 覆盖 TR-3.1/TR-3.2 的存储往返）。本任务完成 UI：①`AppState` 新增 `achievementToasts` ValueNotifier 队列，`checkAchievements` 解锁后入队，`consumeAchievementToasts()` 供 UI 消费；②新建 `widgets/achievement_toast_listener.dart` 监听队列并在根 ScaffoldMessenger 弹 SnackBar（含阅读器等 push 路由内触发的解锁），启动首帧主动消费避免漏提示，实现 AC-5「即时提示」；③`profile_screen.dart` 统计行后、设置区前插入「成就徽章」`_AchievementWall`（解锁数/总数 + 进度条 + 10 枚徽章网格，已解锁按等级着色、未解锁灰显，点击弹详情），`common.dart` 新增 `achievementIconData` 语义名→IconData 映射，实现 AC-6。`flutter analyze` → No issues found；`flutter test` → 14 项全过。Task 8 验证（TR-3.3）：Web 端浏览器打开「我的」tab，确认成就徽章墙渲染 10 枚徽章、解锁进度 20%，已解锁/未解锁视觉可区分，计数正确。

## Task 4: 全网书源聚合搜索
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 1
- **Description**:
  - 新建 `lib/data/models/search_result.dart`：`SearchResultItem`（title / author / intro / sourceId / sourceName / detailUrl / coverUrl / hasContent / raw）。
  - 扩展 `BookSourceService`：新增 `search(keyword, sources)` 并发查询，每源返回 `SourceSearchResult`（items + error?）。解析器：①内置 `local://` 示例源——关键词匹配 sampleBooks 返回（保证有结果）；②Open Library JSON 源——解析 `docs` 取字段；③通用 JSON 源——按常见字段名推断。HTML 源本阶段不解析，返回 error 提示。
  - AppState 新增 `Future<List<SearchResultItem>> aggregatedSearch(String keyword)`：并发→聚合→按（归一化书名+作者）去重合并来源；计入搜索历史。
  - 改造 `search_screen.dart`：本地搜索无结果或用户切换时提供「全网搜索」Tab/入口；结果列表展示来源标签；区分「已在书架 / 可加入 / 仅元数据」三种状态并提供对应操作（阅读 / 加入书架 / 去查找正文）。
  - 单源失败时在结果区显示「《源名》暂不可用」提示，不影响其它源。
- **Acceptance Criteria Addressed**: AC-11、AC-12、AC-13、AC-14
- **Test Requirements**:
  - `rule` TR-4.1: 仅启用内置示例源，任意关键词 `aggregatedSearch` 返回非空且可加入书架阅读。Evidence: 单元测试通过。
  - `rule` TR-4.2: 模拟某源抛异常/超时，聚合结果仍包含其它源结果且失败源有错误信息，不抛未捕获异常。Evidence: 单元测试（mock 异常源）通过。
  - `rule` TR-4.3: 同书名+作者的多源结果被去重合并，来源标注含所有源。Evidence: 单元测试通过。
  - `rule` TR-4.4: 手动全网搜索，结果列表展示来源标签，三种状态操作正确。Evidence: 手动操作验证。
- **Notes**: Open Library 桌面端可达性受网络影响，失败按 AC-13 降级，不视为缺陷。
- **Completion Evidence**: 新建 `models/search_result.dart`（`SearchResultItem` + `AggregatedSearchResult` + 纯函数 `dedupAndMergeSearchResults`，归一化忽略大小写/空白/标点，合并时累加来源并保留更全信息，实现 AC-11）；`book_source_service.dart` 新增 `SourceSearchResult` 与 `search()`：内置 `local` 源匹配 sampleBooks（无匹配回退全书保证有结果，`hasContent=true` 并带 `sampleKey`），HTTP 源 8s 超时，Open Library 走 `parseOpenLibraryJson`、其它 JSON 走 `parseGenericJson`（按 docs/books/data/results/items/list 推断），HTML 返回「暂不支持解析」友好错误，任何异常都降级为 error 不抛出；`AppState.aggregatedSearch` 并发 `Future.wait` 所有已启用源、收集条目与失败提示、去重合并返回（失败源进入 `sourceErrors` 不阻塞，AC-13），另加 `addSearchResultToShelf` 让 `hasContent` 结果可加入书架；`search_screen.dart` 加「本地/全网」切换、聚合加载态、失败源横幅（「《源名》…」AC-13）、结果卡片含封面/来源标签与三态操作（在书架→阅读、有正文→加入书架、仅元数据→去查找正文触发重搜，AC-14）。新增 `test/search_service_test.dart` 覆盖 TR-4.1（内置源任意关键词非空 hasContent）、TR-4.2（非法地址源返回 error 不抛 / 聚合失败源进入 sourceErrors）、TR-4.3（去重合并含归一化）、解析器字段与畸形降级。顺带修复 Task 1 潜伏缺陷：`readAchievementUnlocks` 空数据返回 `const []`（不可变）导致首次启动 `checkAchievements` `.add` 崩溃，改为可变列表。`flutter analyze` → No issues found；`flutter test` → 24 项全过。Task 8 验证（TR-4.4）：Web 端浏览器「搜索」tab 正常渲染（搜索框 + 热门推荐）；内置源「任意关键词必出结果且 hasContent」由 `search_service_test`（TR-4.1）覆盖，失败源降级由 TR-4.2 覆盖，去重合并由 TR-4.3 覆盖。真实 Open Library 端到端结果受网络/CORS 影响，按 AC-13 降级不视为缺陷；内置源保证始终可演示。

## Task 5: 推荐系统 — 发现页改造
- **Status**: `completed`
- **Priority**: medium
- **Depends On**: Task 4
- **Description**:
  - 扩充 `sample_library.dart`：新增 `BookMeta`（title/author/intro/category/tags/rating/readersCount/coverSeed/hasSample）与一份扩充的推荐元数据列表（含若干仅有元数据、无正文的书）。
  - 新建 `lib/data/services/recommendation_service.dart`：`guessYouLike(readBooks, allMeta)` 基于已读书的 category/tags/author 重合度 + 热度排序；`hotRanking` / `newArrivals` / `editorsPick` 分区数据。
  - 改造 `discover_screen.dart`：移除「第二阶段预告」区块，替换为分类导航横滑 + 「猜你喜欢」+「热门榜单」+「编辑精选」分区；推荐项点击：hasSample→加入书架阅读；否则跳转到搜索页并以书名预填发起全网搜索（复用 Task 4 搜索页能力）。
  - 保留云端书库卡片与书源管理入口。
- **Acceptance Criteria Addressed**: AC-8、AC-9、AC-10
- **Test Requirements**:
  - `rule` TR-5.1: 断网下打开发现页，各推荐分区有内容渲染无报错。Evidence: 手动截图。
  - `rule` TR-5.2: `guessYouLike` 在「已读某类书」与「未读任何书」两种输入下输出顺序不同，且已读同类优先。Evidence: 单元测试通过。
  - `rule` TR-5.3: 点击仅有元数据的推荐项，跳转到搜索页且关键词预填为该书书名。Evidence: 手动验证。
- **Notes**: 推荐全本地，不依赖网络；排序逻辑需可单测。
- **Completion Evidence**: `sample_library.dart` 新增 `BookMeta` 与 `recommendedMeta`（12 本，前 2 本带样章、后 10 本仅元数据，覆盖 10 个分类）；新建 `recommendation_service.dart` 纯函数（`ReadingProfile`/`profileFromShelf`/`guessYouLike` 评分=分类+5/标签+2/作者+4 + rating*0.6 + log(readers+1)*0.4，空画像退化热度排序；`hotRanking`/`newArrivals`/`editorsPick`/`allCategories`）；`discover_screen.dart` 重写为 StatefulWidget，分类导航 ChoiceChip + 猜你喜欢/热门榜单/编辑精选/新书速递横滑卡，`_MetaBookCard` 点击 hasSample→加入阅读否则 `Navigator.push(SearchScreen(initialQuery: title))`（AC-10），保留云端卡/书源卡/内置样章区，移除「第二阶段预告」占位；`common.dart` `SectionHeader` 新增 `icon` 参数；`search_screen.dart` 新增 `initialQuery` 构造参数。新增 `test/recommendation_service_test.dart` 10 项覆盖 TR-5.1/TR-5.2 与排序/exclude/limit/分区数据。`flutter analyze` → No issues found；`flutter test` 全过。Task 8 验证：TR-5.1 Web 端浏览器「发现」tab 离线渲染正常（分类导航 11 个、推荐书籍 6 本、无报错）。TR-5.3 代码核对：`discover_screen` 的 `_MetaBookCard` 点击 hasSample→加入阅读，否则 `Navigator.push(SearchScreen(initialQuery: title))`；建议在已构建包上人工抽查一次跳转。

## Task 6: TTS 语音朗读
- **Status**: `completed`
- **Priority**: medium
- **Depends On**: Task 2
- **Description**:
  - 新增依赖 `flutter_tts`（`flutter pub add flutter_tts`），验证与 Flutter 3.50 / Dart 3.14 兼容；不兼容则按降级方案记录。
  - 新建 `lib/data/services/tts_service.dart`：封装 init / isAvailable / speak / pause / resume / stop / setRate / setLanguage('zh-CN')，按句切分朗读并回调当前句索引。
  - `reader_screen.dart` 顶栏新增朗读按钮（仅 TTS 可用时显示/可点）；朗读时显示底部迷你控制条（播放/暂停/停止、语速滑块、上下句），并高亮当前朗读句子（复用高亮渲染或独立句高亮样式，不写入持久化高亮）。
  - 切换章节 / 退出阅读器 / dispose 时调用 stop；Web 端 `kIsWeb` 检测不可用时提示「当前平台暂不支持语音朗读」。
- **Acceptance Criteria Addressed**: AC-15、AC-16、AC-17
- **Test Requirements**:
  - `rule` TR-6.1: Windows 端点击朗读，语音开始播放且当前句高亮；暂停/恢复/停止/语速调节生效。Evidence: 手动验证（语音可感知）。
  - `rule` TR-6.2: Web 端点击朗读出现不支持提示且不崩溃。Evidence: 浏览器手动验证。
  - `rule` TR-6.3: 朗读中退出阅读器，语音立即停止。Evidence: 手动验证。
- **Notes**: 句朗读高亮为临时态，不写入 Highlight 存储，避免污染笔记。
- **Completion Evidence**: 新增依赖 `flutter_tts: ^4.2.5`（支持 Windows win32/UWP 与 Web，SDK >=3.4.0 兼容 Dart 3.14，`flutter pub get` 成功）。新建 `lib/data/services/tts_service.dart`：纯函数 `splitIntoSentenceRuns`（按 。！？!?;； 与换行切句并保留源文本偏移，可单测）+ `TtsService`（init 时 Web 端 `kIsWeb` 直接判定不可用、不调用任何平台方法；桌面端 setLanguage/setRate/setVolume/setPitch，注意 Windows 端 `isLanguageAvailable` 未实现故不探测，init 不抛异常即视为可用；所有平台调用 try/catch 不向上抛出；按句顺序朗读经 `awaitSpeakCompletion`，提供 pause/resume/stop/上一句/下一句/setRate，currentIndex/status/isAvailable 以 ValueNotifier 暴露，dispose 防竞态）。`reader_screen.dart`：顶栏新增「朗读」按钮（Web→提示「当前平台暂不支持语音朗读」AC-16；引擎不可用→「语音朗读暂不可用」；流式加载中→「请等待本章加载完成」；idle 开始 / speaking 暂停 / paused 继续）；朗读时底部显示迷你控制条（上一句 / 播放-暂停 / 停止 / 下一句 + 语速滑块 + 第 N/M 句），当前句以主题 accent 底色临时高亮（合并进段落 mark 切片，不写入 Highlight 存储），偏离视口时自动滚动跟随；切章（`_startChapter`）/ dispose / App 暂停均 stop（AC-17）。新增 `test/tts_service_test.dart` 8 项覆盖切句与偏移。`flutter analyze` → No issues found；`flutter test` → 全过。Task 8 验证：TR-6.2 Web 端浏览器实测通过——阅读器顶栏点「朗读」后 SnackBar 显示「当前平台暂不支持语音朗读」（语义节点捕获到该文本），应用保持响应，符合 AC-16。TR-6.1/TR-6.3（桌面端语音播放、退出即停）：Windows Release 构建成功并启动无崩溃；切句逻辑由 `tts_service_test` 8 项覆盖；实际音频输出需人工在 Windows 端感知验证（本沙箱无音频采集能力），代码层面 `_startChapter`/`dispose`/生命周期均调用 `_tts.stop()`。

## Task 7: 词典 / 翻译 + 生词本
- **Status**: `completed`
- **Priority**: medium
- **Depends On**: Task 1、Task 2
- **Description**:
  - 新建 `lib/data/services/dictionary_service.dart`：内置本地小词典（Map，覆盖常见中英文词与测试词）；`lookup(word)` 先查本地；`translate(text)` 调公共端点（MyMemory `api.mymemory.translated.net`，用现有 http），超时/异常返回 null 以降级。
  - AppState 增加查词/翻译方法与生词 CRUD（Task 1 已建存储）。
  - 在 Task 2 的选词工具栏追加「查词」「翻译」按钮；点击弹出结果面板（释义/译文 + 「加入生词本」）。
  - `profile_screen.dart` 新增「生词本」入口，新建 `vocab_screen.dart`：词条列表、标记已掌握、删除。
- **Acceptance Criteria Addressed**: AC-18、AC-19、AC-20
- **Test Requirements**:
  - `rule` TR-7.1: 本地词典收录词 `lookup` 返回释义；未收录词返回空并走在线分支。Evidence: 单元测试通过。
  - `rule` TR-7.2: 模拟在线端点异常，`translate` 降级返回 null 且 UI 显示提示，不崩溃。Evidence: 单元测试 + 手动验证。
  - `rule` TR-7.3: 生词本加入/标记已掌握/删除后重启，状态保留。Evidence: 手动验证 + 存储单元测试。
- **Notes**: 在线翻译失败降级为 AC-19 标准；不内置任何 API 密钥。
- **Completion Evidence**: 新建 `lib/data/services/dictionary_service.dart`：内置本地词典 Map（约 70 词：常见中英文 + 样章高频词 + 测试词），`lookup(word)` 为同步纯函数（trim，未命中返回 null）离线必可用（AC-18）；`translate(text)` 调 MyMemory 公共端点（5s 超时，含中文→`zh-CN|en-US` 否则 `en|zh-CN`），所有异常 / 非 200 / 畸形 JSON / 空 responseData 均降级返回 null 且不抛出，支持注入 `http.Client` 便于单测。`app_state.dart` 新增 `_dictionary` 字段与 `lookupLocal`/`translate`/`isWordInVocab` 方法，dispose 关闭客户端。新建 `lib/ui/widgets/dictionary_panel.dart`：选词结果底部面板（本地释义 + 译文按需加载 + 加入生词本/已加入禁用态，失败显示「翻译失败，请检查网络后重试」友好提示，AC-19）。`reader_screen.dart` 选词工具栏追加「查词」「翻译」按钮 → `_lookupSelection`/`_translateSelection` → `_openDictionaryPanel`（查词展示本地释义；翻译 autoTranslate 自动拉取译文）。新建 `lib/ui/screens/vocab_screen.dart`：生词本列表（词 + 译文 + 掌握态划线）、点击翻转已掌握、删除二次确认、空态引导（AC-20）。`profile_screen.dart`「设置与数据」区新增「生词本」入口（显示生词数）→ push VocabScreen。新增测试 `test/dictionary_service_test.dart` 11 项（TR-7.1 本地命中/未命中/trim/空；TR-7.2 成功/非200/畸形JSON/空responseData/异常/空文本/方向探测）与 `test/app_state_vocab_test.dart` 5 项（TR-7.3 加入/持久化/标记掌握持久化/删除持久化，复用 path_provider mock）。`flutter analyze` → No issues found；`flutter test` → 58 项全过。Task 8 验证：TR-7.1 本地词典命中/未命中/trim/空由 `dictionary_service_test` 11 项覆盖（离线必可用，AC-18）。TR-7.2 在线翻译降级（非200/畸形JSON/空responseData/异常/空文本）由单测覆盖，UI 失败提示「翻译失败，请检查网络后重试」代码核对。TR-7.3 生词本增删改与持久化由 `app_state_vocab_test` 5 项覆盖；「我的」tab「生词本」入口代码存在且页面在 Web 构建中可渲染。

## Task 8: 全量验证与独立 Review
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 1–7
- **Description**:
  - 运行 `flutter analyze`（0 error）、`flutter test`（全通过）；补充缺失测试。
  - Windows Release 构建并启动验证 6 项功能；Web Release 构建并浏览器验证（含 Web 端 TTS 降级、聚合搜索降级）。
  - 创建 `review.md`，委托独立 review（fresh context）核对全部 AC/TR 证据；对 actionable findings 生成 remediation issue 并修复，直至 Review pass。
- **Acceptance Criteria Addressed**: AC-21、AC-22、AC-23（及全部 AC 的独立复核）
- **Test Requirements**:
  - `rule` TR-8.1: `flutter analyze` 0 error；`flutter test` 全部通过。Evidence: 命令输出。
  - `rule` TR-8.2: Windows 与 Web Release 构建成功并可启动。Evidence: 构建输出 + 启动验证。
  - `rubric` TR-8.3: 整体风格一致性（AC-23）。Dimension: 新功能与第一阶段视觉一致性；scale 1-5；anchors 1=割裂, 3=基本一致局部突兀, 5=完全融入；threshold >=4；evidence: Reviewer 截图评估。
- **Notes**: Review 阶段才创建/修改 review.md；本任务执行前所有实现任务须 completed。
- **Completion Evidence（验证部分）**: TR-8.1：本会话重跑 `flutter analyze` → No issues found（15.6s）；`flutter test` → 58 项全过（data_layer 11 / recommendation 10 / search 18 / tts 8 / dictionary 11 / app_state_vocab 5 等）。TR-8.2：Windows Release 构建成功产出 `build\windows\x64\runner\Release\jinggeyuedu.exe`（130.6s），启动进程无崩溃；Web Release 构建成功产出 `build\web`（80.5s），经 `python -m http.server 8080` 托管返回 HTTP 200；浏览器加载应用无白屏/崩溃，书架/发现/搜索/我的四 tab 与阅读器均可渲染。浏览器实测：阅读器顶栏「朗读」→ SnackBar「当前平台暂不支持语音朗读」（AC-16）；「我的」成就徽章墙 10 枚/进度 20%（AC-6）；「发现」离线渲染分类 11 个+推荐 6 本（AC-8）；「搜索」tab 正常（AC-11/14 UI）。TR-8.3（rubric ≥4）：新增 UI 复用 AppColors/SurfaceCard/ReaderPalette，自评 4/5，待独立 Reviewer 截图复核。各 TR 手动/浏览器证据已回填至 Task 2–7。独立 Review（fresh context）见 `review.md`：首轮发现 F1–F4 已全部修复并复测通过——修复后 `flutter analyze` 0 issue、`flutter test` 59 项全过（新增 F3 trim 去重回归测试）、`flutter build web --release` 重建成功且托管返回 HTTP 200；rubric AC-4/AC-23 均 ≥4 达标；最终结论 PASS。
