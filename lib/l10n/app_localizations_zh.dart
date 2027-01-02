// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => 'BragiMint';

  @override
  String get clearList => '清空列表';

  @override
  String get language => '语言';

  @override
  String get followSystem => '自动';

  @override
  String get chinese => '简体中文';

  @override
  String get english => 'English';

  @override
  String get switchToDark => '深色模式';

  @override
  String get switchToLight => '浅色模式';

  @override
  String get themeColor => '主题色';

  @override
  String get themeHueLabel => '色相 (Hue)';

  @override
  String get addFiles => '添加文件';

  @override
  String get scanDirectory => '扫描文件夹';

  @override
  String get namingMode => '命名模式';

  @override
  String namingModeHint(Object artist, Object title) {
    return '选择或输入自定义模式（例如：$artist - $title）';
  }

  @override
  String get patternArtistTitle => '艺术家 - 标题';

  @override
  String get patternTitleArtist => '标题 - 艺术家';

  @override
  String get patternTrackTitle => '音轨号 - 标题';

  @override
  String get patternAlbumArtistTrackTitle => '专辑艺术家 - 音轨号 - 标题';

  @override
  String get patternArtistAlbumTitle => '艺术家 - 专辑 - 标题';

  @override
  String get customPattern => '自定义模式';

  @override
  String get filter => '筛选';

  @override
  String get showAll => '显示全部';

  @override
  String get showNoRenameNeeded => '仅显示无需重命名';

  @override
  String get showNeedRename => '仅显示需重命名';

  @override
  String get sort => '排序';

  @override
  String get sortByName => '按文件名';

  @override
  String get sortByArtist => '按艺术家';

  @override
  String get sortByTitle => '按标题';

  @override
  String get sortBySize => '按大小';

  @override
  String get sortByModifiedTime => '按修改时间';

  @override
  String get emptyTitle => '拖入或添加音频文件开始整理';

  @override
  String get emptySubtitle => '支持 MP3、FLAC、M4A 等常见音频格式';

  @override
  String get noMatchTitle => '没有符合当前筛选的文件';

  @override
  String get noMatchSubtitle => '请调整筛选条件后再查看';

  @override
  String processingProgress(int percent) {
    return '处理中... $percent%';
  }

  @override
  String totalFiles(int count) {
    return '共 $count 个文件';
  }

  @override
  String get startRename => '开始';

  @override
  String renameCompleted(int count) {
    return '完成！成功重命名 $count 个文件';
  }

  @override
  String renamePartial(int renamed, int failed) {
    return '已重命名 $renamed 个文件，$failed 个失败';
  }

  @override
  String get readingMetadata => '正在读取元数据...';

  @override
  String get readFailed => '读取失败';

  @override
  String get nameMatches => '名称符合标准';

  @override
  String get renameToPrefix => '重命名为：';

  @override
  String get unknownArtist => '未知艺术家';

  @override
  String get unknownTitle => '未知标题';

  @override
  String get unknownAlbum => '未知专辑';

  @override
  String get untitledTrack => '未命名音轨';

  @override
  String get metadataReadFailed => '无法读取元数据';

  @override
  String get renameFailed => '重命名文件失败';

  @override
  String get unknownError => '未知错误';

  @override
  String get editTags => '编辑标签';

  @override
  String get metadataEditorTitle => '编辑元数据';

  @override
  String get metadataTitle => '标题';

  @override
  String get metadataTrackArtist => '曲目艺术家';

  @override
  String get metadataAlbumArtist => '专辑艺术家';

  @override
  String get metadataAlbum => '专辑';

  @override
  String get metadataTrackNumber => '音轨号';

  @override
  String get metadataTrackTotal => '总音轨数';

  @override
  String get metadataYear => '年份';

  @override
  String get metadataGenre => '流派';

  @override
  String get metadataComment => '注释';

  @override
  String get metadataPrimaryTitle => '主要信息';

  @override
  String get metadataPrimarySubtitle => '核心曲目与专辑信息';

  @override
  String get metadataExtendedTitle => '其他项';

  @override
  String get metadataExtendedSubtitle => '光盘编号与节拍 (BPM)';

  @override
  String get metadataDiscNumber => '光盘号';

  @override
  String get metadataDiscTotal => '总光盘数';

  @override
  String get metadataBpm => 'BPM (节拍)';

  @override
  String get expandEditor => '展开编辑';

  @override
  String get apply => '应用';

  @override
  String get confirm => '确认';

  @override
  String get cancel => '取消';

  @override
  String get close => '关闭';

  @override
  String get invalidNumber => '请输入有效的数字';

  @override
  String invalidHueRange(int min, int max) {
    return '请输入 $min 到 $max 之间的色相值';
  }

  @override
  String get sortAscending => '升序';

  @override
  String get sortDescending => '降序';

  @override
  String get sidebarExpand => '展开侧边栏';

  @override
  String get sidebarCollapse => '收起侧边栏';

  @override
  String get sidebarTooNarrow => '窗口太窄，拖宽窗口后可展开';

  @override
  String get navHome => '主页';

  @override
  String get navSettings => '设置';

  @override
  String get appearance => '外观';

  @override
  String get themeMode => '主题模式';

  @override
  String get interfaceFont => '界面字体';

  @override
  String get defaultFont => '默认（内置字体）';

  @override
  String get chooseFont => '选择字体';

  @override
  String get searchFonts => '搜索已安装字体';

  @override
  String get noFontsFound => '未找到字体';

  @override
  String get restoreDefaultFont => '恢复默认';

  @override
  String get fontPreviewSample => '落霞与孤鹜齐飞，秋水共长天一色 · Aa 0123456789';

  @override
  String get fontScale => '字体大小';

  @override
  String get fontScaleHelp => '拖动滑块可在下方实时预览文字效果，点击“应用”后生效到整个界面。';

  @override
  String get fontScalePreviewTitle => '实时预览';

  @override
  String get fontScalePending => '未应用';

  @override
  String get fontScalePreviewHeading => '音频标签与标题预览';

  @override
  String get fontScalePreviewCaption => 'FLAC · 24-bit / 96 kHz · 音轨 01';

  @override
  String get renameSettings => '标签与重命名';

  @override
  String get singleFileAddMode => '添加单文件时';

  @override
  String get directoryAddMode => '扫描文件夹时';

  @override
  String get addModeAppend => '追加到列表';

  @override
  String get addModeReplace => '替换现有列表';

  @override
  String get artistSeparator => '艺术家分隔符';

  @override
  String get artistSeparatorSubtitle =>
      '点击未选符号会加入并设为当前生成分隔符；点击其他已选符号可将其切换为当前；再次点击当前符号可取消（至少保留一个）。其余已选符号用于兼容已有文件名，避免误判需要重命名。';

  @override
  String get artistSplitDelimiters => '艺术家识别分隔符';

  @override
  String get artistSplitDelimitersSubtitle => '按这些符号拆分标签中的多位艺术家；清空后仅按标签原生多值拆分。';

  @override
  String get artistSplitDelimiterHint => '输入自定义符号（如 , 或 feat.）';

  @override
  String get artistSplitDelimiterAdd => '添加';

  @override
  String get artistSplitDelimiterReset => '恢复默认';

  @override
  String get artistSplitDelimiterEmpty => '当前无自定义分隔符，仅按标签原生多值拆分';

  @override
  String get artistSplitDelimiterInvalid => '请输入非空白且不含换行符的符号';

  @override
  String get artistSplitDelimiterDuplicate => '该分隔符已存在';

  @override
  String get maxArtistsInFileName => '文件名艺术家上限';

  @override
  String get maxArtistsInFileNameSubtitle => '限制文件名中最多保留的艺术家数量，防止文件名过长。';

  @override
  String get maxArtistsUnlimited => '不限制';

  @override
  String get artistOverflowSuffix => '超出时的替代符号';

  @override
  String get artistOverflowSuffixNone => '仅截断';

  @override
  String maxArtistsPreview(String preview) {
    return '示例：$preview';
  }

  @override
  String get scrollTabsLeft => '向左滚动分类';

  @override
  String get scrollTabsRight => '向右滚动分类';

  @override
  String artistSeparatorActive(String separator) {
    return '用于生成文件名：$separator';
  }

  @override
  String get artistSeparatorKeepOne => '至少需要保留一个分隔符';

  @override
  String get navTranscode => '转码';

  @override
  String get transcodeStart => '开始转码';

  @override
  String transcodeCompleted(int count) {
    return '完成！成功处理 $count 个文件';
  }

  @override
  String transcodeProgress(int percent) {
    return '处理中... $percent%';
  }

  @override
  String transcodeTotalFiles(int count) {
    return '共 $count 个任务';
  }

  @override
  String get transcodeEmptyTitle => '拖入或添加音频文件后即可开始转码';

  @override
  String get transcodeEmptySubtitle => '这里会显示探测结果、跳过原因和输出路径';

  @override
  String get transcodeOutputFormat => '输出格式';

  @override
  String get transcodePreset => '无损规格';

  @override
  String get transcodeMp3Bitrate => 'MP3 比特率';

  @override
  String get transcodeAllowFormatOnly => '也转换仅需换格式的文件';

  @override
  String get transcodeAllowFormatOnlySubtitle => '规格已达标但容器/格式不同时，仍执行无损封装转换。';

  @override
  String get transcodeEnableDither => '启用三角概率密度抖动';

  @override
  String get transcodeEnableDitherSubtitle => '降低位深时加入 TPDF 抖动以减少量化失真。';

  @override
  String get transcodeConcurrency => '并发数';

  @override
  String get transcodeInvalidNumber => '请输入有效数值';

  @override
  String transcodeConcurrencyLabel(Object from, Object to) {
    return '并发数（$from-$to）';
  }

  @override
  String get transcodeKeepOriginal => '保留原文件';

  @override
  String get transcodeReplaceOriginal => '替换原文件';

  @override
  String get transcodeOutputDirectory => '输出到文件夹';

  @override
  String get transcodeChooseOutputDirectory => '选择输出文件夹';

  @override
  String get transcodeOutputDirectoryRequired => '请先选择输出文件夹';

  @override
  String get transcodeFormatFlac => 'FLAC';

  @override
  String get transcodeFormatWav => 'WAV';

  @override
  String get transcodeFormatAlac => 'ALAC (.m4a)';

  @override
  String get transcodeFormatMp3 => 'MP3';

  @override
  String get transcodePresetStudio24 => '48kHz / 24bit';

  @override
  String get transcodePresetCd24 => '44.1kHz / 24bit';

  @override
  String get transcodePresetCd16 => '44.1kHz / 16bit';

  @override
  String get transcodeTaskTarget => '目标';

  @override
  String get transcodeTaskOutput => '输出';

  @override
  String get transcodeTaskUnknownOutput => '输出路径待确定';

  @override
  String get transcodeTaskUnknownProbe => '等待探测';

  @override
  String get transcodeStatusProbing => '探测中';

  @override
  String get transcodeStatusReady => '就绪';

  @override
  String get transcodeStatusSkipped => '已跳过';

  @override
  String get transcodeStatusQueued => '排队中';

  @override
  String get transcodeStatusRunning => '处理中';

  @override
  String get transcodeStatusSuccess => '成功';

  @override
  String get transcodeStatusError => '失败';

  @override
  String get transcodeSkipLossyToLossless => '有损输入不能转为无损目标';

  @override
  String get transcodeSkipAlreadyCompliantLossless => '已符合目标无损规格';

  @override
  String get transcodeSkipAlreadyCompliantMp3 => '已符合目标 MP3 采样率和比特率';

  @override
  String get transcodeSkipUnsupportedSourceFormat => '该源格式暂不支持转码';

  @override
  String get transcodeSkipNoOutputDirectory => '当前输出模式必须先选择输出文件夹';

  @override
  String get ffmpegSettings => 'FFmpeg 工具链';

  @override
  String get ffmpegBinaryMissing => '缺少 FFmpeg 二进制文件';

  @override
  String get ffmpegBinaryMissingHintWindows =>
      '请将 ffmpeg.exe 与 ffprobe.exe 添加到系统 PATH，在 FFmpeg 设置中一键下载内置版本，或放入应用工具目录中。';

  @override
  String get ffmpegBinaryMissingHintLinux =>
      '请通过包管理器安装 FFmpeg（如 sudo apt install ffmpeg），或将 ffmpeg 与 ffprobe 放入应用工具目录中。';

  @override
  String get ffmpegCustomFfmpegInvalid => '自定义的 FFmpeg 路径无效或文件不存在';

  @override
  String get ffmpegCustomFfprobeInvalid => '自定义的 FFprobe 路径无效或文件不存在';

  @override
  String get ffmpegBinaryInvalid => '检测到的 FFmpeg 可执行文件校验失败';

  @override
  String get ffprobeBinaryInvalid => '检测到的 FFprobe 可执行文件校验失败';

  @override
  String get ffmpegConfigureBinaryPath => '配置 FFmpeg';

  @override
  String get ffmpegToolchainTitle => 'FFmpeg 与 FFprobe 工具链';

  @override
  String get ffmpegToolchainHelp =>
      '所有需要 FFmpeg 的功能共用同一套工具链。可切换自动检测（应用工具目录优先，其次系统 PATH）或仅使用系统 PATH；指定自定义路径时会覆盖当前来源，路径无效将直接报错。';

  @override
  String get ffmpegBinarySourceCustom => '自定义';

  @override
  String get ffmpegBinarySourceBundled => '应用工具目录';

  @override
  String get ffmpegBinarySourceSystemPath => '系统 PATH';

  @override
  String get ffmpegBinarySourceMissing => '未找到';

  @override
  String get ffmpegBinarySourceInvalid => '路径无效';

  @override
  String ffmpegVersionLabel(String version) {
    return 'v$version';
  }

  @override
  String ffmpegCapabilitiesMissing(String capabilities) {
    return '缺少组件：$capabilities，部分功能可能无法正常工作。';
  }

  @override
  String get ffmpegPickBinaryFolder => '选择文件夹';

  @override
  String get ffmpegPickFfmpeg => '选择 ffmpeg';

  @override
  String get ffmpegPickFfprobe => '选择 ffprobe';

  @override
  String get ffmpegResetBinaryPaths => '恢复自动检测';

  @override
  String get ffmpegCustomBinaryApplied => '已更新自定义工具路径';

  @override
  String get ffmpegCustomBinaryInvalid => '所选文件不是有效的 FFmpeg/FFprobe 可执行文件';

  @override
  String get ffmpegCustomBinaryNotFoundInFolder =>
      '该文件夹中未找到 ffmpeg 或 ffprobe 可执行文件';

  @override
  String get ffmpegCustomBinaryIncompleteFolder =>
      '该文件夹必须同时包含 ffmpeg 和 ffprobe 可执行文件';

  @override
  String get ffmpegOpenDownloadPage => '打开 FFmpeg 下载页面';

  @override
  String get ffmpegOpenDownloadPageSuccess => '已打开 FFmpeg 下载页面';

  @override
  String get ffmpegOpenDownloadPageFailed => '打开 FFmpeg 下载页面失败';

  @override
  String get ffmpegOpenBinaryFolder => '打开应用工具目录';

  @override
  String get ffmpegOpenBinaryFolderSuccess => '已打开应用工具目录';

  @override
  String get ffmpegOpenBinaryFolderFailed => '打开应用工具目录失败';

  @override
  String get ffmpegOpenContainingFolder => '打开所在文件夹';

  @override
  String get ffmpegOpenContainingFolderSuccess => '已打开所在文件夹';

  @override
  String get ffmpegOpenContainingFolderFailed => '打开所在文件夹失败';

  @override
  String get ffmpegRefreshBinary => '重新检测';

  @override
  String get ffmpegRefreshBinarySuccess => '已检测到 FFmpeg 二进制文件';

  @override
  String get ffmpegRefreshBinaryStillMissing => '仍未找到 FFmpeg 二进制文件';

  @override
  String get ffmpegInstallButton => '一键下载并安装内置 FFmpeg';

  @override
  String get ffmpegDownloadBundledButton => '下载内置 FFmpeg';

  @override
  String get ffmpegReinstallButton => '重新下载 / 更新内置 FFmpeg';

  @override
  String get ffmpegSourceModeAuto => '自动（内置优先）';

  @override
  String get ffmpegSourceModeSystemPath => '系统 PATH';

  @override
  String get ffmpegRemoveBundledButton => '移除内置 FFmpeg';

  @override
  String get ffmpegRemoveBundledSuccess => '已移除内置 FFmpeg';

  @override
  String get ffmpegRemoveBundledFailed => '移除内置 FFmpeg 失败';

  @override
  String get ffmpegInstallFetchingChecksum => '正在获取官方 SHA-256 校验值...';

  @override
  String ffmpegInstallDownloadingProgress(String downloaded, String total) {
    return '正在下载 FFmpeg... $downloaded / $total';
  }

  @override
  String get ffmpegInstallVerifying => '正在校验 SHA-256...';

  @override
  String get ffmpegInstallExtracting => '正在解压 ffmpeg 与 ffprobe...';

  @override
  String get ffmpegInstallValidating => '正在验证可执行文件...';

  @override
  String get ffmpegInstallSuccess => 'FFmpeg 已安装并通过校验';

  @override
  String get ffmpegInstallCancelled => '已取消 FFmpeg 下载';

  @override
  String get ffmpegInstallLinuxHint => '请使用系统包管理器安装 FFmpeg：';

  @override
  String get ffmpegInstallErrorNetwork => '下载 FFmpeg 失败，请检查网络或代理设置。';

  @override
  String get ffmpegInstallErrorRateLimited => '下载服务器请求过于频繁，请稍后再试。';

  @override
  String get ffmpegInstallErrorUnsafeUrl => '已拦截不安全的下载链接。';

  @override
  String get ffmpegInstallErrorTooManyRedirects => '下载 FFmpeg 时重定向次数过多。';

  @override
  String get ffmpegInstallErrorTooLarge => '下载的文件超过安全大小限制。';

  @override
  String get ffmpegInstallErrorTimeout => 'FFmpeg 安装超时。';

  @override
  String get ffmpegInstallErrorChecksumMissing => '无法获取官方 SHA-256 校验值。';

  @override
  String get ffmpegInstallErrorChecksumMismatch => 'SHA-256 校验失败，已丢弃该压缩包。';

  @override
  String get ffmpegInstallErrorExtractFailed => '从压缩包解压 FFmpeg 失败。';

  @override
  String get ffmpegInstallErrorValidationFailed => '下载的 FFmpeg 可执行文件校验失败。';

  @override
  String get ffmpegInstallErrorFileSystem => '写入 FFmpeg 文件失败。';

  @override
  String get ffmpegInstallErrorBusyTasks => '请等待当前音频任务完成后再安装 FFmpeg。';

  @override
  String get ffmpegInstallErrorUnsupported => '当前平台暂不支持一键安装。';

  @override
  String get transcodeShowAll => '显示全部';

  @override
  String get transcodeShowReady => '仅显示就绪';

  @override
  String get transcodeShowSkipped => '仅显示已跳过';

  @override
  String get transcodeShowSuccess => '仅显示成功';

  @override
  String get transcodeShowError => '仅显示失败';

  @override
  String get transcodeSortByName => '按文件名';

  @override
  String get transcodeSortByFormat => '按格式';

  @override
  String get transcodeSortBySampleRate => '按采样率';

  @override
  String get transcodeSortByStatus => '按状态';

  @override
  String get transcodeNoMatchTitle => '没有符合当前筛选的任务';

  @override
  String get transcodeNoMatchSubtitle => '请调整筛选条件后再查看';

  @override
  String get transcodeSettings => '转码设置';

  @override
  String get navLyrics => '歌词';

  @override
  String get lyricsSettings => '歌词设置';

  @override
  String get lyricsStartMatch => '开始匹配';

  @override
  String get lyricsEmptyTitle => '拖入或添加音频文件以检查或获取歌词';

  @override
  String get lyricsEmptySubtitle => '自动识别内嵌及外挂歌词状态，支持批量匹配与单曲手动检索';

  @override
  String get lyricsNoMatchTitle => '没有符合当前筛选的曲目';

  @override
  String get lyricsNoMatchSubtitle => '切换筛选条件以查看其他曲目';

  @override
  String lyricsProgress(int percent) {
    return '正在处理... $percent%';
  }

  @override
  String lyricsTotalFiles(int count) {
    return '共 $count 首曲目';
  }

  @override
  String lyricsBatchCompleted(
    int saved,
    int skipped,
    int notFound,
    int failed,
  ) {
    return '完成：保存 $saved，跳过 $skipped，未找到 $notFound，失败 $failed';
  }

  @override
  String get lyricsFilterAll => '全部';

  @override
  String get lyricsFilterMissing => '无歌词';

  @override
  String get lyricsFilterLineOnly => '仅行级';

  @override
  String get lyricsFilterVerbatim => '已有逐字';

  @override
  String get lyricsFilterSaved => '本次已保存';

  @override
  String get lyricsFilterError => '未找到 / 失败';

  @override
  String get lyricsSortByName => '按文件名';

  @override
  String get lyricsSortByTitle => '按标题';

  @override
  String get lyricsSortByArtist => '按艺术家';

  @override
  String get lyricsSortByStatus => '按歌词状态';

  @override
  String get lyricsSyncNone => '无歌词';

  @override
  String get lyricsSyncPlain => '纯文本';

  @override
  String get lyricsSyncLine => '行级';

  @override
  String get lyricsSyncVerbatim => '逐字';

  @override
  String get lyricsTagEmbedded => '内嵌';

  @override
  String get lyricsTagSidecar => '外挂';

  @override
  String get lyricsStatusScanning => '扫描中';

  @override
  String get lyricsStatusSearching => '匹配中';

  @override
  String get lyricsStatusSaved => '已保存';

  @override
  String get lyricsStatusSkipped => '已跳过';

  @override
  String get lyricsStatusNotFound => '未找到';

  @override
  String get lyricsStatusError => '失败';

  @override
  String get lyricsManualSearch => '手动搜词';

  @override
  String get lyricsRemoveItem => '移除';

  @override
  String get lyricsSearchDialogTitle => '手动匹配歌词';

  @override
  String get lyricsSearchKeywordHint => '输入标题或艺术家关键词';

  @override
  String get lyricsSearchAction => '搜索';

  @override
  String get lyricsSearchEmpty => '未找到匹配的歌词候选';

  @override
  String get lyricsSearchAllFailed => '所有已选来源均请求失败，请检查网络后重试';

  @override
  String lyricsSearchPartialFailed(int failed, int total) {
    return '部分来源请求失败（$failed/$total）';
  }

  @override
  String get lyricsPreviewPlaceholder => '选择左侧候选以预览格式化后的歌词';

  @override
  String get lyricsPreviewLoading => '正在加载歌词...';

  @override
  String get lyricsPreviewUnavailable => '该候选暂无可用歌词';

  @override
  String get lyricsApplyAndSave => '应用并保存';

  @override
  String lyricsAppliedSuccess(String title) {
    return '已保存歌词：$title';
  }

  @override
  String get lyricsSaveTarget => '保存方式';

  @override
  String get lyricsSaveTargetHelp =>
      '内嵌方式直接写入音频标签（FLAC/MP3/M4A 等）；外挂方式保存为 .lrc / .ttml 文件（默认与音频同文件夹，也可自定义外挂文件夹）。';

  @override
  String get lyricsSaveTargetEmbedded => '内嵌标签';

  @override
  String get lyricsSaveTargetSidecar => '外挂文件';

  @override
  String get lyricsSaveTargetBoth => '内嵌 + 外挂';

  @override
  String get lyricsOutputFormat => '导出格式';

  @override
  String get lyricsOutputFormatHelp => '逐字格式在无逐字时间轴时会自动降级为标准行级 LRC。';

  @override
  String get lyricsFormatVerbatimLrc => '方括号逐字 LRC';

  @override
  String get lyricsFormatEnhancedLrc => '尖括号增强 LRC';

  @override
  String get lyricsFormatLineLrc => '标准行级 LRC';

  @override
  String get lyricsFormatTtml => 'TTML';

  @override
  String get lyricsTranslationLayout => '翻译排版';

  @override
  String get lyricsTranslationLayoutHelp =>
      '同时间戳多行通用性最好；同行斜杠兼容 MusicPlayer2 等播放器。翻译与罗马音行不附加逐字时间戳。';

  @override
  String get lyricsTranslationSameTimestamp => '同时间戳多行';

  @override
  String get lyricsTranslationSlashInline => '同行 / 分隔';

  @override
  String get lyricsTranslationNone => '仅原文';

  @override
  String get lyricsTracks => '歌词轨道';

  @override
  String get lyricsTracksHelp => '原文必选；开启译文或罗马音后会在源站提供时自动合并。';

  @override
  String get lyricsTrackOriginal => '原文';

  @override
  String get lyricsTrackTranslation => '译文';

  @override
  String get lyricsTrackRomanization => '罗马音';

  @override
  String get lyricsConflictPolicy => '已有歌词策略';

  @override
  String get lyricsConflictPolicyHelp => '默认跳过已有逐字歌词，允许把无歌词或仅行级曲目自动升级为逐字。';

  @override
  String get lyricsConflictSkipVerbatim => '跳过已有逐字';

  @override
  String get lyricsConflictSkipExisting => '跳过全部已有';

  @override
  String get lyricsConflictOverwrite => '强制覆盖';

  @override
  String get lyricsIncludeMetadataHeaders => '写入歌词头信息';

  @override
  String get lyricsIncludeMetadataHeadersHelp =>
      '在歌词顶部写入标题、艺术家、专辑、来源及 BragiMint 版本等标准头标签，主流播放器会自动忽略不显示。';

  @override
  String get lyricsSources => '在线歌词源';

  @override
  String get lyricsSourcesHelp => '匹配时并发搜索已启用的来源；精准匹配下优先逐字歌词，再按此处的优先级顺序选用。';

  @override
  String get lyricsSourceNetease => '网易云音乐';

  @override
  String get lyricsSourceQq => 'QQ 音乐';

  @override
  String get lyricsSourceLrclib => 'LRCLIB';

  @override
  String get lyricsSourceKugou => '酷狗音乐';

  @override
  String get lyricsSourceAmll => 'AMLL-TTML-DB';

  @override
  String get lyricsSourceKuwo => '酷我音乐';

  @override
  String get lyricsSourceMigu => '咪咕音乐';

  @override
  String get lyricsSourceQianqian => '千千音乐';

  @override
  String get lyricsSourceJoox => 'JOOX';

  @override
  String get lyricsSourceLrcapi => 'LrcApi';

  @override
  String get lyricsCheckSources => '检测可用性';

  @override
  String get lyricsCheckingSources => '检测中...';

  @override
  String lyricsSourceHealthOk(int ms) {
    return '可用 · $ms ms';
  }

  @override
  String lyricsSourceHealthEmpty(int ms) {
    return '无结果 · $ms ms';
  }

  @override
  String lyricsSourceHealthHttpError(int statusCode) {
    return 'HTTP $statusCode';
  }

  @override
  String get lyricsSourceHealthApiError => '接口异常';

  @override
  String lyricsSourceHealthApiErrorWithCode(String code) {
    return 'API $code';
  }

  @override
  String get lyricsSourceHealthTimeout => '超时';

  @override
  String get lyricsSourceHealthNetworkError => '网络异常';

  @override
  String get lyricsSourceHealthParseError => '解析异常';

  @override
  String get lyricsSourceMoveUp => '上移优先级';

  @override
  String get lyricsSourceMoveDown => '下移优先级';

  @override
  String get lyricsSourceKeepOne => '至少保留一个在线歌词源';

  @override
  String get lyricsSkipInstrumental => '跳过纯音乐';

  @override
  String get lyricsSkipInstrumentalHelp =>
      '批量匹配时跳过标题标注为伴奏/纯音乐的曲目，并忽略平台返回的纯音乐占位歌词。';

  @override
  String get lyricsEditLocal => '查看 / 编辑本地歌词';

  @override
  String get lyricsEditorTitle => '本地歌词编辑';

  @override
  String get lyricsEditorSourceEmbedded => '内嵌歌词';

  @override
  String get lyricsEditorSourceSidecar => '外挂文件';

  @override
  String get lyricsEditorImportFile => '导入文件';

  @override
  String get lyricsEditorEmptyHint =>
      '暂无本地歌词，可直接输入、粘贴，或点击「导入文件」加载 .lrc / .ttml。';

  @override
  String get lyricsEditorDecodingWarning => '检测到疑似非 UTF-8 乱码字符，请核对后再保存。';

  @override
  String get lyricsEditorOffsetLabel => '时间偏移';

  @override
  String get lyricsEditorApplyOffset => '应用偏移';

  @override
  String lyricsEditorOffsetApplied(int deltaMs) {
    return '已应用时间偏移：$deltaMs ms';
  }

  @override
  String lyricsEditorOffsetInvalid(int maxMs) {
    return '请输入 ±$maxMs ms 以内的整数偏移量';
  }

  @override
  String get lyricsEditorOffsetNoSynced => '当前文本不含同步时间戳，无法应用偏移';

  @override
  String get lyricsEditorFormatLabel => '歌词格式';

  @override
  String get lyricsEditorUndo => '上一步';

  @override
  String get lyricsEditorRedo => '下一步';

  @override
  String lyricsBatchCancelled(
    int saved,
    int skipped,
    int notFound,
    int failed,
  ) {
    return '已取消：保存 $saved，跳过 $skipped，未找到 $notFound，失败 $failed';
  }

  @override
  String get lyricsCancelling => '正在取消...';

  @override
  String get lyricsToolsTooltip => '内嵌 / 外挂互转';

  @override
  String get lyricsExtractEmbeddedToSidecar => '提取内嵌歌词到外挂文件';

  @override
  String get lyricsImportSidecarToEmbedded => '将外挂歌词写入音频标签';

  @override
  String lyricsTransferCompleted(int transferred, int skipped, int failed) {
    return '互转完成：成功 $transferred，跳过 $skipped，失败 $failed';
  }

  @override
  String lyricsTransferCancelled(int transferred, int skipped, int failed) {
    return '互转已取消：成功 $transferred，跳过 $skipped，失败 $failed';
  }

  @override
  String get lyricsSidecarDecodingError => '外挂歌词文件含非 UTF-8 乱码，已跳过写入';

  @override
  String get lyricsDownloadFile => '下载文件';

  @override
  String get lyricsDownloadDialogTitle => '保存歌词文件';

  @override
  String lyricsDownloadSuccess(String fileName) {
    return '已保存歌词文件：$fileName';
  }

  @override
  String get lyricsSidecarDirectory => '外挂歌词保存路径';

  @override
  String get lyricsSidecarDirectoryHelp =>
      '设置外挂 .lrc / .ttml 文件的保存与扫描文件夹；默认与音频同文件夹，也可统一存放到指定文件夹。';

  @override
  String get lyricsSidecarSameFolder => '与音频同文件夹';

  @override
  String get lyricsSidecarCustomFolder => '自定义文件夹';

  @override
  String get lyricsSidecarChangeFolder => '更改';

  @override
  String get lyricsSidecarResetFolder => '恢复同文件夹';

  @override
  String get lyricsSourceDisclaimerTitle => '免责声明与开源致谢';

  @override
  String get lyricsSourceDisclaimerBody =>
      '部分解码方案与翻译排版规范参考自开源项目：LDDC、WXRIW/QQMusicDecoder、163MusicLyrics 与 MusicPlayer2；社区歌词数据来自开源库 AMLL-TTML-DB (amll-dev/amll-ttml-db)、开放歌词库 LRCLIB (lrclib.net) 与开源公益接口 LrcApi (HisAtri/LrcApi)。\n\n第三方平台接口（网易云音乐、QQ 音乐、酷狗音乐、酷我音乐、咪咕音乐、千千音乐、JOOX）及词曲著作权均归原版权方与对应平台所有；本软件与上述项目及平台无官方关联，不托管、不存储亦不分发任何歌词内容，仅限个人学习与整理本地自有音频使用。';

  @override
  String get metadataSavedSuccess => '标签已保存';

  @override
  String get metadataCommentSessionOnlyHint => '仅在本次会话内存中保留（暂不写入音频文件标签）';

  @override
  String get lyricsDiscardChangesTitle => '放弃未保存的修改？';

  @override
  String get lyricsDiscardChangesMessage => '当前有未保存的修改，关闭后将会丢失。';

  @override
  String get lyricsKeepEditing => '继续编辑';

  @override
  String get lyricsDiscardAction => '放弃修改';

  @override
  String lyricsEditorSaveToTarget(String target) {
    return '保存（$target）';
  }

  @override
  String get metadataWriteFailed => '标签写入失败';

  @override
  String transcodeCompletedWithFailures(int succeeded, int failed) {
    return '转码完成：成功 $succeeded 个，失败 $failed 个';
  }

  @override
  String transcodeCancelled(int succeeded, int failed) {
    return '转码已取消：成功 $succeeded 个，失败 $failed 个';
  }

  @override
  String get transcodeCancelling => '正在取消...';

  @override
  String get windowMinimize => '最小化';

  @override
  String get windowMaximize => '最大化';

  @override
  String get windowRestore => '还原';

  @override
  String get removeItem => '从列表移除';

  @override
  String get scanDirectoryEmpty => '所选文件夹中未找到支持的音频文件';

  @override
  String get errorPermissionDenied => '权限不足，请检查文件或文件夹的访问权限';

  @override
  String get errorFileNotFound => '找不到文件或文件夹，可能已被移动或删除';

  @override
  String get errorNetworkFailed => '网络请求失败，请检查网络连接后重试';

  @override
  String get errorTimeout => '操作超时，请稍后重试';

  @override
  String get errorAudioProcessFailed => '音频处理失败，请检查文件格式或查看日志';

  @override
  String get errorInvalidFormat => '文件格式不受支持或已损坏';

  @override
  String get errorOperationFailed => '操作失败，请查看日志了解详情';

  @override
  String get retry => '重试';

  @override
  String get transcodeOutputDirectoryMissing => '所选输出文件夹不存在或已被删除';

  @override
  String lyricsFilteredFilesSummary(int visible, int total) {
    return '当前筛选 $visible / 共 $total 首（匹配全部）';
  }

  @override
  String get lyricsSearchKeywordRequired => '请输入搜索关键词';

  @override
  String get generalSettings => '通用';

  @override
  String get fileAddModeSection => '文件导入方式';

  @override
  String get fileAddModeScopeHelp => '同时作用于所有功能页的文件与文件夹导入。';

  @override
  String get shareFileListLabel => '跨工作台共享文件列表';

  @override
  String get shareFileListHelp =>
      '开启后，所有功能页共享同一份文件列表；切换页面时仅按需同步当前页支持的音频格式，不会移除不支持格式的共享记录。';

  @override
  String get clearListBusyTooltip => '有工作台正在处理任务，暂不可清空共享列表';

  @override
  String get lyricsTrackOriginalLocked => '原文轨道为必选项，不可取消';

  @override
  String get lyricsSourcesDisabled => '已停用音源';

  @override
  String get artistSampleA => '艺术家A';

  @override
  String get artistSampleB => '艺术家B';

  @override
  String get artistSampleC => '艺术家C';

  @override
  String get metadataTabTags => '基本标签';

  @override
  String get metadataTabCover => '封面';

  @override
  String get coverEmptyTitle => '暂无内嵌封面';

  @override
  String get coverEmptySubtitle => '点击「更换」从本地选择一张图片作为封面';

  @override
  String get coverLoading => '正在读取封面...';

  @override
  String get coverStatusOriginal => '当前内嵌封面';

  @override
  String get coverStatusReplaced => '已更换（保存后生效）';

  @override
  String get coverStatusCompressed => '已压缩（保存后生效）';

  @override
  String get coverStatusPendingRemoval => '将移除封面（保存后生效）';

  @override
  String get coverInfoFormat => '格式';

  @override
  String get coverInfoDimensions => '分辨率';

  @override
  String get coverInfoSize => '体积';

  @override
  String get coverDimensionsUnknown => '未知';

  @override
  String coverCompressedSummary(String before, String after, int percent) {
    return '$before → $after（减少 $percent%）';
  }

  @override
  String coverCompressedResizedOnly(String dimensions, String after) {
    return '已缩放至 $dimensions（$after）';
  }

  @override
  String get coverActionReplace => '更换';

  @override
  String get coverActionExport => '导出';

  @override
  String get coverActionCompress => '压缩';

  @override
  String get coverActionRemove => '移除';

  @override
  String get coverActionRestore => '恢复原封面';

  @override
  String get coverPickDialogTitle => '选择封面图片';

  @override
  String get coverExportDialogTitle => '导出封面图片';

  @override
  String coverExportSuccess(String fileName) {
    return '已导出封面：$fileName';
  }

  @override
  String get coverAlreadyOptimal => '当前封面已足够精简，无需进一步压缩';

  @override
  String get coverCompressing => '压缩中...';

  @override
  String get coverCompressionSettingsTitle => '封面快速压缩';

  @override
  String get coverCompressionSettingsHelp =>
      '在编辑标签的「封面」页执行快速压缩时默认重编码为 JPEG，保持宽高比且不改动音频数据。';

  @override
  String get coverCompressionQuality => 'JPEG 质量';

  @override
  String get coverCompressionMaxDimension => '最大边长';

  @override
  String get coverCompressionUnlimited => '原尺寸';

  @override
  String get metadataOnlineMatch => '在线匹配元数据';

  @override
  String get metadataSearchDialogTitle => '单曲在线匹配元数据';

  @override
  String get metadataSearchKeywordHint => '输入标题、艺术家或专辑关键词';

  @override
  String get metadataSearchSourcesLabel => '搜索来源';

  @override
  String get metadataSearchSourceKeepOne => '至少保留一个元数据来源';

  @override
  String get metadataSearchEmpty => '未找到匹配的元数据候选';

  @override
  String get metadataSearchAllFailed => '所有已选来源均请求失败，请检查网络后重试';

  @override
  String metadataSearchPartialFailed(int failed, int total) {
    return '部分来源请求失败（$failed/$total）';
  }

  @override
  String get metadataSearchPreviewPlaceholder => '请从左侧选择一条候选结果以预览元数据与封面';

  @override
  String get metadataSearchCoverLoading => '正在加载封面...';

  @override
  String get metadataSearchCoverUnavailable => '此候选暂无可用封面';

  @override
  String get metadataSearchCoverLoadFailed => '封面加载失败';

  @override
  String get metadataSearchCoverRetry => '重试';

  @override
  String get metadataSearchApplyCover => '同时写入封面';

  @override
  String get metadataSearchFieldsTitle => '将写入的标签字段';

  @override
  String get metadataSearchFieldEmpty => '（空）';

  @override
  String get metadataSearchPreservedNote =>
      '其余标签（专辑艺术家、音轨号、年份、流派、歌词等）将保持不变；未勾选封面时保留原内嵌封面。';

  @override
  String get metadataSearchApplyAction => '应用并保存';

  @override
  String metadataSearchAppliedSuccess(String title) {
    return '已写入在线元数据：$title';
  }

  @override
  String get metadataSourceItunes => 'iTunes';

  @override
  String get metadataSourceDeezer => 'Deezer';

  @override
  String get metadataSourceMusicBrainz => 'MusicBrainz';

  @override
  String get metadataSourceDisclaimerTitle => '单曲在线匹配说明与致谢';

  @override
  String get metadataSourceDisclaimerBody =>
      '单曲在线元数据与封面检索仅限手动按需使用（不用于批量扫库）。数据来源于公开与第三方接口：网易云音乐、QQ 音乐、酷狗音乐、酷我音乐、咪咕音乐、千千音乐、JOOX、iTunes Search API、Deezer Public API、MusicBrainz / Cover Art Archive（社区开放库）以及 LrcApi (HisAtri/LrcApi)。相关元数据与封面著作权归原权利人及对应平台所有，仅限个人整理本地自有音频使用。';

  @override
  String get coverCarrierEmbedded => '内嵌封面';

  @override
  String get coverCarrierSidecar => '外挂封面';

  @override
  String get coverCarrierStatusPresent => '已内嵌';

  @override
  String get coverCarrierStatusMissing => '无';

  @override
  String coverSidecarCurrentBadge(String fileName) {
    return '当前外挂：$fileName';
  }

  @override
  String get coverSidecarEmptyTitle => '未检测到外挂封面';

  @override
  String coverSidecarEmptySubtitle(String fileName) {
    return '新建时将保存为同目录 $fileName';
  }

  @override
  String coverSidecarSharedWarning(String fileName) {
    return '目录共享封面（$fileName）：修改或删除会同时影响该文件夹内的其他曲目。';
  }

  @override
  String get coverSidecarSharedConfirmTitle => '确认修改目录共享封面？';

  @override
  String coverSidecarSharedConfirmBody(String fileName) {
    return '$fileName 为当前文件夹内多首曲目共用的外挂封面，确定要保存此次修改吗？';
  }

  @override
  String get coverActionRunCompress => '执行压缩';

  @override
  String get coverActionCollapse => '收起';

  @override
  String get coverActionEmbedFromSidecar => '从外挂嵌入';

  @override
  String get coverActionSyncToSidecar => '生成外挂封面';

  @override
  String get coverSidecarNamingTitle => '默认外挂封面命名';

  @override
  String get coverSidecarNamingHelp =>
      '新建外挂封面时使用的文件名，兼容香菜播放器、MusicPlayer2、PotPlayer 与 VLC 等主流播放器。';

  @override
  String get coverSidecarNamingCover => 'cover.jpg（通用推荐）';

  @override
  String get coverSidecarNamingFolder => 'folder.jpg（资源管理器 / VLC）';

  @override
  String get coverSidecarNamingTrackName => '与音频同名（单曲独立）';

  @override
  String get coverSaveTargetTitle => '在线匹配封面保存方式';

  @override
  String get coverSaveTargetHelp => '在单曲在线匹配弹窗勾选保存封面时的默认写入载体。';

  @override
  String get coverSaveTargetEmbedded => '仅内嵌';

  @override
  String get coverSaveTargetSidecar => '仅外挂';

  @override
  String get coverSaveTargetBoth => '内嵌 + 外挂';

  @override
  String coverPartialSaveWarning(String error) {
    return '音频标签已保存，但外挂封面写入失败：$error';
  }

  @override
  String get updateSectionTitle => '软件更新';

  @override
  String get updateSectionHelp =>
      '从 GitHub Releases 检查正式版本更新。未经确认，BragiMint 不会自动安装或覆盖文件。';

  @override
  String get updateAutoCheckLabel => '启动时自动检查更新';

  @override
  String get updateAutoCheckHelp => '开启后将在启动时静默检查，且每 24 小时最多检查一次。';

  @override
  String updateCurrentVersion(String version) {
    return '当前版本：$version';
  }

  @override
  String get updateCheckNow => '检查更新';

  @override
  String get updateChecking => '检查中...';

  @override
  String get updateUpToDate => '已是最新版本';

  @override
  String updateAvailableLabel(String version) {
    return '发现新版本：$version';
  }

  @override
  String updateLastChecked(String time) {
    return '上次检查：$time';
  }

  @override
  String updateSkippedBadge(String version) {
    return '已跳过：$version';
  }

  @override
  String get updateRestoreSkipped => '恢复提示';

  @override
  String updateVersionTransition(String current, String latest) {
    return '$current → $latest';
  }

  @override
  String get updateNotesTitle => '更新说明';

  @override
  String get updateNoNotes => '暂无更新说明。';

  @override
  String get updateNoCompatibleAsset => '未找到适配当前安装方式的安装包，请前往发布页手动下载。';

  @override
  String updateAssetMeta(String fileName, String size) {
    return '安装包：$fileName（$size）';
  }

  @override
  String get updateChecksumVerified => '已提供 SHA-256 校验值';

  @override
  String get updateChecksumUnavailable => 'GitHub API 未提供校验值，建议前往发布页核对后手动下载。';

  @override
  String get updateDownloadAndInstall => '下载并安装';

  @override
  String get updateDownloadAndUpdate => '下载并更新';

  @override
  String get updateDownloadPackage => '下载安装包';

  @override
  String updateDownloadingProgress(String received, String total) {
    return '正在下载... $received / $total';
  }

  @override
  String get updateVerifying => '正在校验 SHA-256...';

  @override
  String get updateInstallingWindows => '正在启动安装程序...';

  @override
  String get updateInstallingAppImage => '正在替换 AppImage...';

  @override
  String get updateReadyToRestart => '更新已完成，重启 BragiMint 即可使用新版本。';

  @override
  String get updateRestartNow => '立即重启';

  @override
  String updateDownloadedPortable(String path) {
    return '安装包已保存到 $path，解压并替换现有文件即可完成更新。';
  }

  @override
  String get updateDownloadedDeb => '安装包已下载完成，请在终端执行以下命令进行安装：';

  @override
  String updateDownloadedAppImageManual(String path) {
    return '当前 AppImage 所在目录不可写，新版本已保存到 $path。请赋予可执行权限（chmod +x）后手动替换。';
  }

  @override
  String get updateCopyCommand => '复制命令';

  @override
  String get updateCommandCopied => '已复制安装命令';

  @override
  String get updateOpenFolder => '打开文件夹';

  @override
  String get updateOpenFolderFailed => '无法打开下载文件夹。';

  @override
  String get updateOpenLinkFailed => '无法打开发布页面。';

  @override
  String get updateOpenReleasePage => '打开发布页';

  @override
  String get updateSkipVersion => '跳过此版本';

  @override
  String get updateDownloadCancelled => '已取消下载';

  @override
  String get updateChannelWindowsInstaller => 'Windows 安装版';

  @override
  String get updateChannelWindowsPortable => 'Windows 便携版';

  @override
  String get updateChannelLinuxDeb => 'Linux .deb';

  @override
  String get updateChannelLinuxAppImage => 'Linux AppImage';

  @override
  String get updateChannelLinuxTarGz => 'Linux tar.gz';

  @override
  String get updateChannelUnsupported => '暂不支持';

  @override
  String get updateErrorNetwork => '无法连接 GitHub，请检查网络后重试。';

  @override
  String get updateErrorRateLimited => '触发 GitHub API 请求频率限制，请稍后重试或打开发布页。';

  @override
  String get updateErrorInvalidResponse => 'GitHub 返回的发布信息格式异常。';

  @override
  String get updateErrorUnsafeUrl => '已阻止不安全的下载链接。';

  @override
  String get updateErrorTooManyRedirects => '下载重定向次数过多。';

  @override
  String get updateErrorTooLarge => '安装包大小超出安全上限。';

  @override
  String get updateErrorTimeout => '请求超时，请重试。';

  @override
  String get updateErrorChecksumMissing => '缺少 SHA-256 校验值，已阻止自动安装。';

  @override
  String get updateErrorChecksumMismatch => 'SHA-256 校验失败，已删除损坏文件。';

  @override
  String get updateErrorFileSystem => '写入更新文件失败，请检查目录权限。';

  @override
  String get updateErrorLaunchFailed => '无法启动安装程序或新版应用，请手动打开下载的文件。';

  @override
  String get updateErrorBusyTasks => '请等待当前进行中的任务完成或取消后再安装或重启。';

  @override
  String get navSpectrogram => '频谱分析';

  @override
  String get spectrogramEmptyTitle => '拖入或添加音频文件开始查看';

  @override
  String get spectrogramEmptySubtitle => '导入时仅列出清单，点击单曲后才开始生成频谱图';

  @override
  String get spectrogramDropOverlay => '松开以添加音频文件或文件夹';

  @override
  String get spectrogramDropNoValidFiles => '未在拖入内容中找到受支持的音频文件';

  @override
  String spectrogramDropAdded(int count) {
    return '已添加 $count 个音频文件';
  }

  @override
  String get spectrogramCached => '已缓存';

  @override
  String spectrogramTrackCount(int count) {
    return '共 $count 首';
  }

  @override
  String spectrogramCachedCount(int count) {
    return '已缓存 $count 首';
  }

  @override
  String get spectrogramBackToList => '返回列表 (Esc)';

  @override
  String get spectrogramPreviousTrack => '上一首 (←)';

  @override
  String get spectrogramNextTrack => '下一首 (→)';

  @override
  String get spectrogramRegenerate => '重新生成';

  @override
  String get spectrogramExportPng => '导出 PNG';

  @override
  String get spectrogramExportSuccess => '频谱图已保存为 PNG';

  @override
  String get spectrogramExportFailed => '导出频谱图失败';

  @override
  String get spectrogramPalette => '配色方案';

  @override
  String get spectrogramPaletteFire => '火焰';

  @override
  String get spectrogramPaletteMagma => '岩浆';

  @override
  String get spectrogramPaletteViridis => '翠紫';

  @override
  String get spectrogramPaletteRainbow => '彩虹';

  @override
  String get spectrogramPaletteIntensity => '经典强度';

  @override
  String get spectrogramFrequencyRange => '频率范围';

  @override
  String get spectrogramRangeFull => '完整 (Nyquist)';

  @override
  String get spectrogramRange24k => '0–24 kHz';

  @override
  String get spectrogramRange20k => '0–20 kHz';

  @override
  String get spectrogramRange16k => '0–16 kHz';

  @override
  String get spectrogramZoomIn => '放大 (+)';

  @override
  String get spectrogramZoomOut => '缩小 (-)';

  @override
  String get spectrogramZoomReset => '重置缩放 (0)';

  @override
  String get spectrogramGenerating => '正在生成频谱图...';

  @override
  String get spectrogramErrorNoAudioStream => '未在该文件中检测到有效音频流。';

  @override
  String get spectrogramErrorInvalidOutput => '无法解析生成的频谱图图像。';

  @override
  String get spectrogramRetry => '重试';

  @override
  String get spectrogramChannelMono => '单声道';

  @override
  String get spectrogramChannelStereo => '立体声';

  @override
  String spectrogramChannelCount(int count) {
    return '$count 声道';
  }
}
