import 'package:flutter_test/flutter_test.dart';
import 'package:campusstay/data/app_status.dart';
import 'package:campusstay/features/status/app_installer.dart';

void main() {
  test('only a direct .apk link is downloaded inside the app; pages open normally', () {
    expect(AppInstaller.isApkLink('https://github.com/x/y/releases/latest/download/campusstay-arm64.apk'), true);
    expect(AppInstaller.isApkLink('https://example.com/app.APK?x=1'), true);
    expect(AppInstaller.isApkLink('https://play.google.com/store/apps/details?id=com.campusstay.campusstay'), false);
    expect(AppInstaller.isApkLink('not a link'), false);
  });

  test('the update link picks the right file for the phone', () {
    final url = resolveUpdateUrl(kGithubReleaseLink);
    expect(url.contains('{abi}'), false);
    expect(url.endsWith('campusstay-arm64.apk') || url.endsWith('campusstay-arm32.apk'), true);
    expect(resolveUpdateUrl('https://example.com/app.apk'), 'https://example.com/app.apk');
  });

  test('status from Supabase is read correctly', () {
    final s = AppStatus.fromJson({
      'update': 'required',
      'min_build': 30,
      'latest_build': 35,
      'grace_until': '2026-12-01T22:59:00+00:00',
      'update_url': 'https://example.com/app',
      'update_notes': 'Fixes',
      'message': {'id': 4, 'title': 'Maintenance', 'body': 'Back at 6pm', 'level': 'critical', 'blocking': true},
    });
    expect(s.update, 'required');
    expect(s.minBuild, 30);
    expect(s.graceUntil, isNotNull);
    expect(s.message!.blocking, true);
    expect(s.message!.critical, true);
    expect(s.message!.id, 4);
  });

  test('no message and no update is a normal start', () {
    final s = AppStatus.fromJson({'update': 'none', 'min_build': 0, 'latest_build': 0, 'message': null});
    expect(s.update, 'none');
    expect(s.message, isNull);
  });

  test('a local build with no number is never told to update, but still sees messages', () {
    final s = AppStatus.fromJson({
      'update': 'required',
      'min_build': 30,
      'message': {'id': 1, 'title': '', 'body': 'Hello', 'level': 'info', 'blocking': false},
    }).withoutUpdate();
    expect(s.update, 'none');
    expect(s.message!.body, 'Hello');
  });
}
