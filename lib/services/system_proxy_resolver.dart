import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../constants.dart';

/// Parsed HTTP(S) proxy configuration used by [SystemProxyResolver].
@immutable
class SystemProxyConfig {
  const SystemProxyConfig({
    required this.enabled,
    this.defaultProxy,
    this.schemeProxies = const {},
    this.bypassLocal = false,
    this.bypassHosts = const {},
    this.bypassWildcards = const [],
  });

  static const SystemProxyConfig direct = SystemProxyConfig(enabled: false);

  final bool enabled;
  final String? defaultProxy;
  final Map<String, String> schemeProxies;
  final bool bypassLocal;
  final Set<String> bypassHosts;
  final List<RegExp> bypassWildcards;

  /// Resolves the `HttpClient.findProxy` directive for [uri].
  ///
  /// Explicit proxy environment variables supported by
  /// [HttpClient.findProxyFromEnvironment] (`HTTPS_PROXY`, `HTTP_PROXY`,
  /// case-insensitive) always take precedence over the Windows registry
  /// snapshot.
  String findProxy(Uri uri, {Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    if (_hasExplicitProxyEnv(env)) {
      return HttpClient.findProxyFromEnvironment(uri, environment: env);
    }
    if (!enabled) return 'DIRECT';
    final host = uri.host;
    if (host.isEmpty || _isBypassed(host)) return 'DIRECT';
    final endpoint = schemeProxies[uri.scheme.toLowerCase()] ?? defaultProxy;
    if (endpoint == null) return 'DIRECT';
    return 'PROXY $endpoint';
  }

  bool _isBypassed(String host) {
    final lowerHost = host.toLowerCase();
    if (bypassLocal && !lowerHost.contains('.')) return true;
    if (bypassHosts.contains(lowerHost)) return true;
    for (final regex in bypassWildcards) {
      if (regex.hasMatch(lowerHost)) return true;
    }
    return false;
  }

  static bool _hasExplicitProxyEnv(Map<String, String> env) {
    for (final key in const [
      'https_proxy',
      'HTTPS_PROXY',
      'http_proxy',
      'HTTP_PROXY',
    ]) {
      final value = env[key];
      if (value != null && value.trim().isNotEmpty) return true;
    }
    return false;
  }

  static final RegExp _regLinePattern = RegExp(
    r'^\s*(\S+)\s+REG_[A-Z_]+\s+(.*)$',
  );
  static final RegExp _schemePrefixPattern = RegExp(
    r'^https?://',
    caseSensitive: false,
  );
  static final RegExp _controlOrUnsafeChars = RegExp(r'[\s;\x00-\x1f\x7f/]');

  /// Parses `reg query "HKCU\...\Internet Settings"` output.
  static SystemProxyConfig parseWindowsRegQuery(String output) {
    var enabled = false;
    String? rawServer;
    String? rawOverride;

    for (final line in output.split(RegExp(r'\r?\n'))) {
      final match = _regLinePattern.firstMatch(line);
      if (match == null) continue;
      final name = match.group(1)!.toLowerCase();
      final value = match.group(2)!.trim();
      switch (name) {
        case 'proxyenable':
          final parsed = value.toLowerCase().startsWith('0x')
              ? int.tryParse(value.substring(2), radix: 16)
              : int.tryParse(value);
          enabled = parsed == 1;
        case 'proxyserver':
          rawServer = value;
        case 'proxyoverride':
          rawOverride = value;
      }
    }

    if (!enabled || rawServer == null || rawServer.isEmpty) {
      return direct;
    }

    String? defaultProxy;
    final schemeProxies = <String, String>{};
    if (rawServer.contains('=')) {
      for (final entry in rawServer.split(';')) {
        final eq = entry.indexOf('=');
        if (eq <= 0) continue;
        final scheme = entry.substring(0, eq).trim().toLowerCase();
        if (scheme != 'http' && scheme != 'https') continue;
        final endpoint = _normalizeEndpoint(entry.substring(eq + 1));
        if (endpoint != null) {
          schemeProxies[scheme] = endpoint;
        }
      }
    } else {
      defaultProxy = _normalizeEndpoint(rawServer);
    }

    if (defaultProxy == null && schemeProxies.isEmpty) {
      return direct;
    }

    var bypassLocal = false;
    final bypassHosts = <String>{};
    final bypassWildcards = <RegExp>[];
    if (rawOverride != null) {
      for (final raw in rawOverride.split(';')) {
        final pattern = raw.trim().toLowerCase();
        if (pattern.isEmpty) continue;
        if (pattern == '<local>') {
          bypassLocal = true;
        } else if (!pattern.contains('*')) {
          bypassHosts.add(pattern);
        } else {
          bypassWildcards.add(
            RegExp(
              '^${pattern.split('*').map(RegExp.escape).join('.*')}\$',
              caseSensitive: false,
            ),
          );
        }
      }
    }

    return SystemProxyConfig(
      enabled: true,
      defaultProxy: defaultProxy,
      schemeProxies: Map.unmodifiable(schemeProxies),
      bypassLocal: bypassLocal,
      bypassHosts: Set.unmodifiable(bypassHosts),
      bypassWildcards: List.unmodifiable(bypassWildcards),
    );
  }

  static String? _normalizeEndpoint(String raw) {
    final cleaned = raw.trim().replaceFirst(_schemePrefixPattern, '');
    if (cleaned.isEmpty || _controlOrUnsafeChars.hasMatch(cleaned)) {
      return null;
    }
    final colon = cleaned.lastIndexOf(':');
    if (colon <= 0 || colon == cleaned.length - 1) return null;
    final host = cleaned.substring(0, colon);
    final port = int.tryParse(cleaned.substring(colon + 1));
    if (host.isEmpty || port == null || port < 1 || port > 65535) {
      return null;
    }
    if (host.startsWith('[') != host.endsWith(']')) return null;
    return '$host:$port';
  }
}

/// Resolves proxy settings dynamically for `dart:io` HTTP requests.
///
/// On Windows, refreshes `ProxyEnable` / `ProxyServer` / `ProxyOverride` from
/// the current user's Internet Settings registry key via `reg.exe` so toggling
/// system proxy or TUN mode takes effect without restarting the app.
class SystemProxyResolver {
  SystemProxyResolver({
    @visibleForTesting bool? isWindows,
    @visibleForTesting
    Future<ProcessResult> Function(String executable, List<String> arguments)?
    runProcess,
    @visibleForTesting Map<String, String>? environment,
    @visibleForTesting Duration? queryTimeout,
  }) : _isWindows = isWindows,
       _runProcess = runProcess,
       _environment = environment,
       _queryTimeout = queryTimeout ?? AppConstants.windowsProxyQueryTimeout;

  final bool? _isWindows;
  final Future<ProcessResult> Function(
    String executable,
    List<String> arguments,
  )?
  _runProcess;
  final Map<String, String>? _environment;
  final Duration _queryTimeout;

  SystemProxyConfig _current = SystemProxyConfig.direct;

  SystemProxyConfig get current => _current;

  /// Refreshes the cached proxy snapshot from the OS.
  Future<void> refresh() async {
    final windows = _isWindows ?? Platform.isWindows;
    if (!windows) {
      _current = SystemProxyConfig.direct;
      return;
    }
    try {
      final exec = _runProcess ?? Process.run;
      final result = await exec('reg', const [
        'query',
        AppConstants.windowsInternetSettingsRegKey,
      ]).timeout(_queryTimeout);
      if (result.exitCode != 0) {
        _current = SystemProxyConfig.direct;
        return;
      }
      _current = SystemProxyConfig.parseWindowsRegQuery(
        result.stdout.toString(),
      );
    } on Object {
      _current = SystemProxyConfig.direct;
    }
  }

  /// Returns the `HttpClient.findProxy` directive using the latest snapshot.
  String findProxy(Uri uri) =>
      _current.findProxy(uri, environment: _environment);

  /// Creates an [IOClient] whose `HttpClient.findProxy` reads this resolver.
  http.Client createHttpClient() {
    final ioClient = HttpClient()..findProxy = findProxy;
    return IOClient(ioClient);
  }
}
