import 'dart:async';
import 'dart:io';
import 'package:open_filex/open_filex.dart';
import '../../core/errors.dart';

/// Downloads a new version inside the app (with progress) and then opens Android's own installer.
/// Android always asks the person to confirm the install; no app can skip that.
class AppInstaller {
  /// A direct link to an .apk file, as opposed to a page (like a Play Store listing).
  static bool isApkLink(String url) => Uri.tryParse(url)?.path.toLowerCase().endsWith('.apk') ?? false;

  static bool canInstallInApp(String url) => Platform.isAndroid && isApkLink(url);

  /// [onProgress] gets 0..1, or null when the size is not known.
  static Future<void> downloadAndInstall(String url, {required void Function(double? progress) onProgress}) async {
    final file = File('${Directory.systemTemp.path}/campusstay-update.apk');
    if (await file.exists()) await file.delete();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw AppException(AppErrorKind.server, detail: 'The download server answered ${response.statusCode}.');
      }
      final total = response.contentLength; // -1 when unknown
      var got = 0;
      final sink = file.openWrite();
      try {
        // Each piece must arrive within 30 seconds, so a dead connection ends in a clear timeout.
        await for (final chunk in response.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          got += chunk.length;
          onProgress(total > 0 ? got / total : null);
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && got != total) {
        throw const AppException(AppErrorKind.invalid, detail: 'The download stopped before it finished. Check your connection and try again.');
      }
      // A real app package is a zip file, which always starts with "PK". An error page does not.
      final head = await file.openRead(0, 2).fold<List<int>>([], (a, b) => a..addAll(b));
      if (got < 1000000 || head.length < 2 || head[0] != 0x50 || head[1] != 0x4B) {
        throw const AppException(AppErrorKind.invalid, detail: 'What was downloaded is not an app. Try again, or use "Open in browser".');
      }
    } finally {
      client.close(force: true);
    }
    onProgress(1);
    final r = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
    switch (r.type) {
      case ResultType.done:
        return;
      case ResultType.permissionDenied:
        throw const AppException(AppErrorKind.invalid, detail: 'Allow CampusStay to install apps in your phone settings, then tap Update again.');
      default:
        throw AppException(AppErrorKind.invalid, detail: 'Android could not open the installer (${r.message}). Try "Open in browser".');
    }
  }
}
