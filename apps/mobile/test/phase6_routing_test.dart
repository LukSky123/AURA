import 'package:aura_mobile/domain.dart';
import 'package:aura_mobile/screens/map_tab.dart';
import 'package:aura_mobile/services/smart_routing_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const routingService = SmartRoutingService();

  group('Phase 6 - SmartRoutingService Unit Tests', () {
    test('30-day crime risk decay calculates expected weights', () {
      final now = DateTime.utc(2026, 10, 12, 12, 0);

      final freshWeight = routingService.computeDecayWeight(now, now: now);
      expect(freshWeight, equals(1.0));

      final fifteenDaysAgo = now.subtract(const Duration(days: 15));
      final halfWeight = routingService.computeDecayWeight(
        fifteenDaysAgo,
        now: now,
      );
      expect(halfWeight, closeTo(0.5, 0.02));

      final expired = now.subtract(const Duration(days: 31));
      final expiredWeight = routingService.computeDecayWeight(
        expired,
        now: now,
      );
      expect(expiredWeight, equals(0.0));
    });

    test('buildDangerZones excludes cancelled and >30-day expired incidents', () {
      final now = DateTime.utc(2026, 10, 12, 12, 0);
      final incidents = [
        Incident(
          id: 'inc_1',
          kind: IncidentKind.gunshot,
          status: IncidentStatus.dispatched,
          createdAt: now.subtract(const Duration(days: 2)),
          latitude: 6.5250,
          longitude: 3.3800,
        ),
        Incident(
          id: 'inc_cancelled',
          kind: IncidentKind.explosion,
          status: IncidentStatus.cancelled,
          createdAt: now.subtract(const Duration(hours: 2)),
          latitude: 6.5260,
          longitude: 3.3810,
        ),
        Incident(
          id: 'inc_expired',
          kind: IncidentKind.glassBreak,
          status: IncidentStatus.resolved,
          createdAt: now.subtract(const Duration(days: 40)),
          latitude: 6.5270,
          longitude: 3.3820,
        ),
      ];

      final zones = routingService.buildDangerZones(
        incidents: incidents,
        now: now,
      );

      expect(zones.length, equals(1));
      expect(zones.first.id, equals('inc_1'));
      expect(zones.first.radiusMeters, equals(400.0));
      expect(zones.first.decayWeight, greaterThan(0.9));
    });

    test('buildDangerZones never synthesizes zones when history is empty', () {
      final zones = routingService.buildDangerZones(incidents: const []);
      expect(zones, isEmpty);
    });

    test('getSafeHavensNear returns no placeholder havens and sorts supplied ones', () {
      expect(
        routingService.getSafeHavensNear(lat: 6.5244, lng: 3.3792),
        isEmpty,
      );

      final havens = routingService.getSafeHavensNear(
        lat: 0,
        lng: 0,
        havens: const [
          SafeHaven(
            id: 'far',
            name: 'Far',
            type: SafeHavenType.police,
            latitude: 0.05,
            longitude: 0,
            address: 'a',
          ),
          SafeHaven(
            id: 'near',
            name: 'Near',
            type: SafeHavenType.hospital,
            latitude: 0.01,
            longitude: 0,
            address: 'b',
          ),
        ],
      );
      expect(havens.map((h) => h.id), ['near', 'far']);
      expect(havens.first.distanceKm, closeTo(1.11, 0.01));
    });

    test('calculateRoutes reports real intersections only', () {
      final now = DateTime.now().toUtc();
      final onPath = routingService.buildDangerZones(
        now: now,
        incidents: [
          Incident(
            id: 'mid',
            kind: IncidentKind.gunshot,
            status: IncidentStatus.dispatched,
            createdAt: now.subtract(const Duration(hours: 1)),
            latitude: 6.5299,
            longitude: 3.3828,
          ),
        ],
      );

      final routes = routingService.calculateRoutes(
        originLat: 6.5244,
        originLng: 3.3792,
        destLat: 6.5354,
        destLng: 3.3864,
        dangerZones: onPath,
      );
      final safest = routes.firstWhere((r) => r.isSafest);
      final fastest = routes.firstWhere((r) => !r.isSafest);
      expect(safest.threatCount, equals(0));
      expect(safest.estimatedMinutes, greaterThan(fastest.estimatedMinutes));
      expect(fastest.threatCount, equals(1));

      final clear = routingService.calculateRoutes(
        originLat: 6.5244,
        originLng: 3.3792,
        destLat: 6.5354,
        destLng: 3.3864,
        dangerZones: const [],
      );
      expect(clear.firstWhere((r) => !r.isSafest).threatCount, equals(0));
    });
  });

  group('Phase 6 - MapTab live GPS widget tests', () {
    Position fix() => Position(
          latitude: 51.507351,
          longitude: -0.127758,
          timestamp: DateTime.now(),
          accuracy: 12,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        );

    testWidgets('requests location automatically when no fix is available',
        (tester) async {
      var requests = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MapTab(
              currentPosition: null,
              incidents: const [],
              connectivityCheck: () async => true,
              havenLoader: _noHavens,
              onRequestLocation: () async => requests++,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(requests, 1);
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.text('GPS position unavailable'), findsOneWidget);
      expect(find.text('Retry GPS'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('centres on real GPS, shows offline badge, draws no routes',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MapTab(
              currentPosition: fix(),
              incidents: const [],
              connectivityCheck: () async => false,
              havenLoader: _noHavens,
              onRequestLocation: () async {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('OFFLINE MODE • Live GPS Lock Active'), findsOneWidget);
      expect(find.text('51.507351, -0.127758'), findsOneWidget);
      expect(find.text('Accuracy ±12 m'), findsOneWidget);
      expect(find.byType(PolylineLayer), findsNothing);
      for (final fake in ['LUTH', 'Surulere', 'Gbagada', 'Lagos']) {
        expect(find.textContaining(fake), findsNothing);
      }

      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      expect(map.options.initialCenter.latitude, 51.507351);
      expect(map.options.initialCenter.longitude, -0.127758);

      // Dispose to cancel the periodic connectivity timer.
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}

Future<({List<SafeHaven> havens, bool fromCache})> _noHavens(
        double lat, double lng) async =>
    (havens: const <SafeHaven>[], fromCache: false);
