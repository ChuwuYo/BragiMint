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

### 3. 跨工作台文件列表共享（设置项）
> 现状：`AudioProvider`、`LyricsProvider`、`TranscodeProvider`、`SpectrogramProvider` 各自维护独立列表与清空逻辑；`FileTaskCoordinator` 仅负责按路径加锁及重命名/替换/标签/歌词/分隔符事件同步，侧边栏清空按钮（`lib/widgets/common/left_sidebar.dart`）目前只清空当前页。另三套音频扩展名白名单不一致（首页 `supportedAudioExtensions` 含 `wv/dsf/dff` 不含 `wav`，转码 `supportedTranscodeInputExtensions` 含 `wav` 不含 `wv/dsf/dff`，频谱 `supportedSpectrogramExtensions` 最宽）。

- [ ] **新增设置项（如 `shareFileList`，默认关闭）**：按 `AppConfigs` 持久化流程（模型、安全解析、`main.dart` 加载与快照、测试）接入，并与现有 `singleFileAddMode` / `directoryAddMode` 协同。
- [ ] **共享路径集合而非强同步重活**：由 `FileTaskCoordinator` 统一维护共享文件路径集合与增删/替换/清空操作；各工作台仅惰性消费自身支持的扩展名子集（避免导入一次文件夹就同时触发 4 个页面的标签读取、歌词扫描、ffprobe 探测），切换页面时再按需同步并明确不支持格式的处理策略。
- [ ] **统一清空与忙状态保护**：开启共享时，侧边栏清空按钮一次性清空共享状态；若任一工作台正忙（重命名/转码/批量抓歌词/渲染频谱），需拦截或跳过忙中工作台，防止任务执行途中状态被清掉。
- [ ] **对齐重命名后列表行为**：明确开启共享时 `AudioProvider.renameAll()` 完成后是原地更新共享路径（配合现有 `onFileRenamed`），避免切到其他工作台时曲目凭空消失。

### 4. FFmpeg 工具链管理升级
> 现状：频谱分析页已在本分支落地，当前已有 3 个 FFmpeg 消费者（`TranscodeProvider`、`SpectrogramProvider`、`CoverImageService`）。`FfmpegBinaryService` 本身无状态，已支持自定义路径 / 工具目录 / 系统 `PATH` 优先级、来源标签（`transcode_settings.dart` 已展示路径与来源）及 `-version` 校验（目前仅对自定义路径触发并丢弃版本号）；`PlatformPaths.isSystemLocation()` 与 `userWritableBinaryFolderPath()` 也已避开只读安装目录（Windows `%LOCALAPPDATA%\BragiMint\tools\ffmpeg\windows`、Linux `$XDG_DATA_HOME/BragiMint/tools/ffmpeg/linux`）。但状态与刷新逻辑仍分散在 `TranscodeProvider` 和 `SpectrogramProvider` 两边（靠 `main.dart` 监听同步），词条与设置入口仍挂在 `transcode*` 下；`CoverImageService` 仅拿 `customFfmpegPath` 字符串重新解析。下载常量 `ffmpegWindowsDownloadUrl` 目前指向 `ffmpeg-release-full.7z`，且 `pubspec.yaml` 无解压依赖。

- [ ] **提升为全局共享能力（优先级最高）**：抽出全局 `FfmpegBinaryProvider`（及独立的「FFmpeg 工具链」设置区块），统一维护 `ffmpeg` / `ffprobe` 的解析结果、自定义路径、校验状态与刷新流程，整理迁移共用 l10n 词条；`TranscodeProvider`、`SpectrogramProvider`、`CoverImageService` 统一消费同一份已解析路径（`CoverImageService` 直接接收已解析路径，避免 Isolate 内重复查 `PATH`）。
- [ ] **补齐一键下载并安装（优先 Windows）**：复用 `UpdateService` / `HttpSourceSupport` / `SystemProxyResolver` 的流式下载、进度回调、取消令牌、SHA-256 校验、符号链接防护与系统代理基建（先抽通用下载校验工具，避免耦合更新错误枚举与 GitHub URL 白名单）。
  - Windows 写入现有 `userWritableBinaryFolderPath()`（绝不写安装目录）；优先选更轻量的 `.zip` 构建（如 `essentials.zip`）并核对官方 SHA-256，解压方案评估零新依赖（系统 `tar.exe`/`Expand-Archive`）或按规范引入 Dart 解压库；
  - 校验完成后提取 `ffmpeg` 与 `ffprobe`（Linux 需 `chmod +x`），用 `-version`（单横杠）验证可运行，再通过 `FileService.replaceFileAtomically` 原子替换进目标目录；
  - Linux 优先提供包管理器安装命令的一键复制按钮（复用更新模块体验，如 `sudo apt install ffmpeg`），静态构建下载作为可选后续项。
- [ ] **补齐可运行能力探测与版本展示**：
  - 将 `validateBinary()` 扩展为对所有来源（自定义 / 工具目录 / 系统 `PATH`）均执行探测并按 `(path, size, mtime)` 缓存，避免每次切页重复拉起子进程；
  - 保留并解析 `-version` 首行版本号（以及按需做轻量的滤镜/编码器探测，如 `showspectrumpic`、`libmp3lame` 等），在「FFmpeg 工具链」设置面板中统一展示路径、来源、版本号与可用/异常状态，方便排障。
