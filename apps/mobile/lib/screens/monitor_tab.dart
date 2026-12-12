import 'package:flutter/material.dart';

import '../theme/aura_theme.dart';
import '../widgets/aura_ui.dart';

/// Home: one big orb that says whether AURA is protecting you.
class MonitorTab extends StatelessWidget {
  const MonitorTab({
    super.key,
    required this.isListening,
    required this.isDynamicBackoffActive,
    required this.accessibilityEnabled,
    required this.batteryOptimizationIgnored,
    required this.onToggleListening,
    required this.onInstantSos,
    required this.onOpenAccessibilitySettings,
    required this.onRequestIgnoreBattery,
    this.contactCount,
  });

  final bool isListening;
  final bool isDynamicBackoffActive;
  final bool accessibilityEnabled;
  final bool batteryOptimizationIgnored;
  final VoidCallback onToggleListening;
  final VoidCallback onInstantSos;
  final VoidCallback onOpenAccessibilitySettings;
  final VoidCallback onRequestIgnoreBattery;
  final int? contactCount;

  @override
  Widget build(BuildContext context) {
    final setupLeft =
        (accessibilityEnabled ? 0 : 1) + (batteryOptimizationIgnored ? 0 : 1);

    return LayoutBuilder(
      builder: (context, constraints) {
        final orbSize = (constraints.maxWidth * 0.68).clamp(190.0, 280.0);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          child: Column(
            children: [
              const SizedBox(height: 8),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: Text(
                  isListening ? "You're protected" : 'Protection is paused',
                  key: ValueKey(isListening),
                  textAlign: TextAlign.center,
                  style: AuraText.display,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                isListening
                    ? 'AURA is listening for gunshots, breaking glass and explosions. Nothing is recorded.'
                    : 'Tap the circle to start listening.',
                textAlign: TextAlign.center,
                style: AuraText.body,
              ),
              const SizedBox(height: 20),
              AuraOrb(
                mood: isListening ? OrbMood.listening : OrbMood.paused,
                size: orbSize,
                onTap: onToggleListening,
                semanticLabel:
                    isListening ? 'Pause protection' : 'Start protection',
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isListening ? Icons.hearing_rounded : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: orbSize * 0.2,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isListening ? 'Tap to pause' : 'Tap to start',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  StatusPill(
                    label: isListening ? 'Listening' : 'Paused',
                    color: isListening ? AuraColors.cyan : AuraColors.outline,
                    pulse: isListening,
                  ),
                  if (contactCount != null)
                    StatusPill(
                      label: contactCount == 1
                          ? '1 person in your circle'
                          : '$contactCount people in your circle',
                      color: AuraColors.mint,
                      icon: Icons.group_rounded,
                    ),
                  if (isListening && isDynamicBackoffActive)
                    const StatusPill(
                      label: 'Extra careful after a false alarm',
                      color: AuraColors.amber,
                      icon: Icons.tune_rounded,
                    ),
                ],
              ),
              const SizedBox(height: 28),
              _SosButton(onPressed: onInstantSos),
              const SizedBox(height: 10),
              Text(
                accessibilityEnabled
                    ? 'Tip: press Volume Up twice for SOS, even when locked.'
                    : 'You get 20 seconds to cancel before anyone is texted.',
                textAlign: TextAlign.center,
                style: AuraText.label.copyWith(fontWeight: FontWeight.w500),
              ),
              if (setupLeft > 0) ...[
                const SizedBox(height: 24),
                FadeSlideIn(
                  delay: const Duration(milliseconds: 250),
                  child: _SetupCard(
                    left: setupLeft,
                    accessibilityEnabled: accessibilityEnabled,
                    batteryOptimizationIgnored: batteryOptimizationIgnored,
                    onOpenAccessibilitySettings: onOpenAccessibilitySettings,
                    onRequestIgnoreBattery: onRequestIgnoreBattery,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _SosButton extends StatelessWidget {
  const _SosButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onPressed,
      child: Container(
        height: 58,
        width: double.infinity,
        decoration: BoxDecoration(
          color: AuraColors.crimson,
          borderRadius: BorderRadius.circular(AuraSpace.pill),
          boxShadow: [
            BoxShadow(
              color: AuraColors.crimson.withValues(alpha: 0.35),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.sos_rounded, color: Colors.white),
            SizedBox(width: 10),
            Text(
              'I need help',
              style: TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SetupCard extends StatelessWidget {
  const _SetupCard({
    required this.left,
    required this.accessibilityEnabled,
    required this.batteryOptimizationIgnored,
    required this.onOpenAccessibilitySettings,
    required this.onRequestIgnoreBattery,
  });

  final int left;
  final bool accessibilityEnabled;
  final bool batteryOptimizationIgnored;
  final VoidCallback onOpenAccessibilitySettings;
  final VoidCallback onRequestIgnoreBattery;

  @override
  Widget build(BuildContext context) {
    return AuraCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Finish setting up', style: AuraText.heading),
              ),
              StatusPill(
                label: '$left left',
                color: AuraColors.amber,
                icon: Icons.checklist_rounded,
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (!batteryOptimizationIgnored)
            AuraRow(
              leading: const IconBubble(
                icon: Icons.battery_charging_full_rounded,
                color: AuraColors.amber,
              ),
              title: 'Keep AURA running',
              subtitle: "So your phone doesn't pause it to save battery",
              trailing: const Icon(Icons.chevron_right_rounded,
                  color: AuraColors.onSurfaceVariant),
              onTap: onRequestIgnoreBattery,
            ),
          if (!accessibilityEnabled)
            AuraRow(
              leading: const IconBubble(
                icon: Icons.volume_up_rounded,
                color: AuraColors.amber,
              ),
              title: 'Volume button SOS',
              subtitle: 'Press Volume Up twice to call for help',
              trailing: const Icon(Icons.chevron_right_rounded,
                  color: AuraColors.onSurfaceVariant),
              onTap: onOpenAccessibilitySettings,
            ),
        ],
      ),
    );
  }
}
