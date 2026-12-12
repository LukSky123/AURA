import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import '../domain.dart';

/// Outcome of sending emergency SMS from the device's own SIM.
///
/// A target counts as [sent] only after the carrier confirmed it (native
/// sent-status RESULT_OK), not merely when it was handed to Android.
class SmsSendReport {
  const SmsSendReport({
    this.sent = const [],
    this.failed = const [],
    this.permissionDenied = false,
  });

  final List<FallbackSmsTarget> sent;
  final List<FallbackSmsTarget> failed;
  final bool permissionDenied;

  bool get allSent => !permissionDenied && failed.isEmpty;
  bool get anySent => sent.isNotEmpty;
}

abstract class SimSmsService {
  Future<SmsSendReport> sendLocalSms({
    required List<FallbackSmsTarget> targets,
  });
}

/// Sends one SMS and completes with true only on carrier confirmation.
typedef SmsSender = Future<bool> Function(FallbackSmsTarget target);

/// Returns true when SEND_SMS is granted (requesting it if needed).
typedef SmsPermissionCheck = Future<bool> Function();

class DefaultSimSmsService implements SimSmsService {
  DefaultSimSmsService({
    SmsSender? sender,
    SmsPermissionCheck? ensurePermission,
    this.maxAttempts = 2,
    this.retryDelay = const Duration(seconds: 3),
  })  : _sender = sender ?? _nativeSend,
        _ensurePermission = ensurePermission ?? _defaultPermission;

  static const MethodChannel _nativeChannel =
      MethodChannel('com.aura.safety/native_controls');

  final SmsSender _sender;
  final SmsPermissionCheck _ensurePermission;
  final int maxAttempts;
  final Duration retryDelay;

  static Future<bool> _defaultPermission() async {
    var status = await Permission.sms.status;
    if (!status.isGranted) status = await Permission.sms.request();
    return status.isGranted;
  }

  static Future<bool> _nativeSend(FallbackSmsTarget target) async {
    final ok = await _nativeChannel.invokeMethod<bool>('sendDirectSms', {
      'phoneNumber': target.phone,
      'message': target.message,
    });
    return ok == true;
  }

  @override
  Future<SmsSendReport> sendLocalSms({
    required List<FallbackSmsTarget> targets,
  }) async {
    final valid = targets.where((t) => t.phone.trim().isNotEmpty).toList();
    if (valid.isEmpty) return const SmsSendReport();

    if (!await _ensurePermission()) {
      debugPrint('[SIM SMS] SEND_SMS permission denied; cannot send.');
      return SmsSendReport(failed: valid, permissionDenied: true);
    }

    final sent = <FallbackSmsTarget>[];
    var pending = valid;
    for (var attempt = 1; attempt <= maxAttempts && pending.isNotEmpty; attempt++) {
      if (attempt > 1) await Future<void>.delayed(retryDelay);
      // Send to every contact in parallel so one slow carrier confirmation
      // never delays the others.
      final results = await Future.wait(pending.map(_trySend));
      final stillFailing = <FallbackSmsTarget>[];
      for (var i = 0; i < pending.length; i++) {
        (results[i] ? sent : stillFailing).add(pending[i]);
      }
      pending = stillFailing;
      if (pending.isNotEmpty) {
        debugPrint(
          '[SIM SMS] Attempt $attempt: ${pending.length} of ${valid.length} not confirmed by carrier.',
        );
      }
    }
    return SmsSendReport(sent: sent, failed: pending);
  }

  Future<bool> _trySend(FallbackSmsTarget target) async {
    try {
      return await _sender(target);
    } catch (e) {
      debugPrint('[SIM SMS] Send to ${target.phone} failed: $e');
      return false;
    }
  }
}
