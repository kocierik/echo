import 'package:flutter/material.dart';

import '../../models/device_status.dart';
import '../../services/api/api_exception.dart';
import '../../services/api/api_service.dart';
import '../../services/app/app_controller.dart';
import '../../services/app/sharing.dart';
import '../../services/app/spoken_language.dart';
import 'settings_components.dart';
import '../navigation.dart';

class PrivacySettingsScreen extends StatelessWidget {
  const PrivacySettingsScreen({
    required this.appController,
    this.onOpenTranscripts,
    this.exportData,
    this.sharing = const SystemSharing(),
    this.clock = DateTime.now,
    this.collecting = const [],
    this.account,
    super.key,
  });

  final AppController appController;
  final VoidCallback? onOpenTranscripts;

  /// The export file's bytes (the server's GET /export); a real ApiService by default.
  final Future<List<int>> Function()? exportData;
  final Sharing sharing;
  final DateTime Function() clock;

  /// What Echo may note besides the conversations (places visited, health), on top.
  final List<Widget> collecting;

  /// How long the account keeps its audio; without it the rows say nothing.
  final RetentionApi? account;

  Future<void> _export(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(content: Text('Preparing your data…')));
    final ownedApi = exportData == null ? ApiService() : null;
    try {
      final bytes = await (exportData ?? ownedApi!.exportData)();
      final day = clock().toIso8601String().substring(0, 10);
      await sharing.shareFile('echo-export-$day.json', bytes, subject: 'Echo export');
      messenger.hideCurrentSnackBar();
    } catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(userMessage(error, 'Could not export your data.'))));
    } finally {
      ownedApi?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: appController,
      builder: (context, state, child) {
        final connectionState = state.device.connectionState;
        final microphoneStatus = switch (connectionState) {
          DeviceConnectionState.muted => 'Muted',
          DeviceConnectionState.listening => 'Listening',
          DeviceConnectionState.turningOff || DeviceConnectionState.off => 'Off',
          _ => 'Unavailable',
        };
        return SettingsPageScaffold(
          title: 'Privacy',
          children: [
            if (collecting.isNotEmpty) ...[
              const SettingsSection('WHAT ECHO NOTES'),
              ...collecting,
            ],
            _AudioRetention(account: account),
            const SettingsSection('MICROPHONE'),
            SettingsRow(
              icon: connectionState == DeviceConnectionState.muted
                  ? Icons.mic_off_outlined
                  : Icons.mic_outlined,
              title: 'Current status',
              value: microphoneStatus,
            ),
            const SettingsSection('YOUR DATA'),
            SettingsRow(
              key: const Key('privacy-export'),
              icon: Icons.download_rounded,
              title: 'Export my data',
              subtitle: 'Conversations, transcripts, tasks, people and chats, as one file.',
              onTap: () => _export(context),
            ),
            SettingsRow(
              icon: Icons.notes_rounded,
              title: 'Transcripts',
              subtitle: 'Review stored transcript text.',
              onTap: onOpenTranscripts == null
                  ? null
                  : () {
                      popToTabs(context);
                      onOpenTranscripts!();
                    },
            ),
          ],
        );
      },
    );
  }
}

/// The audio rows: how long transcribed audio is kept, the user's choice, and how long
/// audio that failed waits to be tried again, the server's.
class _AudioRetention extends StatefulWidget {
  const _AudioRetention({required this.account});

  final RetentionApi? account;

  @override
  State<_AudioRetention> createState() => _AudioRetentionState();
}

class _AudioRetentionState extends State<_AudioRetention> {
  AccountInfo? _info;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final info = await widget.account?.me();
      if (mounted) setState(() => _info = info);
    } catch (_) {
      // The rows show a dash
    }
  }

  static String _hours(int? hours) => switch (hours) {
        null => '—',
        final h when h % 24 == 0 => _days(h ~/ 24),
        final h => h == 1 ? '1 hour' : '$h hours',
      };

  static String _days(int? days) =>
      audioRetentionChoices[days] ?? (days == null ? '—' : days == 1 ? '1 day' : '$days days');

  Future<void> _choose() async {
    final account = widget.account;
    final info = _info;
    if (account == null || info == null) return;
    final hours = info.audioKeptHours;
    final current = info.audioRetentionDays ?? (hours != null && hours % 24 == 0 ? hours ~/ 24 : null);
    final chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      // As tall as its choices, scrolling at large text
      isScrollControlled: true,
      builder: (context) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Keep transcribed audio for',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final MapEntry(key: days, value: name) in audioRetentionChoices.entries)
              ListTile(
                key: Key('retention-$days'),
                title: Text(name),
                trailing: days == current ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(context, days),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: Text(
                'Older audio is deleted within a few hours. Transcripts and summaries stay.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || chosen == current || !mounted) return;
    try {
      final updated = await account.setAudioRetention(chosen);
      if (mounted) setState(() => _info = updated);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userMessage(error, 'Could not change it.'))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    // One panel of its own: the page groups only the rows it is given directly
    return SettingsGroup(
      header: 'RETENTION',
      children: [
        SettingsRow(
          key: const Key('privacy-completed-audio'),
          icon: Icons.check_circle_outline_rounded,
          title: 'Completed audio',
          subtitle: 'Transcribed recordings.',
          value: _hours(info?.audioKeptHours),
          onTap: info == null || widget.account == null ? null : _choose,
        ),
        SettingsRow(
          icon: Icons.pending_outlined,
          title: 'Incomplete audio',
          subtitle: 'Kept to be transcribed again.',
          value: _days(info?.failedAudioKeptDays),
        ),
        // Deferred by the plan's budget: kept until it is transcribed (Profile → Plan)
        const SettingsRow(
          icon: Icons.hourglass_empty_rounded,
          title: 'Waiting audio',
          subtitle: 'Speech past the plan\'s budget.',
          value: 'Until transcribed',
        ),
      ],
    );
  }
}
