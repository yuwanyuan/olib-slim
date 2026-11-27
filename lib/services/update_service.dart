import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'hive_service.dart';
import 'update/update_models.dart';

export 'update/update_models.dart' show UpdateLink;

/// Update checker for **this fork's** GitHub Releases.
///
/// 数据源:`GET https://api.github.com/repos/yuwanyuan/olib-mobile/releases/latest`
/// - `tag_name` → 最新版本(去掉前缀 `v`)
/// - `body`     → 更新说明
/// - `assets[]` → 按 ABI 拆分的 APK 直链(arm64 / armeabi-v7a / x86_64)
///
/// 与上游 MindSet 清单解耦:不再上报当前版本给第三方服务,也没有“强制更新”
/// 概念(forceUpdate 恒为 false)。请求 24h 一次,结果按版本号缓存进 Hive。
class UpdateService {
  static const String _owner = 'yuwanyuan';
  static const String _repo = 'olib-mobile';

  /// Fork 的 Release 清单:版本、说明、APK 直链都来自这里。
  static const String _latestReleaseApi =
      'https://api.github.com/repos/$_owner/$_repo/releases/latest';

  /// GitHub Releases 页:兜底下载入口
  static const String _releasesPage =
      'https://github.com/$_owner/$_repo/releases/latest';

  static const String _lastCheckKey = 'last_update_check';
  static const String _dismissedVersionKey = 'dismissed_version';
  static const String _cachedReleaseKey = 'update_cached_github_release';
  static const String _cachedForVersionKey = 'update_cached_for_version';

  /// Check interval: once per day
  static const Duration _checkInterval = Duration(hours: 24);
  static const Duration _timeout = Duration(seconds: 10);

  /// Remote version info
  static String? latestVersion;
  static String? currentVersion;

  /// Fork 没有独立官网,下载入口是 Release 页 + APK 直链
  static String? downloadUrl;
  static String? releaseUrl = _releasesPage;
  static Map<String, String>? changelog;
  static List<UpdateLink> links = const [];
  static bool forceUpdate = false;
  static bool hasUpdate = false;

  /// Flag to indicate app is blocked due to force update (always false here).
  static bool isBlocked = false;

  /// 上一次检查是否没能拿到远端数据(网络不通、非 200、响应格式异常)。
  /// 手动检查靠它区分「确实已是最新」和「根本没查到」——否则断网时
  /// 会误报“当前版本已是最新版本”。
  static bool lastCheckFailed = false;

  /// Check for updates (non-blocking, silent on errors)
  static Future<bool> checkForUpdate({bool force = false}) async {
    try {
      currentVersion ??= (await PackageInfo.fromPlatform()).version;

      if (!force && !_shouldCheck()) {
        debugPrint(
          'UpdateService: Skipping request (checked recently), using cache',
        );
        lastCheckFailed = false;
        return _applyCached();
      }

      final current = currentVersion!;
      final response = await http
          .get(
            Uri.parse(_latestReleaseApi),
            headers: {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'Olib-Slim',
            },
          )
          .timeout(_timeout);

      if (response.statusCode != 200) {
        debugPrint('UpdateService: HTTP ${response.statusCode}');
        lastCheckFailed = true;
        return _applyCached();
      }

      final release = json.decode(utf8.decode(response.bodyBytes));
      if (release is! Map<String, dynamic>) {
        debugPrint('UpdateService: unexpected release payload');
        lastCheckFailed = true;
        return _applyCached();
      }

      final box = HiveService.settingsBox;
      await box.put(_cachedReleaseKey, json.encode(release));
      await box.put(_cachedForVersionKey, current);
      await box.put(_lastCheckKey, DateTime.now().millisecondsSinceEpoch);

      lastCheckFailed = false;
      return _apply(release);
    } catch (e) {
      debugPrint('UpdateService: Error checking for update: $e');
      lastCheckFailed = true;
      return _applyCached();
    }
  }

  /// 缓存只在版本号未变时有效
  static bool _applyCached() {
    final box = HiveService.settingsBox;
    final raw = box.get(_cachedReleaseKey) as String?;
    if (raw == null ||
        currentVersion == null ||
        box.get(_cachedForVersionKey) != currentVersion) {
      return false;
    }
    try {
      final release = json.decode(raw);
      if (release is! Map<String, dynamic>) return false;
      return _apply(release);
    } on FormatException catch (e) {
      debugPrint('UpdateService: bad update cache: $e');
      return false;
    }
  }

  static bool _apply(Map<String, dynamic> release) {
    final current = currentVersion!;
    final tag = (release['tag_name'] as String?)?.trim() ?? '';
    final latest = tag.replaceFirst(RegExp(r'^[vV]'), '');

    latestVersion = latest.isEmpty ? current : latest;
    final body = (release['body'] as String?)?.trim() ?? '';
    final htmlUrl = (release['html_url'] as String?)?.trim();
    releaseUrl = htmlUrl != null && htmlUrl.startsWith('http')
        ? htmlUrl
        : _releasesPage;
    downloadUrl = null; // fork 只有 GitHub 渠道
    changelog = {'zh': body, 'en': body};
    links = apkLinks(release['assets']);
    hasUpdate = latest.isNotEmpty && compareVersions(latest, current) > 0;
    forceUpdate = false;
    isBlocked = false;

    debugPrint(
      'UpdateService: Current=$current, Latest=$latestVersion, '
      'HasUpdate=$hasUpdate, Links=${links.length}',
    );
    return hasUpdate;
  }

  /// 只取 APK;arm64 优先(绝大多数手机),其次 armeabi-v7a、x86_64
  static List<UpdateLink> apkLinks(Object? assets) {
    if (assets is! List) return const [];
    final picked = <(int, UpdateLink)>[];
    for (final asset in assets) {
      if (asset is! Map) continue;
      final name = asset['name'];
      final url = asset['browser_download_url'];
      if (name is! String || url is! String) continue;
      if (!name.endsWith('.apk') || !url.startsWith('http')) continue;
      late final int rank;
      late final String label;
      if (name.contains('arm64')) {
        rank = 0;
        label = 'APK · arm64-v8a';
      } else if (name.contains('armeabi')) {
        rank = 1;
        label = 'APK · armeabi-v7a';
      } else if (name.contains('x86_64')) {
        rank = 2;
        label = 'APK · x86_64';
      } else {
        rank = 3;
        label = 'APK';
      }
      picked.add((rank, UpdateLink(label, url)));
    }
    picked.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final p in picked) p.$2];
  }

  /// 语义化版本比较(忽略 build 号与预发布后缀),a > b 返回 1
  static int compareVersions(String a, String b) {
    List<int> parse(String v) {
      final core = v.split('+').first.split('-').first;
      return core
          .split('.')
          .map((p) => int.tryParse(p.trim()) ?? 0)
          .toList();
    }

    final pa = parse(a);
    final pb = parse(b);
    for (var i = 0; i < 3; i++) {
      final x = i < pa.length ? pa[i] : 0;
      final y = i < pb.length ? pb[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    return 0;
  }

  /// Check if we should perform update check
  static bool _shouldCheck() {
    final lastCheck = HiveService.settingsBox.get(_lastCheckKey);
    if (lastCheck == null) return true;

    final lastCheckTime = DateTime.fromMillisecondsSinceEpoch(lastCheck as int);
    return DateTime.now().difference(lastCheckTime) > _checkInterval;
  }

  /// Check if user has dismissed this version
  static bool isVersionDismissed() {
    final dismissed = HiveService.settingsBox.get(_dismissedVersionKey);
    return dismissed == latestVersion;
  }

  /// Dismiss the current update notification
  static Future<void> dismissUpdate() async {
    if (latestVersion != null) {
      await HiveService.settingsBox.put(_dismissedVersionKey, latestVersion);
    }
  }

  /// Get changelog text for current locale
  static String getChangelog(String locale) {
    if (changelog == null) return '';
    return changelog![locale] ?? changelog!['en'] ?? '';
  }
}
