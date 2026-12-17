import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/config.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/logo.dart';
import '../../data/app_status.dart';
import 'app_installer.dart';

/// Sits over the whole app. Before anyone gets in, it asks Supabase whether this build must update,
/// may update, or whether there is an announcement (or an emergency pause). It asks again when the app
/// comes back after a while. If Supabase cannot be reached it lets people in, unless it already knows
/// this build is below the minimum.
class AppStatusGate extends StatefulWidget {
  final Widget child;
  const AppStatusGate({super.key, required this.child});
  @override
  State<AppStatusGate> createState() => _AppStatusGateState();
}

class _AppStatusGateState extends State<AppStatusGate> with WidgetsBindingObserver {
  AppStatus _s = const AppStatus();
  bool _first = !AppConfig.devMode; // the first check has not finished yet
  bool _checking = false;
  final DateTime _startedAt = DateTime.now();
  DateTime? _last;
  int _dismissedMsg = -1;
  bool _hideMsgThisSession = false;
  DateTime? _laterUntil;
  String? _linkError;
  bool _downloading = false;
  double? _progress;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && (_last == null || DateTime.now().difference(_last!) > const Duration(minutes: 15))) _check();
  }

  Future<void> _start() async {
    _dismissedMsg = await AppStatusService.dismissedMessageId();
    _laterUntil = await AppStatusService.updateLaterUntil();
    await _check();
  }

  Future<void> _check() async {
    if (AppConfig.devMode) {
      if (mounted) setState(() => _first = false);
      return;
    }
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final s = await AppStatusService.fetch();
      if (mounted) setState(() => _s = s);
    } catch (e) {
      // Fail open (people can still use the app) but never silently: the real cause is logged.
      debugPrint('app status check failed: ${classify(e)}');
      final known = await AppStatusService.offlineVerdict();
      if (mounted && known != null) setState(() => _s = known);
    } finally {
      if (_first) {
        // Keep the launch screen up for about a second so people can see it, even when the check is instant.
        final left = 1200 - DateTime.now().difference(_startedAt).inMilliseconds;
        if (left > 0) await Future<void>.delayed(Duration(milliseconds: left));
      }
      if (mounted) {
        setState(() {
          _checking = false;
          _first = false;
          _last = DateTime.now();
        });
      }
    }
  }

  /// Downloads inside the app, then Android's installer opens by itself. Links that are not a direct
  /// file (a Play Store page, say) open normally. If the in-app download fails, "Open in browser" is offered.
  Future<void> _openUpdate() async {
    final raw = _s.updateUrl;
    if (raw == null || raw.isEmpty || _downloading) return;
    final url = resolveUpdateUrl(raw);
    setState(() => _linkError = null);
    if (!AppInstaller.canInstallInApp(url)) return _openInBrowser();
    setState(() {
      _downloading = true;
      _progress = 0;
    });
    try {
      await AppInstaller.downloadAndInstall(url, onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      });
    } catch (e) {
      if (mounted) setState(() => _linkError = describe(e).message);
    } finally {
      if (mounted) {
        setState(() {
          _downloading = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _openInBrowser() async {
    final raw = _s.updateUrl;
    if (raw == null || raw.isEmpty) return;
    try {
      final ok = await launchUrl(Uri.parse(resolveUpdateUrl(raw)), mode: LaunchMode.externalApplication);
      if (!ok && mounted) setState(() => _linkError = 'No app on this phone could open the update link.');
    } catch (e) {
      if (mounted) setState(() => _linkError = describe(e).message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _s.message;
    Widget? full;
    if (m != null && m.blocking) {
      full = _BlockScreen(icon: Icons.build_circle_outlined, title: m.title.isEmpty ? 'CampusStay is paused' : m.title, body: m.body, onRetry: _check, checking: _checking);
    } else if (_s.update == 'required') {
      full = _BlockScreen(
        icon: Icons.system_update,
        title: 'Please update CampusStay',
        body: 'This version is too old to keep working.${(_s.updateNotes ?? '').isEmpty ? '' : '\n\n${_s.updateNotes}'}',
        primaryLabel: (_s.updateUrl ?? '').isEmpty ? null : 'Update now',
        onPrimary: _openUpdate,
        downloading: _downloading,
        progress: _progress,
        onBrowser: _linkError != null ? _openInBrowser : null,
        note: (_s.updateUrl ?? '').isEmpty ? 'Ask the CampusStay team for the new version.' : null,
        error: _linkError,
        onRetry: _check,
        checking: _checking,
      );
    }
    final showUpdate = full == null && _s.update == 'optional' && (_laterUntil == null || DateTime.now().isAfter(_laterUntil!));
    final showMessage = full == null && m != null && !m.blocking && !_hideMsgThisSession && (m.critical || m.id != _dismissedMsg);
    return Stack(fit: StackFit.expand, children: [
      widget.child,
      if (_first) const _Loading(),
      if (full != null) Positioned.fill(child: full),
      if (showMessage)
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: _MessageCard(
              message: m,
              onDismiss: () {
                setState(() => _hideMsgThisSession = true);
                if (!m.critical) AppStatusService.dismissMessage(m.id);
              },
            ),
          ),
        ),
      if (showUpdate)
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            top: false,
            child: _UpdateCard(
              status: _s,
              error: _linkError,
              downloading: _downloading,
              progress: _progress,
              onBrowser: _linkError != null ? _openInBrowser : null,
              onUpdate: _openUpdate,
              onLater: () {
                AppStatusService.postponeUpdate(const Duration(hours: 24));
                setState(() => _laterUntil = DateTime.now().add(const Duration(hours: 24)));
              },
            ),
          ),
        ),
    ]);
  }
}

class _Loading extends StatelessWidget {
  const _Loading();
  @override
  Widget build(BuildContext context) => Positioned.fill(
        child: Material(
          color: CS.navyDeep,
          child: SafeArea(
            child: Column(children: [
              const Spacer(),
              const LogoMark(size: 72, onDark: true),
              const SizedBox(height: 20),
              const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)),
              const SizedBox(height: 14),
              Text('Getting ready…', style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 14)),
              const Spacer(),
              Text('Powered by Zetra Company', style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12, letterSpacing: 0.4)),
              const SizedBox(height: 20),
            ]),
          ),
        ),
      );
}

class _BlockScreen extends StatelessWidget {
  final IconData icon;
  final String title, body;
  final String? primaryLabel, note, error;
  final VoidCallback? onPrimary;
  final VoidCallback onRetry;
  final bool checking, downloading;
  final double? progress;
  final VoidCallback? onBrowser;
  const _BlockScreen({required this.icon, required this.title, required this.body, this.primaryLabel, this.onPrimary, this.note, this.error, required this.onRetry, required this.checking, this.downloading = false, this.progress, this.onBrowser});

  @override
  Widget build(BuildContext context) => Material(
        color: CS.navyDeep,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(CS.s24),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Center(child: LogoMark(size: 64, onDark: true)),
              const SizedBox(height: 28),
              Icon(icon, size: 44, color: Colors.white70),
              const SizedBox(height: 14),
              Text(title, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              Flexible(child: SingleChildScrollView(child: Text(body, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.45)))),
              if (note != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(note!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70))),
              if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFFB4B4)))),
              const SizedBox(height: 24),
              if (downloading) ...[
                LinearProgressIndicator(value: progress, minHeight: 8, color: CS.blue, backgroundColor: Colors.white24),
                const SizedBox(height: 8),
                Text(progress == null ? 'Downloading…' : (progress! >= 1 ? 'Opening the installer…' : 'Downloading ${(progress! * 100).round()}%'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
              ] else if (primaryLabel != null)
                FilledButton(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54), backgroundColor: CS.blue), onPressed: onPrimary, child: Text(primaryLabel!, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
              if (onBrowser != null && !downloading) TextButton(onPressed: onBrowser, child: const Text('Open in browser instead', style: TextStyle(color: Colors.white))),
              const SizedBox(height: 8),
              TextButton(onPressed: checking ? null : onRetry, child: Text(checking ? 'Checking…' : 'Check again', style: const TextStyle(color: Colors.white))),
            ]),
          ),
        ),
      );
}

class _MessageCard extends StatelessWidget {
  final AppMessage message;
  final VoidCallback onDismiss;
  const _MessageCard({required this.message, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final (bg, fg, icon) = switch (message.level) {
      'critical' => (const Color(0xFFFDECEC), CS.danger, Icons.error_outline),
      'warning' => (const Color(0xFFFFF4E0), CS.warn, Icons.warning_amber_rounded),
      _ => (CS.blueSoft, CS.blue, Icons.info_outline),
    };
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Material(
        elevation: 6,
        color: bg,
        borderRadius: BorderRadius.circular(CS.rMd),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: fg),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (message.title.isNotEmpty) Text(message.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: CS.ink)),
                Text(message.body, style: const TextStyle(fontSize: 14, color: CS.ink)),
              ]),
            ),
            IconButton(tooltip: 'Close', icon: const Icon(Icons.close, size: 20), onPressed: onDismiss),
          ]),
        ),
      ),
    );
  }
}

class _UpdateCard extends StatelessWidget {
  final AppStatus status;
  final String? error;
  final bool downloading;
  final double? progress;
  final VoidCallback? onBrowser;
  final VoidCallback onUpdate, onLater;
  const _UpdateCard({required this.status, required this.error, required this.onUpdate, required this.onLater, this.downloading = false, this.progress, this.onBrowser});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(10),
        child: Material(
          elevation: 8,
          color: CS.bg,
          borderRadius: BorderRadius.circular(CS.rLg),
          child: Padding(
            padding: const EdgeInsets.all(CS.s16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('A new version is ready', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: CS.ink)),
              const SizedBox(height: 4),
              Text(
                [
                  if ((status.updateNotes ?? '').isNotEmpty) status.updateNotes!,
                  if (status.graceUntil != null) 'Please update before ${fmtDate(status.graceUntil!)}. After that this version stops working.',
                ].join('\n').ifEmpty('Update for the latest fixes and features.'),
                style: const TextStyle(color: CS.muted, fontSize: 13.5),
              ),
              if (error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(error!, style: const TextStyle(color: CS.danger, fontSize: 13))),
              const SizedBox(height: 10),
              if (downloading) ...[
                LinearProgressIndicator(value: progress, minHeight: 8),
                const SizedBox(height: 6),
                Text(progress == null ? 'Downloading…' : (progress! >= 1 ? 'Opening the installer…' : 'Downloading ${(progress! * 100).round()}%'), style: const TextStyle(color: CS.muted, fontSize: 13)),
              ] else
              Row(children: [
                if ((status.updateUrl ?? '').isNotEmpty) Expanded(child: FilledButton(onPressed: onUpdate, child: const Text('Update'))),
                if ((status.updateUrl ?? '').isNotEmpty) const SizedBox(width: 10),
                Expanded(child: OutlinedButton(onPressed: onLater, child: const Text('Later'))),
              ]),
              if (onBrowser != null && !downloading) TextButton(onPressed: onBrowser, child: const Text('Open in browser instead')),
            ]),
          ),
        ),
      );
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
