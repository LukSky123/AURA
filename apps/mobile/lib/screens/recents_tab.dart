import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../domain.dart';
import '../theme/aura_theme.dart';
import '../widgets/aura_ui.dart';

/// Activity: everything AURA heard and what happened next, grouped by day.
class RecentsTab extends StatelessWidget {
  const RecentsTab({super.key, required this.history, this.now});

  final List<Incident> history;

  /// Override for tests.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    if (history.isEmpty) return const _EmptyActivity();

    final today = _day(now ?? DateTime.now());
    final groups = <String, List<Incident>>{};
    for (final item in history) {
      final d = _day(item.createdAt.toLocal());
      final diff = today.difference(d).inDays;
      final label = diff == 0
          ? 'Today'
          : diff == 1
              ? 'Yesterday'
              : '${_months[d.month - 1]} ${d.day}';
      groups.putIfAbsent(label, () => []).add(item);
    }

    final children = <Widget>[
      const Padding(
        padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
        child: Text('Activity', style: AuraText.display),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
        child: Text(
          'What AURA heard, and what happened next.',
          style: AuraText.body,
        ),
      ),
    ];
    var i = 0;
    for (final entry in groups.entries) {
      children.add(SectionLabel(entry.key));
      for (final item in entry.value) {
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: FadeSlideIn(
            delay: Duration(milliseconds: 40 * (i++).clamp(0, 8)),
            child: _ActivityCard(item: item),
          ),
        ));
      }
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: children,
    );
  }

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({required this.item});

  final Incident item;

  @override
  Widget build(BuildContext context) {
    final (String outcome, Color color, IconData icon) = switch (item.status) {
      IncidentStatus.cancelled => (
          'You said you were safe',
          AuraColors.mint,
          Icons.check_circle_rounded,
        ),
      IncidentStatus.countdown => (
          'Waiting for you to respond',
          AuraColors.amber,
          Icons.timer_rounded,
        ),
      _ => (
          switch (item.smsDispatchMode) {
            SmsDispatchMode.cloudTermii => 'Your circle was alerted by AURA Cloud',
            SmsDispatchMode.fallbackToLocalSim => 'Your circle was texted from your phone',
            null => 'Your circle was alerted',
          },
          AuraColors.crimson,
          Icons.send_rounded,
        ),
    };
    final hasLocation = item.latitude != null && item.longitude != null;

    return AuraCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconBubble(icon: soundIcon(item.kind), color: color),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(soundName(item.kind), style: AuraText.heading),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Icon(icon, size: 14, color: color),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            outcome,
                            style: AuraText.label.copyWith(color: color),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(formatLocalTime(item.createdAt), style: AuraText.label),
            ],
          ),
          if (hasLocation) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => launchUrl(
                  Uri.parse(
                    'https://maps.google.com/?q=${item.latitude},${item.longitude}',
                  ),
                  mode: LaunchMode.externalApplication,
                ),
                icon: const Icon(Icons.place_rounded, size: 18),
                label: const Text('See where on a map'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 40),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EmptyActivity extends StatelessWidget {
  const _EmptyActivity();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AuraOrb(
              mood: OrbMood.done,
              size: 140,
              child: Icon(Icons.check_rounded, color: Colors.white, size: 40),
            ),
            const SizedBox(height: 20),
            const Text('All quiet', style: AuraText.title),
            const SizedBox(height: 8),
            Text(
              "When AURA hears something, it shows up here with what happened next.",
              textAlign: TextAlign.center,
              style: AuraText.body,
            ),
          ],
        ),
      ),
    );
  }
}

/// "9:41 PM" in the phone's local time.
String formatLocalTime(DateTime createdAt) {
  final t = createdAt.toLocal();
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
}
