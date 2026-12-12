import 'package:flutter/material.dart';

import '../domain.dart';
import '../services/entitlement_service.dart';
import '../theme/aura_theme.dart';
import '../widgets/aura_ui.dart';

/// Circle: the people AURA texts, what they'll receive, and settings.
class ProfileTab extends StatelessWidget {
  const ProfileTab({
    super.key,
    required this.entitlementService,
    required this.contacts,
    required this.accessibilityEnabled,
    required this.batteryOptimizationIgnored,
    required this.optInAudioDonation,
    required this.onAddContact,
    required this.onShowUpgradePaywall,
    required this.onToggleAudioDonation,
    required this.onOpenAccessibilitySettings,
    required this.onRequestIgnoreBattery,
    required this.onShowPrivacy,
    this.onReplayOnboarding,
    this.onRemoveContact,
    this.userName = '',
  });

  final EntitlementService entitlementService;
  final List<TrustedContact> contacts;
  final bool accessibilityEnabled;
  final bool batteryOptimizationIgnored;
  final bool optInAudioDonation;
  final VoidCallback onAddContact;
  final VoidCallback onShowUpgradePaywall;
  final ValueChanged<bool> onToggleAudioDonation;
  final VoidCallback onOpenAccessibilitySettings;
  final VoidCallback onRequestIgnoreBattery;
  final VoidCallback onShowPrivacy;
  final VoidCallback? onReplayOnboarding;
  final ValueChanged<TrustedContact>? onRemoveContact;
  final String userName;

  @override
  Widget build(BuildContext context) {
    final ent = entitlementService.entitlements.value;
    final max = ent.contactLimit;
    final planName = switch (ent.tier) {
      SubscriptionTier.free => 'Free plan',
      SubscriptionTier.pro => 'Pro plan',
      SubscriptionTier.family => 'Family plan',
    };
    final name = userName.trim().isEmpty ? 'You' : userName.trim();
    final previewTo = contacts.isEmpty ? 'Mum' : contacts.first.name;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text('Your circle', style: AuraText.display),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: Text(
            'These people get a text with your location if AURA hears danger or you ask for help.',
            style: AuraText.body,
          ),
        ),
        SectionLabel(
          'People (${contacts.length} of $max)',
          trailing: StatusPill(label: planName, color: AuraColors.cyan, icon: Icons.star_rounded),
        ),
        AuraCard(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
          child: Column(
            children: [
              if (contacts.isEmpty)
                const AuraRow(
                  leading: IconBubble(icon: Icons.person_add_alt_1_rounded, color: AuraColors.amber),
                  title: 'No one yet',
                  subtitle: 'Add at least one person so AURA can reach them',
                ),
              for (final c in contacts)
                AuraRow(
                  leading: InitialAvatar(name: c.name),
                  title: c.name,
                  subtitle: c.phone,
                  trailing: onRemoveContact == null
                      ? const Icon(Icons.check_circle_rounded, color: AuraColors.mint)
                      : IconButton(
                          tooltip: 'Remove ${c.name}',
                          icon: const Icon(Icons.close_rounded, color: AuraColors.onSurfaceVariant),
                          onPressed: () => _confirmRemove(context, c),
                        ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: onAddContact,
          icon: const Icon(Icons.person_add_alt_1_rounded),
          label: Text(contacts.length >= max ? 'Add more people (upgrade)' : 'Add someone'),
        ),

        const SectionLabel("What they'll get"),
        AuraCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.sms_rounded, size: 18, color: AuraColors.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Text('Text message', style: AuraText.label),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: const BoxDecoration(
                  color: AuraColors.surfaceHighest,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(18),
                    topRight: Radius.circular(18),
                    bottomRight: Radius.circular(18),
                    bottomLeft: Radius.circular(4),
                  ),
                ),
                child: Text(
                  'Hi $previewTo, $name is in trouble, here is their location: maps.google.com/?q=… Sent from AURA AI',
                  style: const TextStyle(color: AuraColors.onSurface, fontSize: 14, height: 1.4),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Sent from your own SIM, so it works without internet. Normal SMS charges apply.',
                style: AuraText.label.copyWith(fontWeight: FontWeight.w400),
              ),
            ],
          ),
        ),

        const SectionLabel('Your plan'),
        AuraCard(
          onTap: onShowUpgradePaywall,
          child: Row(
            children: [
              const IconBubble(icon: Icons.workspace_premium_rounded, color: AuraColors.cyan),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(planName, style: AuraText.heading),
                    const SizedBox(height: 2),
                    Text(
                      ent.tier == SubscriptionTier.free
                          ? 'Free during the beta. Pro adds more people and cloud backup.'
                          : 'Thanks for supporting AURA.',
                      style: AuraText.label.copyWith(fontWeight: FontWeight.w400),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AuraColors.onSurfaceVariant),
            ],
          ),
        ),

        const SectionLabel('Settings'),
        AuraCard(
          padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
          child: Column(
            children: [
              AuraRow(
                leading: IconBubble(
                  icon: Icons.volume_up_rounded,
                  color: accessibilityEnabled ? AuraColors.mint : AuraColors.amber,
                ),
                title: 'Volume button SOS',
                subtitle: accessibilityEnabled ? 'On: press Volume Up twice' : 'Off: tap to turn on',
                trailing: _stateIcon(accessibilityEnabled),
                onTap: accessibilityEnabled ? null : onOpenAccessibilitySettings,
              ),
              AuraRow(
                leading: IconBubble(
                  icon: Icons.battery_charging_full_rounded,
                  color: batteryOptimizationIgnored ? AuraColors.mint : AuraColors.amber,
                ),
                title: 'Keep AURA running',
                subtitle: batteryOptimizationIgnored
                    ? "On: your phone won't pause AURA"
                    : 'Off: tap so AURA keeps listening',
                trailing: _stateIcon(batteryOptimizationIgnored),
                onTap: batteryOptimizationIgnored ? null : onRequestIgnoreBattery,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        AuraCard(
          padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
          child: Column(
            children: [
              AuraRow(
                leading: const IconBubble(icon: Icons.lock_rounded, color: AuraColors.cyan),
                title: 'Privacy',
                subtitle: 'How AURA protects your data',
                trailing: const Icon(Icons.chevron_right_rounded, color: AuraColors.onSurfaceVariant),
                onTap: onShowPrivacy,
              ),
              if (onReplayOnboarding != null)
                AuraRow(
                  leading: const IconBubble(icon: Icons.replay_rounded, color: AuraColors.cyan),
                  title: 'Practice again',
                  subtitle: 'Replay setup and the safety drill',
                  trailing: const Icon(Icons.chevron_right_rounded, color: AuraColors.onSurfaceVariant),
                  onTap: onReplayOnboarding,
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Center(
          child: Text(
            'AURA beta · Not a replacement for emergency services. In danger, call 112.',
            textAlign: TextAlign.center,
            style: AuraText.label.copyWith(fontSize: 12, fontWeight: FontWeight.w400),
          ),
        ),
      ],
    );
  }

  Widget _stateIcon(bool on) => on
      ? const Icon(Icons.check_circle_rounded, color: AuraColors.mint)
      : const Icon(Icons.chevron_right_rounded, color: AuraColors.onSurfaceVariant);

  Future<void> _confirmRemove(BuildContext context, TrustedContact c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${c.name}?'),
        content: const Text("They won't get texts from AURA any more."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AuraColors.crimson),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true) onRemoveContact?.call(c);
  }
}
