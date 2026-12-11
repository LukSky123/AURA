import 'package:aura_mobile/screens/onboarding/screen4_calibration.dart';
import 'package:aura_mobile/services/threat_detector_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';

class _FakeDetector extends ThreatDetectorService {
  _FakeDetector({this.error});

  final Object? error;
  int initCalls = 0;

  @override
  Future<void> initialize({
    String modelPath = 'assets/models/aura_model.tflite',
  }) async {
    initCalls++;
    if (error != null) throw error!;
  }
}

Widget _host(Screen4Calibration screen) =>
    MaterialApp(home: Scaffold(body: screen));

void main() {
  testWidgets('enables continue after permission + model init succeed',
      (tester) async {
    final detector = _FakeDetector();
    var next = 0;
    await tester.pumpWidget(_host(Screen4Calibration(
      onNext: () => next++,
      detectorFactory: () => detector,
      requestMicPermission: () async => PermissionStatus.granted,
    )));
    await tester.pump();
    await tester.pump();

    expect(detector.initCalls, 1);
    expect(find.text('Microphone Calibrated'), findsOneWidget);
    await tester.tap(find.text('CONTINUE TO THREAT DRILL'));
    expect(next, 1);
  });

  testWidgets('surfaces model init errors immediately with retry',
      (tester) async {
    final detector =
        _FakeDetector(error: StateError('Unable to create interpreter'));
    await tester.pumpWidget(_host(Screen4Calibration(
      onNext: () {},
      detectorFactory: () => detector,
      requestMicPermission: () async => PermissionStatus.granted,
    )));
    await tester.pump();
    await tester.pump();

    expect(find.text('Calibration Failed'), findsOneWidget);
    expect(find.textContaining('Unable to create interpreter'), findsOneWidget);
    expect(find.text('RETRY CALIBRATION'), findsOneWidget);

    await tester.tap(find.text('RETRY CALIBRATION'));
    await tester.pump();
    await tester.pump();
    expect(detector.initCalls, 2);
  });

  testWidgets('stops before loading the model when mic is denied',
      (tester) async {
    final detector = _FakeDetector();
    await tester.pumpWidget(_host(Screen4Calibration(
      onNext: () {},
      detectorFactory: () => detector,
      requestMicPermission: () async => PermissionStatus.denied,
    )));
    await tester.pump();
    await tester.pump();

    expect(detector.initCalls, 0);
    expect(find.textContaining('Microphone access was denied'), findsOneWidget);
    expect(find.text('Continue without acoustic detection'), findsOneWidget);
  });
}
