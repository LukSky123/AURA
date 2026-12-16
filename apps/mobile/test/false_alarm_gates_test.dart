import 'dart:typed_data';

import 'package:aura_mobile/domain.dart';
import 'package:aura_mobile/services/threat_detector_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _n = ThreatDetectorService.inputSampleLength;

/// Steady low background noise with an optional sharp impulse.
Float32List _window({double noise = 0.005, double impulse = 0}) {
  final w = Float32List(_n);
  for (var i = 0; i < _n; i++) {
    w[i] = (i.isEven ? noise : -noise);
  }
  if (impulse > 0) {
    for (var i = 7000; i < 7800; i++) {
      w[i] = (i.isEven ? impulse : -impulse);
    }
  }
  return w;
}

// Probabilities in class order: gunshot, glass_break, explosion, neutral.
const _quiet = [0.02, 0.03, 0.01, 0.94];
List<double> _glass(double p) => [0.0, p, 0.0, 1 - p];
List<double> _gun(double p) => [p, 0.0, 0.0, 1 - p];

void main() {
  late ThreatDetectorService d;
  final t0 = DateTime(2026, 12, 15, 10);

  setUp(() {
    d = ThreatDetectorService();
    // Learn a quiet room.
    for (var i = 0; i < 10; i++) {
      d.evaluate(_quiet, _window(), now: t0.add(Duration(milliseconds: 500 * i)));
    }
  });

  DateTime at(int ms) => t0.add(Duration(seconds: 10, milliseconds: ms));

  test('a loud glass sound confirmed by the next window raises an alert', () {
    expect(d.evaluate(_glass(0.96), _window(impulse: 0.5), now: at(0)), isNull);
    final hit = d.evaluate(_glass(0.90), _window(impulse: 0.5), now: at(500));
    expect(hit, isNotNull);
    expect(hit!.kind, IncidentKind.glassBreak);
  });

  test('a single window is never enough', () {
    expect(d.evaluate(_gun(0.99), _window(impulse: 0.6), now: at(0)), isNull);
    expect(d.evaluate(_quiet, _window(), now: at(500)), isNull);
    expect(d.evaluate(_quiet, _window(), now: at(1000)), isNull);
  });

  test('quiet sounds (typing, taps) are ignored even if the model is sure', () {
    expect(d.evaluate(_glass(0.99), _window(impulse: 0.06), now: at(0)), isNull);
    expect(d.evaluate(_glass(0.99), _window(impulse: 0.06), now: at(500)), isNull);
  });

  test('glass needs more certainty than other classes', () {
    expect(d.evaluate(_glass(0.85), _window(impulse: 0.5), now: at(0)), isNull);
    expect(d.evaluate(_glass(0.85), _window(impulse: 0.5), now: at(500)), isNull);
    // A gunshot at the same confidence does count.
    expect(d.evaluate(_gun(0.85), _window(impulse: 0.5), now: at(1000)), isNull);
    expect(d.evaluate(_gun(0.85), _window(impulse: 0.5), now: at(1500)), isNotNull);
  });

  test('a steady loud room does not count as a sudden sound', () {
    final loud = ThreatDetectorService();
    for (var i = 0; i < 20; i++) {
      loud.evaluate(_quiet, _window(noise: 0.3), now: t0.add(Duration(milliseconds: 500 * i)));
    }
    expect(loud.evaluate(_glass(0.97), _window(noise: 0.3), now: at(0)), isNull);
    expect(loud.evaluate(_glass(0.97), _window(noise: 0.3), now: at(500)), isNull);
  });
}
