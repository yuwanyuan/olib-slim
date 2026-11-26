import 'package:flutter_test/flutter_test.dart';
import 'package:olib_mobile/services/update_service.dart';

void main() {
  group('UpdateService.compareVersions', () {
    test('equal versions', () {
      expect(UpdateService.compareVersions('1.7.1', '1.7.1'), 0);
    });

    test('newer patch wins', () {
      expect(UpdateService.compareVersions('1.7.1', '1.7.0'), greaterThan(0));
      expect(UpdateService.compareVersions('1.7.0', '1.7.1'), lessThan(0));
    });

    test('minor beats patch numerically (1.10 > 1.9)', () {
      expect(UpdateService.compareVersions('1.10.0', '1.9.9'), greaterThan(0));
    });

    test('major wins', () {
      expect(UpdateService.compareVersions('2.0.0', '1.99.99'), greaterThan(0));
    });

    test('build metadata and pre-release suffix are ignored', () {
      expect(UpdateService.compareVersions('1.7.1+10701', '1.7.1'), 0);
      expect(UpdateService.compareVersions('1.7.1-slim', '1.7.1'), 0);
    });

    test('missing segments default to zero', () {
      expect(UpdateService.compareVersions('1.7', '1.7.0'), 0);
      expect(UpdateService.compareVersions('1.8', '1.7.9'), greaterThan(0));
    });
  });

  group('UpdateService.apkLinks', () {
    Map<String, dynamic> apk(String name) => {
      'name': name,
      'browser_download_url': 'https://example.com/$name',
    };

    test('keeps only APKs and orders arm64 first', () {
      final links = UpdateService.apkLinks([
        apk('olib-slim-v1.7.1-x86_64.apk'),
        apk('sha256sums.txt'),
        apk('olib-slim-v1.7.1-armeabi-v7a.apk'),
        apk('olib-slim-v1.7.1-arm64-v8a.apk'),
      ]);

      expect(links.map((l) => l.url), [
        'https://example.com/olib-slim-v1.7.1-arm64-v8a.apk',
        'https://example.com/olib-slim-v1.7.1-armeabi-v7a.apk',
        'https://example.com/olib-slim-v1.7.1-x86_64.apk',
      ]);
      expect(links.first.name, contains('arm64'));
    });

    test('tolerates malformed payloads', () {
      expect(UpdateService.apkLinks(null), isEmpty);
      expect(UpdateService.apkLinks('not-a-list'), isEmpty);
      expect(UpdateService.apkLinks([1, 'x', {'name': 5}]), isEmpty);
    });

    test('falls back to a generic APK label for unknown names', () {
      final links = UpdateService.apkLinks([apk('release.apk')]);
      expect(links.single.name, 'APK');
    });
  });
}