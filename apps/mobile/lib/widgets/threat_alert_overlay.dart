import 'package:flutter/material.dart';

import '../domain.dart';
import '../theme/aura_theme.dart';
import 'aura_ui.dart';

/// Full-screen "Are you okay?" countdown shown when AURA hears danger.
class ThreatAlertOverlay extends StatelessWidget {
  const ThreatAlertOverlay({
    super.key,
    required this.incident,
    required this.remainingSeconds,
    required this.onDispatchNow,
    required this.onCancel,
    this.totalSeconds = 20,
  });

  final Incident incident;
  final int remainingSeconds;
  final VoidCallback onDispatchNow;
  final VoidCallback onCancel;
  final int totalSeconds;

  @override
  Widget build(BuildContext context) {
    final manual = incident.kind == IncidentKind.manualSos;
    final progress = (remainingSeconds / totalSeconds).clamp(0.0, 1.0);
    final secs = remainingSeconds == 1 ? '1 second' : '$remainingSeconds seconds';

    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF3A0714), Color(0xFF1A0610), AuraColors.background],
            stops: [0.0, 0.55, 1.0],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final orbSize = (constraints.maxWidth * 0.62).clamp(180.0, 260.0);
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - 48).clamp(0.0, double.infinity),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        children: [
                          StatusPill(
                            label: manual ? 'SOS started' : 'Danger heard',
                            color: AuraColors.crimson,
                            pulse: true,
                          ),
                          const SizedBox(height: 18),
                          Text(
                            manual ? 'Sending for help' : 'Are you okay?',
                            textAlign: TextAlign.center,
                            style: AuraText.display.copyWith(fontSize: 32),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            manual
                                ? 'Your circle will get a text with your location.'
                                : 'AURA heard what sounded like ${soundName(incident.kind).toLowerCase()}.',
                            textAlign: TextAlign.center,
                            style: AuraText.body.copyWith(
                              color: AuraColors.onCrimsonContainer,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: orbSize,
                        height: orbSize,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            AuraOrb(mood: OrbMood.danger, size: orbSize),
                            SizedBox(
                              width: orbSize * 0.7,
                              height: orbSize * 0.7,
                              child: TweenAnimationBuilder<double>(
                                tween: Tween(end: progress),
                                duration: const Duration(milliseconds: 900),
                                builder: (context, value, _) =>
                                    CircularProgressIndicator(
                                  value: value,
                                  strokeWidth: 5,
                                  strokeCap: StrokeCap.round,
                                  color: Colors.white,
                                  backgroundColor:
                                      Colors.white.withValues(alpha: 0.15),
                                ),
                              ),
                            ),
                            Text(
                              '$remainingSeconds',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: orbSize * 0.24,
                                fontWeight: FontWeight.w800,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Texting your circle in $secs',
                        textAlign: TextAlign.center,
                        style: AuraText.heading.copyWith(color: Colors.white),
                      ),
                      const SizedBox(height: 28),
                      Column(
                        children: [
                          Pressable(
                            onTap: onCancel,
                            child: Container(
                              height: 60,
                              width: double.infinity,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius:
                                    BorderRadius.circular(AuraSpace.pill),
                              ),
                              child: const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.check_circle_rounded,
                                      color: AuraColors.background),
                                  SizedBox(width: 10),
                                  Text(
                                    "I'm safe, cancel",
                                    style: TextStyle(
                                      color: AuraColors.background,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: onDispatchNow,
                            icon: const Icon(Icons.send_rounded, size: 20),
                            label: const Text('Send help now'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              minimumSize: const Size(double.infinity, 56),
                              side: const BorderSide(
                                color: AuraColors.crimson,
                                width: 1.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Volume Down cancels · Volume Up twice sends now',
                            textAlign: TextAlign.center,
                            style: AuraText.label.copyWith(
                              color: Colors.white.withValues(alpha: 0.55),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
