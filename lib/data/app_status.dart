import 'dart:ffi' show Abi;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/config.dart';
import '../core/errors.dart';

/// The update link can contain {abi}; each phone swaps in arm64 or arm32 so it gets the right file.
String resolveUpdateUrl(String url) {
  final abi = Abi.current();
  return url.replaceAll('{abi}', abi == Abi.androidArm ? 'arm32' : 'arm64');
}

/// The public release link for this project. {abi} is filled in on each phone.
const kGithubReleaseLink = 'https://github.com/zetrasystemsq8-beep/campusstay/releases/latest/download/campusstay-{abi}.apk';

class AppMessage {
  final int id;
  final String title, body, level; // level: info | warning | critical
  final bool blocking;
  const AppMessage(this.id, this.title, this.body, this.level, this.blocking);
  bool get critical => level == 'critical';
}

/// What Supabase says about this build: do we have to update, may we update, is there an announcement.
class AppStatus {
  final String update; // none | optional | required
  final int minBuild, latestBuild;
  final DateTime? graceUntil;
  final String? updateUrl, updateNotes;
  final AppMessage? message;
  const AppStatus({this.update = 'none', this.minBuild = 0, this.latestBuild = 0, this.graceUntil, this.updateUrl, this.updateNotes, this.message});

  factory AppStatus.fromJson(Map<String, dynamic> j) {
    final m = j['message'];
    return AppStatus(
      update: (j['update'] ?? 'none') as String,
      minBuild: (j['min_build'] as num?)?.toInt() ?? 0,
      latestBuild: (j['latest_build'] as num?)?.toInt() ?? 0,
      graceUntil: j['grace_until'] == null ? null : DateTime.tryParse(j['grace_until'] as String)?.toLocal(),
      updateUrl: j['update_url'] as String?,
      updateNotes: j['update_notes'] as String?,
      message: m is Map
          ? AppMessage((m['id'] as num).toInt(), (m['title'] ?? '') as String, (m['body'] ?? '') as String, (m['level'] ?? 'info') as String, (m['blocking'] ?? false) as bool)
          : null,
    );
  }

  /// A local build with no number cannot be told to update, but can still read announcements.
  AppStatus withoutUpdate() => AppStatus(minBuild: minBuild, latestBuild: latestBuild, message: message);
}

class AppStatusService {
  static const _kMin = 'cs_status_min_build';
  static const _kUrl = 'cs_status_update_url';
  static const _kMsg = 'cs_status_dismissed_msg';
  static const _kLater = 'cs_status_update_later';

  /// Asks Supabase. Throws a typed error if it cannot, and the caller decides what to do about that.
  static Future<AppStatus> fetch() => Net.run(() async {
        final r = await Supabase.instance.client.rpc('cs_app_status', params: {'p_build': AppConfig.buildNumber}) as Map;
        var s = AppStatus.fromJson(Map<String, dynamic>.from(r));
        await _remember(s);
        if (AppConfig.buildNumber == 0) s = s.withoutUpdate();
        return s;
      }, timeout: const Duration(seconds: 8));

  static Future<void> _remember(AppStatus s) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt(_kMin, s.minBuild);
      if (s.updateUrl != null) {
        await p.setString(_kUrl, s.updateUrl!);
      } else {
        await p.remove(_kUrl);
      }
    } catch (e) {
      debugPrint('could not remember app status: $e');
    }
  }

  /// When Supabase cannot be reached: if we already know this build is below the minimum, stay blocked.
  /// The minimum only ever goes up, so what we saw last time is still true.
  static Future<AppStatus?> offlineVerdict() async {
    if (AppConfig.buildNumber == 0) return null;
    try {
      final p = await SharedPreferences.getInstance();
      final min = p.getInt(_kMin) ?? 0;
      if (AppConfig.buildNumber < min) return AppStatus(update: 'required', minBuild: min, updateUrl: p.getString(_kUrl));
    } catch (e) {
      debugPrint('could not read saved app status: $e');
    }
    return null;
  }

  static Future<int> dismissedMessageId() async {
    try {
      return (await SharedPreferences.getInstance()).getInt(_kMsg) ?? -1;
    } catch (_) {
      return -1;
    }
  }

  static Future<void> dismissMessage(int id) async {
    try {
      await (await SharedPreferences.getInstance()).setInt(_kMsg, id);
    } catch (e) {
      debugPrint('could not save dismissed message: $e');
    }
  }

  static Future<DateTime?> updateLaterUntil() async {
    try {
      final ms = (await SharedPreferences.getInstance()).getInt(_kLater);
      return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    } catch (_) {
      return null;
    }
  }

  static Future<void> postponeUpdate(Duration d) async {
    try {
      await (await SharedPreferences.getInstance()).setInt(_kLater, DateTime.now().add(d).millisecondsSinceEpoch);
    } catch (e) {
      debugPrint('could not save update reminder: $e');
    }
  }
}
