import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../constants.dart';
import 'process_utils.dart';

/// Callback type for starting the system font enumeration subprocess.
typedef SystemFontProcessStarter =
    Future<Process> Function(String executable, List<String> arguments);

/// 枚举当前系统已安装的字体族名称。
///
/// Windows 上通过 PowerShell 调用 `InstalledFontCollection` 获取族名（包含本地化名称，
/// 如「微软雅黑」）；Skia 的 DirectWrite 字体管理器可直接按任一本地化族名解析，
/// 因此无需额外注册字体文件。
class SystemFontService {
  const SystemFontService({
    Duration timeout = AppConstants.systemFontLoadTimeout,
    Duration killGracePeriod = AppConstants.shortProcessKillGracePeriod,
    @visibleForTesting SystemFontProcessStarter? processStarter,
    @visibleForTesting bool? isLinux,
  }) : _timeout = timeout,
       _killGracePeriod = killGracePeriod,
       _processStarter = processStarter,
       _isLinux = isLinux;

  final Duration _timeout;
  final Duration _killGracePeriod;
  final SystemFontProcessStarter? _processStarter;
  final bool? _isLinux;

  static Future<Process> _defaultProcessStarter(
    String executable,
    List<String> arguments,
  ) => Process.start(executable, arguments);

  static const String _enumerateScript =
      r'[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false; '
      r'Add-Type -AssemblyName System.Drawing; '
      r'(New-Object System.Drawing.Text.InstalledFontCollection).Families | '
      r'ForEach-Object { $_.Name }';

  /// 读取系统字体族列表；任何失败均返回空列表（调用方回退到内置字体）。
  Future<List<String>> loadFamilies() async {
    final linux = _isLinux ?? Platform.isLinux;
    if (_processStarter == null && !linux && !Platform.isWindows) {
      return const [];
    }
    try {
      final result = await runProcessWithTimeout(
        linux ? 'fc-list' : 'powershell.exe',
        linux
            ? const [':', 'family']
            : ['-NoProfile', '-NonInteractive', '-Command', _enumerateScript],
        timeout: _timeout,
        killGracePeriod: _killGracePeriod,
        captureStdout: true,
        captureStderr: false,
        startProcess: _processStarter ?? _defaultProcessStarter,
      );
      if (result.exitCode != 0) return const [];
      final stdout = const Utf8Decoder(
        allowMalformed: true,
      ).convert(result.stdoutBytes);
      return parseFamilies(stdout, splitCommas: linux);
    } on Object {
      return const [];
    }
  }

  /// 解析枚举输出：去空白、去 BOM、去竖排字体（`@` 前缀）、大小写不敏感去重并排序。
  ///
  /// [splitCommas] 用于 `fc-list : family`：按未转义逗号拆分别名并反转义 fontconfig 特殊字符。
  static List<String> parseFamilies(String output, {bool splitCommas = false}) {
    final seen = <String>{};
    final families = <String>[];
    for (final line in const LineSplitter().convert(
      output.replaceAll('\uFEFF', ''),
    )) {
      final parts = splitCommas ? _splitAndUnescapeFontconfig(line) : [line];
      for (final part in parts) {
        final name = part.trim();
        if (name.isEmpty || name.startsWith('@')) continue;
        if (seen.add(name.toLowerCase())) families.add(name);
      }
    }
    families.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return List.unmodifiable(families);
  }

  static List<String> _splitAndUnescapeFontconfig(String line) {
    final parts = <String>[];
    final buffer = StringBuffer();
    final units = line.codeUnits;
    for (var i = 0; i < units.length; i++) {
      final unit = units[i];
      if (unit == 0x5C /* \ */ ) {
        if (i + 1 < units.length) {
          buffer.writeCharCode(units[++i]);
        } else {
          buffer.writeCharCode(unit);
        }
      } else if (unit == 0x2C /* , */ ) {
        parts.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.writeCharCode(unit);
      }
    }
    parts.add(buffer.toString());
    return parts;
  }

  /// 按关键字（大小写不敏感）过滤字体族。
  static List<String> filter(List<String> families, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return families;
    return families
        .where((f) => f.toLowerCase().contains(q))
        .toList(growable: false);
  }
}
