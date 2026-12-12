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
    if (mounted) {
      setState(() {
        _hasCompletedOnboarding = completed;
        _contacts = contacts;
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

  @override
  void initState() {
    super.initState();
    _contacts = widget.initialContacts != null && widget.initialContacts!.isNotEmpty
        ? List.from(widget.initialContacts!)
        : [
            const TrustedContact(id: 'c1', name: 'Mum', phone: '+2348011112222'),
            const TrustedContact(id: 'c2', name: 'Brother', phone: '+2348033334444'),
          ];

    if (widget.initialTier != null && widget.initialTier != SubscriptionTier.free) {
      _entitlementService.purchaseSubscription(widget.initialTier!);
    }
    _initSystemReadiness();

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

  Future<void> _beginCountdown(IncidentKind kind,
      {double? confidence, bool immediate = false}) async {
    if (_active != null && !immediate) return;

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

  Future<void> _dispatch(Incident incident) async {
    final entitlements = _entitlementService.current;
    final bool useCloudSms = entitlements.canSendCloudSms;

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

    final dispatched = incident.copyWith(
      status: IncidentStatus.dispatched,
      smsDispatchMode: useCloudSms
          ? SmsDispatchMode.cloudTermii
          : SmsDispatchMode.fallbackToLocalSim,
      fallbackTargets: useCloudSms
          ? []
          : _contacts
              .map((c) => FallbackSmsTarget(
                    phone: c.phone,
                    message:
                        'Hi ${c.name.isNotEmpty ? c.name : "there"}, $userName is in trouble, here is their location: $locStr. Sent from AURA AI',
                  ))
              .toList(),
      latitude: lat,
      longitude: lng,
    );

    final dispatchResult = await _repository.dispatch(dispatched);
    final builtTargets = _contacts
        .map(
          (c) => FallbackSmsTarget(
            phone: c.phone,
            message:
                'Hi ${c.name.isNotEmpty ? c.name : "there"}, $userName is in trouble, here is their location: $locStr. Sent from AURA AI',
          ),
        )
        .toList();
    final effectiveTargets = dispatchResult.fallbackTargets.isNotEmpty
        ? dispatchResult.fallbackTargets
        : (dispatched.fallbackTargets.isNotEmpty
            ? dispatched.fallbackTargets
            : builtTargets);

    // Dispatch direct carrier SMS silently via Android SmsManager.
    // ONLY fall back to launching the native SMS app if silent dispatch fails.
    bool silentSmsSent = false;
    if (dispatchResult.mode == SmsDispatchMode.fallbackToLocalSim &&
        effectiveTargets.isNotEmpty) {
      silentSmsSent = await _simSmsService.sendLocalSms(
        targets: effectiveTargets,
      );
      if (!silentSmsSent && _contacts.isNotEmpty) {
        final primary = _contacts.first;
        await _hardwareService.openSmsDraft(
          phone: primary.phone,
          message: effectiveTargets.first.message,
        );
      }
    }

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
      _history.insert(0, dispatchResult.incident);
      _active = null;
      _remaining = 0;
    });

    if (dispatchResult.mode == SmsDispatchMode.fallbackToLocalSim) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            silentSmsSent
                ? (dispatchResult.isQueuedOffline
                    ? 'Device offline. Emergency SMS with live GPS coordinates dispatched silently to your trusted contacts.'
                    : 'Emergency SMS with live GPS coordinates dispatched silently to your trusted contacts.')
                : 'Background carrier SMS unavailable (check SMS permission & SIM). Draft prepared in Messages.',
          ),
          backgroundColor:
              silentSmsSent ? Colors.green.shade700 : Colors.orange,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Emergency SMS with live GPS coordinates dispatched silently via AURA Cloud.',
          ),
          backgroundColor: Colors.green.shade700,
        ),
      );
    }
  }

  Future<void> _cancel() async {
    final active = _active;
    if (active == null) return;
    _timer?.cancel();
    _incidentSyncSubscription?.cancel();
    await _locationService.stopTracking();
    _locationSubscription?.cancel();
    await _repository.cancel(active.id, reason: 'false_alarm');
    _detectionService.recordFalseAlarm();
    setState(() {
      _history.insert(0, active.copyWith(status: IncidentStatus.cancelled));
      _active = null;
      _remaining = 0;
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _optInAudioDonation
                ? 'Alert cancelled. Threat sensitivity backed off to 95% for 15m. 3s encrypted sample contributed.'
                : 'Alert cancelled. Threat sensitivity backed off to 95% for 15 minutes.',
          ),
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  void _onModelPrediction(IncidentKind kind, double probability) {
    if (probability >= _dispatchThreshold) {
      _beginCountdown(kind, confidence: probability);
    }
  }

  void _attemptAddContact() {
    if (!_entitlementService.canAddContact(_contacts.length)) {
      _showUpgradePaywall(
        reason:
            'AURA Free tier supports at most 2 emergency contacts. Upgrade to AURA Pro or Family to add up to 5 contacts with unlimited automated cloud SMS.',
      );
    } else {
      _showAddContactDialog();
    }
  }

  void _showAddContactDialog() {
    final nameController = TextEditingController();
    final phoneController = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AuraColors.surface,
        title: const Text('Add Trusted Contact', style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(labelText: 'Contact Name'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: phoneController,
              decoration: const InputDecoration(labelText: 'Phone (+234...)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (nameController.text.trim().isNotEmpty &&
                  phoneController.text.trim().isNotEmpty) {
                final contact = TrustedContact(
                  id: const Uuid().v4(),
                  name: nameController.text.trim(),
                  phone: phoneController.text.trim(),
                );
                setState(() {
                  _contacts.add(contact);
                });
                OnboardingStorage.saveContacts(_contacts);
                Navigator.pop(ctx);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _showUpgradePaywall({String? reason}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AuraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Upgrade AURA Safety',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              if (reason != null) ...[
                const SizedBox(height: 8),
                Text(reason,
                    style: const TextStyle(color: AuraColors.crimson, fontSize: 13)),
              ],
              const SizedBox(height: 16),
              _PlanCard(
                title: 'AURA Pro',
                price: '₦4,000 / month (or ₦36,000 / yr)',
                features: const [
                  '5 enabled emergency contacts',
                  'Unlimited Termii cloud SMS dispatch',
                  'Smart safety routing with 30-day crime risk decay',
                  '45-minute transit watch timer',
                  'Priority background persistence',
                ],
                buttonText: 'Upgrade to Pro',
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
                title: 'AURA Family',
                price: '₦13,500 / month (or ₦120,000 / yr)',
                features: const [
                  'Covers up to 5 linked family accounts',
                  'All AURA Pro features for everyone',
                  'Circle sirens (push triggers across circle phones)',
                  'Shared family transit timers',
                ],
                buttonText: 'Get Family Protection',
                isRecommended: false,
                onSelect: () async {
                  await _entitlementService
                      .purchaseSubscription(SubscriptionTier.family);
                  if (ctx.mounted) Navigator.pop(ctx);
                  setState(() {});
                },
              ),
              const SizedBox(height: 16),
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
        elevation: 0,
        leading: Padding(
          padding: const EdgeInsets.only(left: 16),
          child: Icon(
            Icons.security_rounded,
            color: _listening ? AuraColors.cyan : AuraColors.onSurfaceVariant,
            size: 24,
          ),
        ),
        title: Column(
          children: [
            const Text(
              'AURA',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: 18,
                letterSpacing: 2.0,
              ),
            ),
            const SizedBox(height: 3),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AuraColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: (_listening ? AuraColors.cyan : Colors.grey)
                      .withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _listening ? AuraColors.cyan : Colors.grey,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _listening ? 'Active • Monitoring' : 'Standby • Paused',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _listening
                            ? AuraColors.cyan
                            : AuraColors.onSurfaceVariant,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: InkWell(
              onTap: _showUpgradePaywall,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AuraColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: entitlements.tier == SubscriptionTier.free
                        ? Colors.white12
                        : AuraColors.cyan.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.star_rounded,
                      color: entitlements.tier == SubscriptionTier.free
                          ? Colors.grey
                          : Colors.amber,
                      size: 16,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      entitlements.tier.name.toUpperCase(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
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
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: AuraColors.surface.withValues(alpha: 0.95),
          border: Border(
            top: BorderSide(color: Colors.white.withValues(alpha: 0.08), width: 1),
          ),
        ),
        child: NavigationBar(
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
          backgroundColor: Colors.transparent,
          indicatorColor: AuraColors.cyan.withValues(alpha: 0.15),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.graphic_eq_rounded, color: AuraColors.onSurfaceVariant),
              selectedIcon: Icon(Icons.graphic_eq_rounded, color: AuraColors.cyan),
              label: 'Monitor',
            ),
            NavigationDestination(
              icon: Icon(Icons.history_rounded, color: AuraColors.onSurfaceVariant),
              selectedIcon: Icon(Icons.history_rounded, color: AuraColors.cyan),
              label: 'Recents',
            ),
            NavigationDestination(
              icon: Icon(Icons.map_outlined, color: AuraColors.onSurfaceVariant),
              selectedIcon: Icon(Icons.map_rounded, color: AuraColors.cyan),
              label: 'Map',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline_rounded, color: AuraColors.onSurfaceVariant),
              selectedIcon: Icon(Icons.person_rounded, color: AuraColors.cyan),
              label: 'Profile',
            ),
          ],
        ),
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
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AuraColors.surfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isRecommended ? AuraColors.cyan : Colors.white12,
          width: isRecommended ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              if (isRecommended) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AuraColors.cyan,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'POPULAR',
                    style: TextStyle(
                      color: AuraColors.background,
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Text(
            price,
            style: const TextStyle(
              color: AuraColors.cyan,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 12),
          for (final f in features)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_rounded,
                      size: 14, color: AuraColors.cyan),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      f,
                      style: const TextStyle(
                        color: AuraColors.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onSelect,
              style: FilledButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
                padding:
                    const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                backgroundColor:
                    isRecommended ? AuraColors.cyan : AuraColors.surface,
                foregroundColor:
                    isRecommended ? AuraColors.background : Colors.white,
              ),
              child: Text(buttonText, textAlign: TextAlign.center),
            ),
          ),
        ],
      ),
    );
  }
}

void _showPrivacy(BuildContext context) => showAboutDialog(
      context: context,
      applicationName: 'AURA Privacy Architecture',
      applicationVersion: 'v1.0.0 (Protective Intelligence)',
      children: const [
        Text(
          '1. Microphone stream is analyzed exclusively on-device in volatile RAM; ambient audio is never uploaded or saved.\n'
          '2. High-precision GPS is shared with emergency contacts only during active threat dispatches.\n'
          '3. Offline resilience ensures emergency SMS alerting functions even without cellular data.\n'
          '4. Audio donation is strictly opt-in, encrypted, and isolated to 3-second false-alarm calibration samples.',
          style: TextStyle(fontSize: 12, height: 1.5),
        ),
      ],
    );
