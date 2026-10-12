import 'package:aura_mobile/domain.dart';
import 'package:aura_mobile/screens/map_tab.dart';
import 'package:aura_mobile/services/smart_routing_service.dart';
import 'package:flutter/material.dart';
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
        originLat: 6.5244,
        originLng: 3.3792,
        incidents: incidents,
        now: now,
        includeAmbientZonesIfSparse: false,
      );

      expect(zones.length, equals(1));
      expect(zones.first.id, equals('inc_1'));
      expect(zones.first.radiusMeters, equals(400.0));
      expect(zones.first.decayWeight, greaterThan(0.9));
    });

    test('getSafeHavensNear returns sorted 24/7 Police & Hospital Safe Havens', () {
      final havens = routingService.getSafeHavensNear(
        lat: 6.5244,
        lng: 3.3792,
      );

      expect(havens, isNotEmpty);
      expect(havens.first.distanceKm, isNotNull);
      for (int i = 0; i < havens.length - 1; i++) {
        expect(
          havens[i].distanceKm! <= havens[i + 1].distanceKm!,
          isTrue,
        );
      }
    });

    test('calculateRoutes produces Safest Route (0 threats) and Fastest Route', () {
      final zones = routingService.buildDangerZones(
        originLat: 6.5244,
        originLng: 3.3792,
        incidents: const [],
      );

      final routes = routingService.calculateRoutes(
        originLat: 6.5244,
        originLng: 3.3792,
        destLat: 6.5354,
        destLng: 3.3864,
        dangerZones: zones,
      );

      expect(routes.length, equals(2));
      final safest = routes.firstWhere((r) => r.isSafest);
      final fastest = routes.firstWhere((r) => !r.isSafest);

      expect(safest.title, equals('Safest Route'));
      expect(safest.threatCount, equals(0));
      expect(safest.extraMinutes, greaterThanOrEqualTo(2));
      expect(safest.estimatedMinutes, greaterThan(fastest.estimatedMinutes));
      expect(fastest.title, equals('Fastest Route'));
      expect(fastest.threatCount, greaterThanOrEqualTo(1));
    });
  });

  group('Phase 6 - MapTab Tactical UI Widget Tests', () {
    testWidgets('Renders search capsule, route comparison drawer, and starts navigation HUD',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MapTab(
              currentPosition: null,
              incidents: const [],
              onRequestLocation: () async {},
            ),
          ),
        ),
      );

      await tester.pump();

      expect(find.text('Ask and plan your routes...'), findsOneWidget);
      expect(find.text('Safest Route'), findsOneWidget);
      expect(find.text('Fastest Route'), findsOneWidget);
      expect(find.text('Begin Navigation'), findsOneWidget);

      // Tap Begin Navigation to transition to Active Navigation HUD + Smart Transit Watch
      await tester.tap(find.text('Begin Navigation'));
      await tester.pump();

      expect(find.text('Smart Transit Watch'), findsOneWidget);
      expect(find.text('Arrived Safely'), findsOneWidget);
    });
  });
}
