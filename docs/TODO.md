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

### 3. 收起侧边栏悬停提示遮挡相邻按钮（远期）
> 现状：Flutter `Tooltip` 的 `_ExclusiveMouseRegion` 会吞掉浮窗矩形的命中测试（`ignorePointer` 只作用于内容），鼠标移到被浮窗覆盖的相邻图标上时不会触发其提示，需先移出浮窗边缘；社区 issue #142465 / #161169 尚未修复。

- [ ] 若实测影响明显，给收起态侧边栏图标通过 `Tooltip.positionDelegate` 将提示弹出到图标右侧以避开竖直按钮列；保留图标提示，不删浮窗、不自绘 Overlay。

### 4. 修正歌词源错误响应被误判为成功空结果
> 现状：部分歌词源在 HTTP 200 但业务错误码或 JSON 结构异常时直接返回空候选且不附带 `LyricSourceIssue`（如 `qq_music_lyrics_source.dart` 的 `req_1['code'] != 0`、`netease_lyrics_source.dart` 的 `result` / `songs` 结构异常、`kuwo_lyrics_source.dart` 的 `abslist` 非列表、`migu_lyrics_source.dart` 的 `result` 非列表），被仓储记为 `empty` 而非失败，导致增量搜索的部分失败统计与全失败提示漏报。
- [ ] 让上述源在业务错误码或结构异常时返回对应的 `LyricSourceIssue`（如 `httpError` / `parseError`），并补充源层与增量搜索失败计数的回归测试。
