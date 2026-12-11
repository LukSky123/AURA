import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../services/threat_detector_service.dart';
import '../../theme/aura_theme.dart';

/// Requests (if needed) and returns the microphone permission status.
typedef MicPermissionRequester = Future<PermissionStatus> Function();

Future<PermissionStatus> _defaultMicPermission() async {
  var status = await Permission.microphone.status;
  if (!status.isGranted) {
    status = await Permission.microphone.request();
  }
  return status;
}

enum _StepState { pending, running, ok, failed }

/// Onboarding step 4: verifies the real detection stack instead of a timer.
///
/// 1. Checks/requests microphone permission.
/// 2. Loads the bundled TFLite model via [ThreatDetectorService.initialize]
///    (resize to 15600 samples + allocateTensors).
///
/// Any failure is shown immediately with the underlying error and a retry.
class Screen4Calibration extends StatefulWidget {
  const Screen4Calibration({
    super.key,
    required this.onNext,
    this.detectorFactory,
    this.requestMicPermission,
  });

  final VoidCallback onNext;

  /// Test hook; defaults to a fresh [ThreatDetectorService].
  final ThreatDetectorService Function()? detectorFactory;

  /// Test hook; defaults to permission_handler.
  final MicPermissionRequester? requestMicPermission;

  @override
  State<Screen4Calibration> createState() => _Screen4CalibrationState();
}

class _Screen4CalibrationState extends State<Screen4Calibration>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  ThreatDetectorService? _detector;

  _StepState _micStep = _StepState.pending;
  _StepState _modelStep = _StepState.pending;
  String? _error;
  bool _micPermanentlyDenied = false;
  bool _running = false;

  bool get _isCalibrated =>
      _micStep == _StepState.ok && _modelStep == _StepState.ok;
  bool get _hasFailed =>
      _micStep == _StepState.failed || _modelStep == _StepState.failed;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat();
    WidgetsBinding.instance.addPostFrameCallback((_) => _runCalibration());
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _detector?.dispose();
    super.dispose();
  }

  Future<void> _runCalibration() async {
    if (_running || !mounted) return;
    setState(() {
      _running = true;
      _error = null;
      _micPermanentlyDenied = false;
      _micStep = _StepState.running;
      _modelStep = _StepState.pending;
    });

    // 1. Microphone permission
    try {
      final status =
          await (widget.requestMicPermission ?? _defaultMicPermission)();
      if (!mounted) return;
      if (!status.isGranted) {
        setState(() {
          _micStep = _StepState.failed;
          _micPermanentlyDenied = status.isPermanentlyDenied;
          _error = status.isPermanentlyDenied
              ? 'Microphone access is permanently denied. Enable it in system settings so AURA can listen for threats.'
              : 'Microphone access was denied. AURA needs it to detect gunshots, glass breaks and explosions.';
          _running = false;
        });
        return;
      }
      setState(() {
        _micStep = _StepState.ok;
        _modelStep = _StepState.running;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _micStep = _StepState.failed;
        _error = 'Could not check microphone permission: $e';
        _running = false;
      });
      return;
    }

    // 2. Load TFLite model and allocate tensors
    try {
      _detector?.dispose();
      final detector = (widget.detectorFactory ?? ThreatDetectorService.new)();
      _detector = detector;
      await detector.initialize();
      if (!mounted) return;
      setState(() {
        _modelStep = _StepState.ok;
        _running = false;
      });
    } catch (e) {
      debugPrint('[Calibration] Threat detector init failed: $e');
      if (!mounted) return;
      setState(() {
        _modelStep = _StepState.failed;
        _error = 'Acoustic model failed to load: $e';
        _running = false;
      });
    }
  }

  String get _title {
    if (_isCalibrated) return 'Microphone Calibrated';
    if (_hasFailed) return 'Calibration Failed';
    return 'Acoustic Calibration';
  }

  String get _statusMessage {
    if (_isCalibrated) {
      return 'Microphone access granted and on-device threat model loaded '
          '(${ThreatDetectorService.inputSampleLength}-sample 16 kHz window).';
    }
    if (_hasFailed) return _error ?? 'Calibration failed.';
    if (_micStep == _StepState.running) return 'Checking microphone access…';
    return 'Loading on-device acoustic threat model…';
  }

  @override
  Widget build(BuildContext context) {
    final accent = _isCalibrated
        ? Colors.greenAccent
        : _hasFailed
            ? AuraColors.crimson
            : AuraColors.cyan;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 200,
                        height: 200,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            if (_running)
                              AnimatedBuilder(
                                animation: _pulseController,
                                builder: (context, child) {
                                  final v = _pulseController.value;
                                  return Container(
                                    width: 130 + (v * 60),
                                    height: 130 + (v * 60),
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: AuraColors.cyan.withValues(
                                          alpha: (1.0 - v).clamp(0.0, 0.6),
                                        ),
                                        width: 2,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            Container(
                              width: 130,
                              height: 130,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AuraColors.surface,
                                border: Border.all(
                                  color: accent.withValues(alpha: 0.7),
                                  width: 2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: accent.withValues(alpha: 0.3),
                                    blurRadius: 24,
                                    spreadRadius: 2,
                                  ),
                                ],
                              ),
                              child: Icon(
                                _isCalibrated
                                    ? Icons.verified_rounded
                                    : _hasFailed
                                        ? Icons.error_outline_rounded
                                        : Icons.graphic_eq_rounded,
                                color: accent,
                                size: 48,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 28),
                      Text(
                        _title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          _statusMessage,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _hasFailed
                                ? Colors.redAccent.shade100
                                : AuraColors.onSurfaceVariant,
                            fontSize: 13,
                            height: 1.4,
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      _StepRow(label: 'Microphone permission', state: _micStep),
                      const SizedBox(height: 8),
                      _StepRow(
                        label: 'On-device threat model (TFLite)',
                        state: _modelStep,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_hasFailed) ...[
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _running
                      ? null
                      : (_micPermanentlyDenied
                          ? () async {
                              await openAppSettings();
                            }
                          : _runCalibration),
                  icon: Icon(
                    _micPermanentlyDenied
                        ? Icons.settings_rounded
                        : Icons.refresh_rounded,
                    size: 18,
                  ),
                  label: Text(
                    _micPermanentlyDenied ? 'OPEN SETTINGS' : 'RETRY CALIBRATION',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      letterSpacing: 1.0,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 50),
                    backgroundColor: AuraColors.cyan,
                    foregroundColor: AuraColors.background,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
              if (_micPermanentlyDenied)
                TextButton(
                  onPressed: _running ? null : _runCalibration,
                  child: const Text('I enabled it — retry'),
                ),
              TextButton(
                onPressed: widget.onNext,
                child: const Text(
                  'Continue without acoustic detection',
                  style: TextStyle(color: AuraColors.onSurfaceVariant),
                ),
              ),
            ] else
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isCalibrated ? widget.onNext : null,
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 50),
                    backgroundColor: AuraColors.cyan,
                    foregroundColor: AuraColors.background,
                    disabledBackgroundColor: AuraColors.surfaceHigh,
                    disabledForegroundColor: Colors.white24,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  child: const Text(
                    'CONTINUE TO THREAT DRILL',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.label, required this.state});

  final String label;
  final _StepState state;

  @override
  Widget build(BuildContext context) {
    final Widget leading;
    switch (state) {
      case _StepState.pending:
        leading = const Icon(Icons.radio_button_unchecked,
            color: Colors.white24, size: 18);
      case _StepState.running:
        leading = const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
      case _StepState.ok:
        leading = const Icon(Icons.check_circle_rounded,
            color: Colors.greenAccent, size: 18);
      case _StepState.failed:
        leading = const Icon(Icons.cancel_rounded,
            color: AuraColors.crimson, size: 18);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AuraColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          leading,
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
