import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'config.dart';
import 'domain.dart';
import 'screens/map_tab.dart';
import 'screens/monitor_tab.dart';
import 'screens/onboarding/onboarding_flow.dart';
import 'screens/profile_tab.dart';
import 'screens/recents_tab.dart';
import 'services/detection_service.dart';
import 'services/entitlement_service.dart';
import 'services/hardware_button_service.dart';
import 'services/incident_repository.dart';
import 'services/location_stream_service.dart';
import 'services/onboarding_storage.dart';
import 'services/sim_sms_service.dart';
import 'theme/aura_theme.dart';
import 'widgets/aura_ui.dart';
import 'widgets/threat_alert_overlay.dart';

const _dispatchThreshold = 0.80;
const _countdownDuration = Duration(seconds: 20);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Supabase.initialize(
      url: AuraConfig.supabaseUrl,
      // ignore: deprecated_member_use
      anonKey: AuraConfig.supabaseAnonKey,
    );
  } catch (e) {
    if (kDebugMode) {
      debugPrint('[AURA] Supabase initialization fallback: $e');
    }
  }
  runApp(const AuraApp());
}

class AuraApp extends StatefulWidget {
  const AuraApp({
    super.key,
    this.initialHasCompletedOnboarding,
    this.initialContacts,
  });

  final bool? initialHasCompletedOnboarding;
  final List<TrustedContact>? initialContacts;

  @override
  State<AuraApp> createState() => _AuraAppState();
}

class _AuraAppState extends State<AuraApp> {
  bool _isLoading = true;
  bool _hasCompletedOnboarding = false;
  int _onboardingPage = 0;
  List<TrustedContact> _contacts = [];
  SubscriptionTier _tier = SubscriptionTier.free;

  @override
  void initState() {
    super.initState();
    _initFlowState();
  }

  Future<void> _initFlowState() async {
    if (widget.initialHasCompletedOnboarding != null) {
      _hasCompletedOnboarding = widget.initialHasCompletedOnboarding!;
      _contacts = widget.initialContacts ?? [];
      _isLoading = false;
      if (mounted) setState(() {});
      return;
    }

    final completed = await OnboardingStorage.hasCompletedOnboarding();
    final contacts = await OnboardingStorage.loadContacts();
    final page = completed ? 0 : await OnboardingStorage.getOnboardingPage();
    if (mounted) {
      setState(() {
        _hasCompletedOnboarding = completed;
        _contacts = contacts;
        _onboardingPage = page;
        _isLoading = false;
      });
    }
  }

  void _onOnboardingCompleted(List<TrustedContact> contacts, SubscriptionTier tier) {
    setState(() {
      _contacts = contacts;
      _tier = tier;
      _hasCompletedOnboarding = true;
    });
  }

  void _onReplayOnboarding() {
    setState(() {
      _hasCompletedOnboarding = false;
      _onboardingPage = 0;
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'AURA',
        theme: AuraTheme.darkTheme,
        debugShowCheckedModeBanner: false,
        builder: (context, child) {
          final mediaQuery = MediaQuery.of(context);
          return MediaQuery(
            data: mediaQuery.copyWith(
              textScaler: mediaQuery.textScaler.clamp(
                minScaleFactor: 0.85,
                maxScaleFactor: 1.0,
              ),
            ),
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: _isLoading
            ? const Scaffold(
                backgroundColor: AuraColors.background,
                body: Center(
                  child: CircularProgressIndicator(color: AuraColors.cyan),
                ),
              )
            : (_hasCompletedOnboarding
                ? DashboardScreen(
                    initialContacts: _contacts,
                    initialTier: _tier,
                    onReplayOnboarding: _onReplayOnboarding,
                  )
                : OnboardingFlow(
                    initialContacts: _contacts,
                    initialPage: _onboardingPage,
                    onCompleted: _onOnboardingCompleted,
                  )),
      );
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    this.initialContacts,
    this.initialTier,
    this.onReplayOnboarding,
  });

  final List<TrustedContact>? initialContacts;
  final SubscriptionTier? initialTier;
  final VoidCallback? onReplayOnboarding;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

typedef SafetyHome = DashboardScreen;

class _DashboardScreenState extends State<DashboardScreen> {
  int _currentTab = 0;

  final IncidentRepository _repository = SupabaseIncidentRepository();
  final DefaultEntitlementService _entitlementService = DefaultEntitlementService();
  final SimSmsService _simSmsService = DefaultSimSmsService();
  final StreamingDetectionService _detectionService = StreamingDetectionService();
  final HardwareButtonService _hardwareService = HardwareButtonService();
  final LocationStreamService _locationService = LocationStreamService();

  final List<Incident> _history = [];
  late List<TrustedContact> _contacts;

  StreamSubscription<DetectionEvent>? _detectionSubscription;
  StreamSubscription<String>? _hardwareSubscription;
  StreamSubscription<Position>? _locationSubscription;
  StreamSubscription<IncidentSyncUpdate>? _incidentSyncSubscription;
  Timer? _timer;
  Incident? _active;
  Position? _currentPosition;
  int _remaining = 0;
  bool _listening = false;
  bool _optInAudioDonation = true;
  bool _accessibilityEnabled = false;
  bool _batteryOptimizationIgnored = false;
  bool _startingCountdown = false;
  DateTime? _lastCancelAt;
  String _userName = '';

  @override
  void initState() {
    super.initState();
    _contacts = widget.initialContacts != null && widget.initialContacts!.isNotEmpty
        ? List.from(widget.initialContacts!)
        : <TrustedContact>[];

    if (widget.initialTier != null && widget.initialTier != SubscriptionTier.free) {
      _entitlementService.purchaseSubscription(widget.initialTier!);
    }
    _initSystemReadiness();
    OnboardingStorage.getUserName().then((n) {
      if (mounted) setState(() => _userName = n);
    });

    _detectionSubscription = _detectionService.events.listen((event) {
      if (mounted) {
        _onModelPrediction(event.kind, event.confidence);
      }
    });

    // Hardware volume key events via AuraAccessibilityService
    _hardwareSubscription = _hardwareService.hardwareEvents.listen((event) {
      if (!mounted) return;
      if (event == 'instant_dispatch') {
        _handleInstantHardwareDispatch();
      } else if (event == 'cancel_countdown') {
        _cancel();
      }
    });
  }

  Future<void> _initSystemReadiness() async {
    final a11y = await _hardwareService.isAccessibilityEnabled();
    final batt = await _hardwareService.isBatteryOptimizationIgnored();
    if (mounted) {
      setState(() {
        _accessibilityEnabled = a11y;
        _batteryOptimizationIgnored = batt;
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _detectionSubscription?.cancel();
    _hardwareSubscription?.cancel();
    _locationSubscription?.cancel();
    _incidentSyncSubscription?.cancel();
    _detectionService.dispose();
    _hardwareService.dispose();
    _locationService.dispose();
    super.dispose();
  }

  /// Triggered on Volume Up double-press (hardware panic trigger)
  void _handleInstantHardwareDispatch() {
    if (kDebugMode) {
      debugPrint('[AURA] Hardware panic triggered: Double-press Volume Up');
    }
    if (_active != null) {
      _timer?.cancel();
      _dispatch(_active!);
    } else {
      _beginCountdown(IncidentKind.manualSos, immediate: true);
    }
  }

  static String _soundDescription(IncidentKind kind) {
    switch (kind) {
      case IncidentKind.gunshot:
        return 'It sounded like a gunshot';
      case IncidentKind.glassBreak:
        return 'It sounded like breaking glass';
      case IncidentKind.explosion:
        return 'It sounded like an explosion';
      case IncidentKind.collision:
        return 'It sounded like a crash';
      case IncidentKind.manualSos:
        return 'SOS started';
    }
  }

  Future<void> _beginCountdown(IncidentKind kind,
      {double? confidence, bool immediate = false}) async {
    if ((_active != null || _startingCountdown) && !immediate) return;
    _startingCountdown = true;
    try {
      await _startCountdown(kind, confidence: confidence, immediate: immediate);
    } finally {
      _startingCountdown = false;
    }
  }

  Future<void> _startCountdown(IncidentKind kind,
      {double? confidence, bool immediate = false}) async {
    final initialPos = await _locationService.getCurrentPosition();
    if (mounted && initialPos != null) {
      setState(() => _currentPosition = initialPos);
    }

    final incident = Incident(
      id: const Uuid().v4(),
      kind: kind,
      status: immediate ? IncidentStatus.dispatched : IncidentStatus.countdown,
      createdAt: DateTime.now().toUtc(),
      confidence: confidence,
      latitude: _currentPosition?.latitude,
      longitude: _currentPosition?.longitude,
    );

    // AURA may be in the background or the phone locked: raise an urgent
    // full-screen alert so the user can still cancel within the countdown.
    if (!immediate &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      unawaited(_hardwareService.showThreatAlert(
        title: 'Danger heard: are you okay?',
        body:
            '${_soundDescription(kind)}. Your circle will be alerted in 20 seconds. Tap if you\'re safe.',
      ));
    }

    // Start live GPS tracking stream
    _locationSubscription?.cancel();
    await _locationService.startTracking(
      incidentId: incident.id,
      onPositionUpdate: (pos) async {
        if (mounted) {
          setState(() => _currentPosition = pos);
        }
        await _repository.ingestLocation(
          incidentId: incident.id,
          latitude: pos.latitude,
          longitude: pos.longitude,
          accuracyM: pos.accuracy,
        );
      },
    );

    if (immediate) {
      await _dispatch(incident);
      return;
    }

    // Close any open sheet or dialog so the countdown is never hidden.
    if (mounted) {
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context).popUntil((route) => route.isFirst);
    }

    setState(() {
      _active = incident;
      _remaining = _countdownDuration.inSeconds;
    });

    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_remaining <= 1) {
        _timer?.cancel();
        _dispatch(incident);
      } else {
        setState(() => _remaining--);
      }
    });
  }

  final Set<String> _dispatchedIncidentIds = <String>{};

  Future<void> _dispatch(Incident incident) async {
    // The countdown timer, "Send now" and hardware triggers can race; never
    // alert contacts twice for the same incident.
    if (!_dispatchedIncidentIds.add(incident.id)) return;
    _timer?.cancel();
    unawaited(_hardwareService.clearThreatAlert());

    final lat = _currentPosition?.latitude ?? incident.latitude;
    final lng = _currentPosition?.longitude ?? incident.longitude;
    final locParam = (lat != null && lng != null) ? '?lat=$lat&lng=$lng' : '';
    final portalUrl =
        'https://aura-safety.app/incident/${incident.id}$locParam';
    final locStr = (lat != null && lng != null)
        ? 'https://maps.google.com/?q=$lat,$lng'
        : portalUrl;

    final rawUserName = await OnboardingStorage.getUserName();
    final userName = rawUserName.isNotEmpty ? rawUserName : 'AURA User';

    final simTargets = _contacts
        .map(
          (c) => FallbackSmsTarget(
            phone: c.phone,
            message:
                'Hi ${c.name.isNotEmpty ? c.name : "there"}, $userName is in trouble, here is their location: $locStr. Sent from AURA AI',
          ),
        )
        .toList();

    final dispatched = incident.copyWith(
      status: IncidentStatus.dispatched,
      smsDispatchMode: SmsDispatchMode.fallbackToLocalSim,
      fallbackTargets: simTargets,
      latitude: lat,
      longitude: lng,
    );

    // The phone's own SIM is the primary channel: it is always used, works
    // without data, and reports real carrier confirmation. Cloud SMS (Termii)
    // is only an extra layer and never replaces it. Both start immediately.
    final simFuture = _simSmsService.sendLocalSms(targets: simTargets);
    final repoFuture = _repository.dispatch(dispatched);

    final simReport = await simFuture;
    if (simReport.failed.isNotEmpty) {
      // Last resort: open a pre-filled message to every unconfirmed contact.
      await _hardwareService.openSmsDraft(
        phone: simReport.failed.map((t) => t.phone).join(';'),
        message: simReport.failed.first.message,
      );
    }

    final dispatchResult = await repoFuture;
    final cloudConfirmed = dispatchResult.mode == SmsDispatchMode.cloudTermii &&
        dispatchResult.cloudSmsSentCount > 0;
    final recordedMode = (!simReport.anySent && cloudConfirmed)
        ? SmsDispatchMode.cloudTermii
        : SmsDispatchMode.fallbackToLocalSim;

    // Subscribe to real-time incident status and contact acknowledgements
    _incidentSyncSubscription?.cancel();
    _incidentSyncSubscription =
        _repository.subscribeToIncident(dispatched.id).listen((update) {
      if (!mounted) return;
      if (update.acknowledgedCount > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Contact acknowledged your emergency alert (${update.acknowledgedCount} acknowledged).'),
            backgroundColor: Colors.green.shade800,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    });

    if (!mounted) return;
    setState(() {
      _history.insert(
        0,
        dispatchResult.incident.copyWith(smsDispatchMode: recordedMode),
      );
      _active = null;
      _remaining = 0;
    });

    final total = simTargets.length;
    final String message;
    final Color color;
    if (total == 0) {
      message = 'No emergency contacts set up. Add contacts in Profile.';
      color = Colors.orange;
    } else if (simReport.allSent) {
      message = total == 1
          ? 'Alert sent to your contact with your live location.'
          : 'Alert sent to all $total contacts with your live location.';
      color = Colors.green.shade700;
    } else if (simReport.permissionDenied) {
      message = cloudConfirmed
          ? 'SMS permission is off. Alert went out via AURA Cloud instead; a message draft is open too.'
          : 'SMS permission is off, so AURA could not text your contacts. A message draft is open. Press send.';
      color = cloudConfirmed ? Colors.orange : Colors.red.shade700;
    } else if (simReport.anySent) {
      message =
          'Alert sent to ${simReport.sent.length} of $total contacts. A draft is open for the rest. Press send.';
      color = Colors.orange;
    } else {
      message = cloudConfirmed
          ? 'Your SIM could not send texts. Alert went out via AURA Cloud; a message draft is open too.'
          : 'Your SIM could not send the alert (check credit and signal). A message draft is open. Press send.';
      color = cloudConfirmed ? Colors.orange : Colors.red.shade700;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: color,
        duration: const Duration(seconds: 6),
      ),
    );
  }

  Future<void> _cancel() async {
    final active = _active;
    if (active == null) return;
    _timer?.cancel();
    unawaited(_hardwareService.clearThreatAlert());
    _incidentSyncSubscription?.cancel();
    await _locationService.stopTracking();
    _locationSubscription?.cancel();
    await _repository.cancel(active.id, reason: 'false_alarm');
    _detectionService.recordFalseAlarm();
    _lastCancelAt = DateTime.now();
    setState(() {
      _history.insert(0, active.copyWith(status: IncidentStatus.cancelled));
      _active = null;
      _remaining = 0;
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            "Glad you're safe. AURA will be extra careful for the next 15 minutes.",
          ),
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  void _onModelPrediction(IncidentKind kind, double probability) {
    // Give the room a moment after "I'm safe" before listening for alarms again.
    final last = _lastCancelAt;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 30)) {
      return;
    }
    if (probability >= _dispatchThreshold) {
      _beginCountdown(kind, confidence: probability);
    }
  }

  void _attemptAddContact() {
    if (!_entitlementService.canAddContact(_contacts.length)) {
      _showUpgradePaywall(
        reason:
            'The Free plan covers 2 people. Pro covers up to 5, and it\'s free to try during the beta.',
      );
    } else {
      _showAddContactDialog();
    }
  }

  void _showAddContactDialog() {
    final nameController = TextEditingController();
    final phoneController = TextEditingController();
    String? error;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
              24, 20, 24, 24 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Add someone', style: AuraText.title),
              const SizedBox(height: 6),
              Text(
                "They'll get a text with your location if you need help.",
                style: AuraText.body,
              ),
              const SizedBox(height: 20),
              TextField(
                controller: nameController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(hintText: 'Name, e.g. Mum'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: phoneController,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(hintText: 'Phone number'),
              ),
              if (error != null) ...[
                const SizedBox(height: 10),
                Text(error!, style: const TextStyle(color: AuraColors.crimson)),
              ],
              const SizedBox(height: 20),
              FilledButton(
                style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 54)),
                onPressed: () {
                  final name = nameController.text.trim();
                  final phone = phoneController.text.trim();
                  if (name.isEmpty || phone.replaceAll(RegExp(r'\D'), '').length < 7) {
                    setSheet(() => error = 'Add a name and a full phone number.');
                    return;
                  }
                  setState(() {
                    _contacts.add(TrustedContact(
                      id: const Uuid().v4(),
                      name: name,
                      phone: phone,
                    ));
                  });
                  OnboardingStorage.saveContacts(_contacts);
                  Navigator.pop(ctx);
                },
                child: const Text('Add to my circle'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showUpgradePaywall({String? reason}) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('More protection', style: AuraText.title),
              const SizedBox(height: 6),
              Text(
                reason ??
                    'Paid plans start after the beta. Testers can try Pro free until then.',
                style: AuraText.body,
              ),
              const SizedBox(height: 20),
              _PlanCard(
                title: 'Pro',
                price: '₦4,000 / month after beta',
                features: const [
                  'Up to 5 people in your circle',
                  'Cloud backup texts if your SIM can\'t send (coming soon)',
                  'Live tracking for your circle',
                ],
                buttonText: 'Try Pro free during beta',
                isRecommended: true,
                onSelect: () async {
                  await _entitlementService
                      .purchaseSubscription(SubscriptionTier.pro);
                  if (ctx.mounted) Navigator.pop(ctx);
                  setState(() {});
                },
              ),
              const SizedBox(height: 12),
              _PlanCard(
                title: 'Family',
                price: '₦13,500 / month after beta',
                features: const [
                  'Everything in Pro',
                  'Covers up to 5 family members',
                  'Shared alerts across the family',
                ],
                buttonText: 'Try Family free during beta',
                isRecommended: false,
                onSelect: () async {
                  await _entitlementService
                      .purchaseSubscription(SubscriptionTier.family);
                  if (ctx.mounted) Navigator.pop(ctx);
                  setState(() {});
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggleListening() async {
    if (!_listening) {
      try {
        final started = await _detectionService.start();
        if (started) {
          try {
            await _hardwareService.startForegroundService();
          } catch (e) {
            if (kDebugMode) {
              debugPrint('[AURA] Foreground service warning: $e');
            }
          }
        }
        if (mounted) {
          setState(() => _listening = started);
          if (!started) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                    'Microphone permission required for real-time acoustic protection.'),
                backgroundColor: Colors.red,
              ),
            );
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[AURA] Toggle listening error: $e');
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to start acoustic monitor: $e'),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    } else {
      try {
        await _detectionService.stop();
        await _hardwareService.stopForegroundService();
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[AURA] Stop listening error: $e');
        }
      }
      if (mounted) setState(() => _listening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entitlements = _entitlementService.current;
    final active = _active;

    return Scaffold(
      backgroundColor: AuraColors.background,
      appBar: AppBar(
        backgroundColor: AuraColors.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 20,
        title: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: _listening
                      ? [Colors.white, AuraColors.cyan]
                      : [AuraColors.onSurfaceVariant, AuraColors.surfaceHighest],
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'AURA',
              style: TextStyle(
                color: AuraColors.onSurface,
                fontWeight: FontWeight.w800,
                fontSize: 20,
                letterSpacing: 1.5,
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Pressable(
              onTap: _showUpgradePaywall,
              child: StatusPill(
                label: switch (entitlements.tier) {
                  SubscriptionTier.free => 'Free',
                  SubscriptionTier.pro => 'Pro',
                  SubscriptionTier.family => 'Family',
                },
                color: entitlements.tier == SubscriptionTier.free
                    ? AuraColors.onSurfaceVariant
                    : AuraColors.amber,
                icon: Icons.star_rounded,
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          // Active Tab Screen
          IndexedStack(
            index: _currentTab,
            children: [
              MonitorTab(
                isListening: _listening,
                isDynamicBackoffActive:
                    _detectionService.detector.isBackoffActive,
                accessibilityEnabled: _accessibilityEnabled,
                batteryOptimizationIgnored: _batteryOptimizationIgnored,
                onToggleListening: _toggleListening,
                contactCount: _contacts.length,
                onInstantSos: () => _beginCountdown(IncidentKind.manualSos),
                onOpenAccessibilitySettings: () async {
                  await _hardwareService.openAccessibilitySettings();
                  await Future<void>.delayed(const Duration(seconds: 1));
                  _initSystemReadiness();
                },
                onRequestIgnoreBattery: () async {
                  await _hardwareService.requestIgnoreBatteryOptimizations();
                  await Future<void>.delayed(const Duration(seconds: 1));
                  _initSystemReadiness();
                },
              ),
              RecentsTab(history: _history),
              MapTab(
                currentPosition: _currentPosition,
                incidents: _history,
                entitlements: entitlements,
                onShowUpgradePaywall: _showUpgradePaywall,
                onTriggerSos: () => _beginCountdown(IncidentKind.manualSos),
                onRequestLocation: () async {
                  final pos = await _locationService.getCurrentPosition();
                  if (mounted && pos != null) {
                    setState(() => _currentPosition = pos);
                  }
                },
              ),
              ProfileTab(
                entitlementService: _entitlementService,
                contacts: _contacts,
                accessibilityEnabled: _accessibilityEnabled,
                batteryOptimizationIgnored: _batteryOptimizationIgnored,
                optInAudioDonation: _optInAudioDonation,
                onAddContact: _attemptAddContact,
                onShowUpgradePaywall: _showUpgradePaywall,
                onToggleAudioDonation: (val) =>
                    setState(() => _optInAudioDonation = val),
                onOpenAccessibilitySettings: () async {
                  await _hardwareService.openAccessibilitySettings();
                  await Future<void>.delayed(const Duration(seconds: 1));
                  _initSystemReadiness();
                },
                onRequestIgnoreBattery: () async {
                  await _hardwareService.requestIgnoreBatteryOptimizations();
                  await Future<void>.delayed(const Duration(seconds: 1));
                  _initSystemReadiness();
                },
                onShowPrivacy: () => _showPrivacy(context),
                onReplayOnboarding: widget.onReplayOnboarding,
                userName: _userName,
                onRemoveContact: (c) {
                  setState(() => _contacts.removeWhere((x) => x.id == c.id));
                  OnboardingStorage.saveContacts(_contacts);
                },
              ),
            ],
          ),

          // High Priority Alert HUD Overlay (When Threat is Active)
          if (active != null)
            ThreatAlertOverlay(
              incident: active,
              remainingSeconds: _remaining,
              onDispatchNow: () => _dispatch(active),
              onCancel: _cancel,
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentTab,
        onDestinationSelected: (idx) async {
          setState(() => _currentTab = idx);
          if (idx == 2 && _currentPosition == null) {
            final pos = await _locationService.getCurrentPosition();
            if (mounted && pos != null) {
              setState(() => _currentPosition = pos);
            }
          }
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.history_rounded),
            label: 'Activity',
          ),
          NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map_rounded),
            label: 'Map',
          ),
          NavigationDestination(
            icon: Icon(Icons.group_outlined),
            selectedIcon: Icon(Icons.group_rounded),
            label: 'Circle',
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.title,
    required this.price,
    required this.features,
    required this.buttonText,
    required this.isRecommended,
    required this.onSelect,
  });

  final String title;
  final String price;
  final List<String> features;
  final String buttonText;
  final bool isRecommended;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    return AuraCard(
      color: AuraColors.surfaceHigh,
      borderColor: isRecommended ? AuraColors.cyan : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: AuraText.title)),
              if (isRecommended)
                const StatusPill(label: 'Popular', color: AuraColors.cyan, icon: Icons.star_rounded),
            ],
          ),
          const SizedBox(height: 4),
          Text(price, style: AuraText.label.copyWith(color: AuraColors.cyan)),
          const SizedBox(height: 12),
          for (final f in features)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.check_circle_rounded, size: 18, color: AuraColors.mint),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(f,
                        style: const TextStyle(color: AuraColors.onSurface, fontSize: 14, height: 1.35)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: onSelect,
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 50),
              backgroundColor: isRecommended ? AuraColors.cyan : AuraColors.surfaceHighest,
              foregroundColor: isRecommended ? AuraColors.background : AuraColors.onSurface,
            ),
            child: Text(buttonText, textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }
}

void _showPrivacy(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Text('Your privacy', style: AuraText.title),
              SizedBox(height: 16),
              AuraRow(
                leading: IconBubble(icon: Icons.mic_off_rounded, color: AuraColors.cyan),
                title: 'Nothing is recorded',
                subtitle: 'AURA listens on your phone, about one second at a time, and keeps nothing.',
              ),
              AuraRow(
                leading: IconBubble(icon: Icons.cloud_off_rounded, color: AuraColors.cyan),
                title: 'No audio leaves your phone',
                subtitle: 'Sounds are checked on the device. No audio is uploaded.',
              ),
              AuraRow(
                leading: IconBubble(icon: Icons.place_rounded, color: AuraColors.cyan),
                title: 'Location only in an alert',
                subtitle: 'Your circle gets your location only when an alert is sent.',
              ),
              AuraRow(
                leading: IconBubble(icon: Icons.sms_rounded, color: AuraColors.cyan),
                title: 'Works without internet',
                subtitle: 'Alerts go out as normal texts from your own SIM.',
              ),
            ],
          ),
        ),
      ),
    );
