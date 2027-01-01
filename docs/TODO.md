# BragiMint 开发计划与待办事项 (TODO)

> *仅保留尚未完成且有明确收益的事项，已完成项与过度设计项已清理（P0 可靠性与安全修复见 PR #23，AMLL 国内镜像与 LrcApi 见 PR #24，第一阶段 Bug 修复与细节完善已完成）。产品原则：仅接入免 API Key / Token 且中国大陆可用的音源。*

---

## 一、 功能规划

### 1. 扩展标签物理读写升级（无 Rust 路线，待选型）
> 现状：`audiotags` 仅暴露基础字段，无法物理写入扩展标签（注释、作曲人等）；`audio_metadata_reader` 存在 FLAC/OGG 字段映射缺陷（已拦截）。

- [ ] **方案 A：基于已有 FFmpeg 的流拷贝重写**：通过 `-c copy -metadata key=value` 结合 `file_service.dart` 原子替换写回扩展标签，全格式支持且零新依赖。
- [ ] **方案 B：基于 TagLib C++ FFI 绑定（如 `dart_taglib`）**：待其成熟且与本项目 Dart SDK 约束对齐后再评估统一替换 `audiotags` + `audio_metadata_reader` 并核对 Windows 产物体积。

### 2. 专业歌词编辑器进阶（远期）
- [ ] 从文本编辑演进为专属时间轴编辑界面：支持 LRC 毫秒级打点、逐字/逐句时间标签高亮，并与音频试听联动校轴。

### 3. 歌词搜索改为按源增量展示
> 现状：`LyricsSearchDialog._runSearch` 等待 `LyricsProvider.searchCandidatesForItem` → `LyricsRepository.searchAll` 对全部启用源 `Future.wait` 完成后，才一次性把 `LyricsMatcher.rankCandidates` 的结果赋给 `_candidates`；搜索期间结果区仅显示 `CircularProgressIndicator`，任一慢源都会拖住所有结果。
> 对照：元数据搜索在 `MetadataSearchDialog._runFullSearch` 中按源分别调用 `_fetchSource`，每个源一返回就 `setState` 写入 `_resultsBySource`，`_visibleCandidates` 实时按 `MetadataRepository.compareMatchResults`（置信度 → 信息丰富度 → 源顺序）重排，并即时预选最优候选与加载封面；`_loadingSources` / `_fetchedSources` / `_failedSources` 跟踪各源状态，慢源或失败源不影响其他源先展示。
- [ ] 参考元数据搜索改造歌词搜索链路（`LyricsRepository` / `LyricsProvider` / `LyricsSearchDialog`）：各源返回即回填候选并按现有 `LyricsMatcher` 排名规则重排，先出快源结果；保留单源失败隔离与诊断信息，沿用 `_searchSeq` 防止重搜竞态，且不覆盖用户已手动选中的候选。

### 4. 收起侧边栏悬停提示遮挡相邻按钮（远期）
> 现状：Flutter `Tooltip` 的 `_ExclusiveMouseRegion` 会吞掉浮窗矩形的命中测试（`ignorePointer` 只作用于内容），鼠标移到被浮窗覆盖的相邻图标上时不会触发其提示，需先移出浮窗边缘；社区 issue #142465 / #161169 尚未修复。

- [ ] 若实测影响明显，给收起态侧边栏图标通过 `Tooltip.positionDelegate` 将提示弹出到图标右侧以避开竖直按钮列；保留图标提示，不删浮窗、不自绘 Overlay。
