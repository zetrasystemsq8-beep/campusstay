import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/config.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/error_views.dart';
import '../../core/widgets/state_views.dart';
import '../../data/app_status.dart';
import '../../data/repository.dart';

/// Updates and announcements. Changes apply to every phone the next time it opens the app (or comes back
/// after 15 minutes away). Everything here can also be done with SQL in Supabase in an emergency.
class AppControlScreen extends StatefulWidget {
  const AppControlScreen({super.key});
  @override
  State<AppControlScreen> createState() => _AppControlScreenState();
}

class _AppControlScreenState extends State<AppControlScreen> {
  late Future<Map<String, dynamic>> _f = _load();
  final _min = TextEditingController();
  final _latest = TextEditingController();
  final _url = TextEditingController();
  final _notes = TextEditingController();
  final _title = TextEditingController();
  final _body = TextEditingController();
  DateTime? _grace, _until;
  String _level = 'info';
  bool _blocking = false, _busy = false;

  Future<Map<String, dynamic>> _load() async {
    final c = await Services.admin.appConfig();
    _min.text = '${c['min_build'] ?? 0}';
    _latest.text = '${c['latest_build'] ?? 0}';
    _url.text = (c['update_url'] ?? '') as String;
    _notes.text = (c['update_notes'] ?? '') as String;
    _title.text = (c['message_title'] ?? '') as String;
    _body.text = (c['message_body'] ?? '') as String;
    _level = (c['message_level'] ?? 'info') as String;
    _blocking = (c['message_blocking'] ?? false) as bool;
    _grace = c['grace_until'] == null ? null : DateTime.tryParse(c['grace_until'] as String)?.toLocal();
    _until = c['message_until'] == null ? null : DateTime.tryParse(c['message_until'] as String)?.toLocal();
    return c;
  }

  void _reload() => setState(() => _f = _load());

  @override
  void dispose() {
    for (final c in [_min, _latest, _url, _notes, _title, _body]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<bool> _confirm(String title, String body, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(yes)),
          ],
        ),
      ) ??
      false;

  Future<void> _save(Map<String, dynamic> changes, String done) async {
    setState(() => _busy = true);
    try {
      await Services.admin.setAppConfig(changes);
      if (mounted) showMessage(context, done);
      _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveUpdates() async {
    final min = int.tryParse(_min.text.trim()), latest = int.tryParse(_latest.text.trim());
    if (min == null || latest == null || min < 0 || latest < 0) {
      showError(context, const AppException(AppErrorKind.invalid, detail: 'Build numbers must be whole numbers, 0 or more.'));
      return;
    }
    final url = _url.text.trim();
    if (url.isNotEmpty && !url.startsWith('https://')) {
      showError(context, const AppException(AppErrorKind.invalid, detail: 'The update link must start with https://'));
      return;
    }
    if (min > AppConfig.buildNumber && AppConfig.buildNumber > 0) {
      final ok = await _confirm('This locks you out too', 'You are on build ${AppConfig.buildNumber}. Setting the minimum to $min blocks this phone as well, and every phone on an older build, until it updates.', 'Do it anyway');
      if (!ok) return;
    }
    if (min > 0 && url.isEmpty) {
      final ok = await _confirm('No update link', 'Blocked people will see no Update button. Continue without a link?', 'Continue');
      if (!ok) return;
    }
    await _save({
      'min_build': min,
      'latest_build': latest,
      'grace_until': _grace == null ? '' : DateTime(_grace!.year, _grace!.month, _grace!.day, 23, 59).toUtc().toIso8601String(),
      'update_url': url,
      'update_notes': _notes.text.trim(),
    }, 'Saved. Phones pick it up next time they open the app.');
  }

  Future<void> _publishMessage() async {
    if (_body.text.trim().isEmpty) {
      showError(context, const AppException(AppErrorKind.invalid, detail: 'Write the message first.'));
      return;
    }
    if (_blocking) {
      final ok = await _confirm('Pause the whole app?', 'Nobody can get into CampusStay, including you, until you clear this message here or in Supabase.', 'Pause the app');
      if (!ok) return;
    }
    await _save({
      'message_title': _title.text.trim(),
      'message_body': _body.text.trim(),
      'message_level': _level,
      'message_blocking': _blocking,
      'message_until': _until == null ? '' : DateTime(_until!.year, _until!.month, _until!.day, 23, 59).toUtc().toIso8601String(),
    }, 'Message published.');
  }

  Future<void> _clearMessage() async {
    _title.clear();
    _body.clear();
    setState(() {
      _blocking = false;
      _until = null;
    });
    await _save({'message_title': '', 'message_body': '', 'message_blocking': false, 'message_until': ''}, 'Message cleared.');
  }

  Future<DateTime?> _pickDate(DateTime? initial) => showDatePicker(context: context, initialDate: initial ?? DateTime.now().add(const Duration(days: 7)), firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)));

  static const _templates = [
    ('Maintenance', 'info', false, 'Short break', 'CampusStay will be unavailable for a short time tonight while we improve it. Thank you for your patience.'),
    ('App paused', 'critical', true, 'CampusStay is paused', 'We are fixing a problem. Please try again in a little while.'),
    ('Scam alert', 'critical', false, 'Scam alert', 'CampusStay never asks you to pay to view a place. Never send money before you have seen the property and met the landlord.'),
    ('New feature', 'info', false, 'New in CampusStay', 'We added new features. Update the app to try them.'),
  ];

  Widget _h(String t, [String? sub]) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          if (sub != null) Text(sub, style: Theme.of(context).textTheme.bodySmall),
        ]),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('App updates and messages')),
        body: FutureBuilder<Map<String, dynamic>>(
          future: _f,
          builder: (c, s) {
            if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (s.hasError) return ErrorView(error: s.error!, onRetry: _reload);
            return ListView(padding: const EdgeInsets.all(CS.s16), children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: CS.blueSoft, borderRadius: BorderRadius.circular(CS.rMd)),
                child: Text(AppConfig.buildNumber == 0 ? 'This phone has no build number (a local build).' : 'This phone is on build ${AppConfig.buildNumber}. Each new build gets a higher number automatically.', style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              _h('Updates'),
              Row(children: [
                Expanded(child: TextField(controller: _min, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: const InputDecoration(labelText: 'Must update below', helperText: 'Blocked until they update', helperMaxLines: 2))),
                const SizedBox(width: 10),
                Expanded(child: TextField(controller: _latest, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: const InputDecoration(labelText: 'Newest build', helperText: 'Older ones are asked to update', helperMaxLines: 2))),
              ]),
              if (AppConfig.buildNumber > 0)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(onPressed: () => setState(() => _latest.text = '${AppConfig.buildNumber}'), child: Text('Set newest to this phone (${AppConfig.buildNumber})')),
                ),
              const SizedBox(height: 4),
              OutlinedButton.icon(
                onPressed: () async {
                  final d = await _pickDate(_grace);
                  if (d != null) setState(() => _grace = d);
                },
                icon: const Icon(Icons.event),
                label: Text(_grace == null ? 'Grace: no deadline' : 'Grace until ${fmtDate(_grace!)}'),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(children: [
                  const Expanded(child: Text('After the grace date, people below the newest build must update too.', style: TextStyle(color: CS.muted, fontSize: 12.5))),
                  if (_grace != null) TextButton(onPressed: () => setState(() => _grace = null), child: const Text('Clear')),
                ]),
              ),
              const SizedBox(height: 8),
              TextField(controller: _url, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Update link', hintText: 'https://…', helperText: 'Where people get the new version. {abi} becomes arm64 or arm32 on each phone.', helperMaxLines: 3)),
              Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => setState(() => _url.text = kGithubReleaseLink), child: const Text('Use the GitHub release link'))),
              const SizedBox(height: 12),
              TextField(controller: _notes, maxLines: 3, maxLength: 1000, decoration: const InputDecoration(labelText: "What's new (optional)")),
              PrimaryButton(label: 'Save update settings', loading: _busy, onPressed: _saveUpdates),
              _h('Message to everyone', 'Shown when people open the app.'),
              Wrap(spacing: 8, children: [
                for (final t in _templates)
                  ActionChip(
                    label: Text(t.$1),
                    onPressed: () => setState(() {
                      _level = t.$2;
                      _blocking = t.$3;
                      _title.text = t.$4;
                      _body.text = t.$5;
                    }),
                  ),
              ]),
              const SizedBox(height: 8),
              TextField(controller: _title, maxLength: 100, decoration: const InputDecoration(labelText: 'Title (optional)')),
              TextField(controller: _body, maxLines: 4, maxLength: 1000, decoration: const InputDecoration(labelText: 'Message')),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                for (final e in const {'info': 'Information', 'warning': 'Warning', 'critical': 'Critical'}.entries) ChoiceChip(label: Text(e.value), selected: _level == e.key, onSelected: (_) => setState(() => _level = e.key)),
              ]),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Block the whole app', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('For emergencies and maintenance. Nobody gets in until you clear it.'),
                value: _blocking,
                onChanged: (v) => setState(() => _blocking = v),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  final d = await _pickDate(_until);
                  if (d != null) setState(() => _until = d);
                },
                icon: const Icon(Icons.timer_outlined),
                label: Text(_until == null ? 'Stays until you clear it' : 'Switches off after ${fmtDate(_until!)}'),
              ),
              if (_until != null) TextButton(onPressed: () => setState(() => _until = null), child: const Text('Remove the end date')),
              const SizedBox(height: 12),
              PrimaryButton(label: 'Publish message', loading: _busy, color: _blocking ? CS.danger : CS.blue, onPressed: _publishMessage),
              const SizedBox(height: 8),
              OutlineActionButton(label: 'Clear the message', icon: Icons.clear, onPressed: _busy ? null : _clearMessage),
              const SizedBox(height: 24),
            ]);
          },
        ),
      );
}
