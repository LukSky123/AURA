import 'package:aura_mobile/domain.dart';
import 'package:aura_mobile/services/sim_sms_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _a = FallbackSmsTarget(phone: '08011111111', message: 'help A');
const _b = FallbackSmsTarget(phone: '08022222222', message: 'help B');

void main() {
  test('all contacts confirmed by carrier -> allSent', () async {
    final service = DefaultSimSmsService(
      sender: (_) async => true,
      ensurePermission: () async => true,
      retryDelay: Duration.zero,
    );
    final report = await service.sendLocalSms(targets: const [_a, _b]);
    expect(report.allSent, isTrue);
    expect(report.sent.length, 2);
  });

  test('a carrier failure is retried once, then reported as failed',
      () async {
    final attempts = <String, int>{};
    final service = DefaultSimSmsService(
      sender: (t) async {
        attempts[t.phone] = (attempts[t.phone] ?? 0) + 1;
        if (t.phone == _b.phone) throw Exception('RESULT_ERROR_GENERIC_FAILURE');
        return true;
      },
      ensurePermission: () async => true,
      retryDelay: Duration.zero,
    );
    final report = await service.sendLocalSms(targets: const [_a, _b]);

    expect(attempts[_a.phone], 1);
    expect(attempts[_b.phone], 2);
    expect(report.allSent, isFalse);
    expect(report.anySent, isTrue);
    expect(report.failed.single.phone, _b.phone);
  });

  test('a transient failure that succeeds on retry counts as sent', () async {
    var calls = 0;
    final service = DefaultSimSmsService(
      sender: (_) async => ++calls > 1,
      ensurePermission: () async => true,
      retryDelay: Duration.zero,
    );
    final report = await service.sendLocalSms(targets: const [_a]);
    expect(report.allSent, isTrue);
    expect(calls, 2);
  });

  test('denied SMS permission sends nothing and flags it', () async {
    var calls = 0;
    final service = DefaultSimSmsService(
      sender: (_) async {
        calls++;
        return true;
      },
      ensurePermission: () async => false,
    );
    final report = await service.sendLocalSms(targets: const [_a, _b]);
    expect(calls, 0);
    expect(report.permissionDenied, isTrue);
    expect(report.failed.length, 2);
    expect(report.allSent, isFalse);
  });
}
