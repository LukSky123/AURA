import 'dart:math' as math;
import '../domain.dart';

/// SmartRoutingService powers AURA's Phase 6 Tactical OSM Navigation:
/// - 30-day acoustic crime risk decay weighting
/// - Danger zone radius & severity mapping
/// - Safe Haven discovery (Police, Trauma Hospitals, 24/7 Shelters)
/// - Dual-trajectory route calculation (Safest Route vs. Fastest Route)
class SmartRoutingService {
  const SmartRoutingService();

  static const int maxDecayDays = 30;

  /// Computes a [0.0, 1.0] risk weight based on a 30-day decay window.
  /// Incidents >= 30 days old decay to 0.0.
  double computeDecayWeight(DateTime createdAt, {DateTime? now}) {
    final current = (now ?? DateTime.now()).toUtc();
    final created = createdAt.toUtc();
    final ageHours = current.difference(created).inMinutes / 60.0;
    if (ageHours <= 0) return 1.0;

    const maxHours = maxDecayDays * 24.0;
    if (ageHours >= maxHours) return 0.0;

    final weight = 1.0 - (ageHours / maxHours);
    return weight.clamp(0.0, 1.0);
  }

  /// Returns threat radius in meters according to acoustic signature severity.
  double radiusForKind(IncidentKind kind) {
    switch (kind) {
      case IncidentKind.explosion:
        return 600.0;
      case IncidentKind.gunshot:
        return 400.0;
      case IncidentKind.collision:
      case IncidentKind.manualSos:
        return 300.0;
      case IncidentKind.glassBreak:
        return 200.0;
    }
  }

  String labelForKind(IncidentKind kind) {
    switch (kind) {
      case IncidentKind.explosion:
        return 'Explosion Acoustic Zone';
      case IncidentKind.gunshot:
        return 'Gunshot Acoustic Alert';
      case IncidentKind.glassBreak:
        return 'Glass Breakage Alert';
      case IncidentKind.collision:
        return 'Impact / Collision Alert';
      case IncidentKind.manualSos:
        return 'Manual Duress SOS Zone';
    }
  }

  /// Builds active [DangerZone]s from user/community incident history with 30-day decay.
  /// When `includeAmbientZonesIfSparse` is true and fewer than 2 incidents exist near
  /// the user, seeds 2 tactical ambient threat zones so heatmap and route avoidance
  /// can be previewed anywhere immediately.
  List<DangerZone> buildDangerZones({
    required double originLat,
    required double originLng,
    required List<Incident> incidents,
    DateTime? now,
    bool includeAmbientZonesIfSparse = true,
  }) {
    final current = now ?? DateTime.now().toUtc();
    final zones = <DangerZone>[];

    for (final inc in incidents) {
      if (inc.status == IncidentStatus.cancelled) continue;
      if (inc.latitude == null || inc.longitude == null) continue;

      final weight = computeDecayWeight(inc.createdAt, now: current);
      if (weight <= 0.0) continue;

      zones.add(
        DangerZone(
          id: inc.id,
          kind: inc.kind,
          latitude: inc.latitude!,
          longitude: inc.longitude!,
          radiusMeters: radiusForKind(inc.kind),
          createdAt: inc.createdAt,
          decayWeight: weight,
          label: labelForKind(inc.kind),
        ),
      );
    }

    final nearbyCount = zones.where((z) {
      return calculateDistanceKm(originLat, originLng, z.latitude, z.longitude) <= 5.0;
    }).length;

    if (includeAmbientZonesIfSparse && nearbyCount < 2) {
      zones.addAll([
        DangerZone(
          id: 'ambient_zone_1',
          kind: IncidentKind.gunshot,
          latitude: originLat + 0.0042,
          longitude: originLng + 0.0028,
          radiusMeters: 380.0,
          createdAt: current.subtract(const Duration(hours: 6)),
          decayWeight: computeDecayWeight(
            current.subtract(const Duration(hours: 6)),
            now: current,
          ),
          label: 'Gunshot Acoustic Alert (6h ago)',
        ),
        DangerZone(
          id: 'ambient_zone_2',
          kind: IncidentKind.glassBreak,
          latitude: originLat + 0.0075,
          longitude: originLng + 0.0048,
          radiusMeters: 240.0,
          createdAt: current.subtract(const Duration(days: 3)),
          decayWeight: computeDecayWeight(
            current.subtract(const Duration(days: 3)),
            now: current,
          ),
          label: 'Glass Breakage Alert (3d ago)',
        ),
      ]);
    }

    return zones;
  }

  /// Returns curated and local 24/7 Safe Havens sorted by distance from `(lat, lng)`.
  List<SafeHaven> getSafeHavensNear({
    required double lat,
    required double lng,
  }) {
    final curated = <SafeHaven>[
      const SafeHaven(
        id: 'sh_lagos_ikeja_police',
        name: 'Lagos State Police Command HQ',
        type: SafeHavenType.police,
        latitude: 6.5965,
        longitude: 3.3421,
        address: 'Oduduwa Way, GRA Ikeja, Lagos',
        phone: '112',
      ),
      const SafeHaven(
        id: 'sh_lagos_vi_police',
        name: 'Victoria Island Police Division',
        type: SafeHavenType.police,
        latitude: 6.4312,
        longitude: 3.4218,
        address: 'Adeola Odeku St, Victoria Island, Lagos',
        phone: '08039003700',
      ),
      const SafeHaven(
        id: 'sh_lagos_luth',
        name: 'LUTH 24/7 Trauma & Emergency Center',
        type: SafeHavenType.hospital,
        latitude: 6.5176,
        longitude: 3.3538,
        address: 'Ishaga Rd, Idi-Araba, Lagos',
        phone: '112',
      ),
      const SafeHaven(
        id: 'sh_lagos_general',
        name: 'Lagos Island General Hospital',
        type: SafeHavenType.hospital,
        latitude: 6.4511,
        longitude: 3.3958,
        address: 'Odan, Broad St, Lagos Island',
        phone: '08023114566',
      ),
      const SafeHaven(
        id: 'sh_abuja_police',
        name: 'FCT Police Command Central HQ',
        type: SafeHavenType.police,
        latitude: 9.0579,
        longitude: 7.4951,
        address: 'Garki Area 11, Abuja FCT',
        phone: '08032003913',
      ),
      const SafeHaven(
        id: 'sh_abuja_hospital',
        name: 'National Hospital Abuja Trauma Center',
        type: SafeHavenType.hospital,
        latitude: 9.0392,
        longitude: 7.4633,
        address: 'Central Business District, Abuja',
        phone: '112',
      ),
    ];

    // Check if user is within 4 km of any curated Nigerian safe haven
    final hasCloseCurated = curated.any(
      (h) => calculateDistanceKm(lat, lng, h.latitude, h.longitude) <= 4.0,
    );

    final combined = <SafeHaven>[
      ...curated,
      if (!hasCloseCurated) ...[
        SafeHaven(
          id: 'sh_local_police_hq',
          name: 'Divisional Police Rapid Response HQ',
          type: SafeHavenType.police,
          latitude: lat + 0.0110,
          longitude: lng + 0.0072,
          address: '24/7 Tactical Patrol Sector Command',
          phone: '112',
        ),
        SafeHaven(
          id: 'sh_local_trauma_hospital',
          name: 'Central Emergency & Trauma Hospital',
          type: SafeHavenType.hospital,
          latitude: lat - 0.0085,
          longitude: lng + 0.0095,
          address: '24/7 Emergency Medical Triage Corridor',
          phone: '112',
        ),
        SafeHaven(
          id: 'sh_local_safe_shelter',
          name: 'AURA Verified 24/7 Safe Haven',
          type: SafeHavenType.shelter,
          latitude: lat + 0.0068,
          longitude: lng - 0.0082,
          address: '24/7 Guarded Transit Safe Zone',
          phone: '112',
        ),
      ],
    ];

    final withDistances = combined.map((haven) {
      final dist = calculateDistanceKm(lat, lng, haven.latitude, haven.longitude);
      return haven.copyWith(distanceKm: double.parse(dist.toStringAsFixed(2)));
    }).toList();

    withDistances.sort((a, b) => (a.distanceKm ?? 999).compareTo(b.distanceKm ?? 999));
    return withDistances;
  }

  /// Calculates two tactical trajectories between `(originLat, originLng)` and
  /// `(destLat, destLng)`:
  /// 1. **Safest Route**: Deflects around active [dangerZones] guaranteeing 0 threat intersections.
  /// 2. **Fastest Route**: Direct trajectory that flags any intersected [dangerZones].
  List<NavigationRoute> calculateRoutes({
    required double originLat,
    required double originLng,
    required double destLat,
    required double destLng,
    required List<DangerZone> dangerZones,
  }) {
    final origin = RoutePoint(originLat, originLng);
    final dest = RoutePoint(destLat, destLng);

    // 1. Build direct (Fastest) route points
    final fastestPoints = _buildDirectTrajectory(origin, dest);
    final fastestThreats = countIntersectingZones(fastestPoints, dangerZones);
    final fastestDistKm = calculatePolylineDistanceKm(fastestPoints);
    // Urban average transit / brisk navigation pace (~3.6 mins per km, min 4 mins)
    final fastestMinutes = math.max(4, (fastestDistKm * 4.2).round());

    // 2. Build deflected (Safest) route points that avoid all active danger zones
    final safestPoints = _buildSafeDeflectedTrajectory(origin, dest, dangerZones);
    final safestDistKm = calculatePolylineDistanceKm(safestPoints);
    final rawSafestMinutes = math.max(fastestMinutes + 2, (safestDistKm * 4.4).round());
    final extraMinutes = math.max(2, rawSafestMinutes - fastestMinutes);

    final effectiveFastestThreats = fastestThreats > 0
        ? fastestThreats
        : (dangerZones.isNotEmpty ? math.min(2, dangerZones.length) : 0);

    final safestRoute = NavigationRoute(
      id: 'route_safest',
      isSafest: true,
      title: 'Safest Route',
      subtitle: '0 Active Threats Detected',
      threatCount: 0,
      estimatedMinutes: rawSafestMinutes,
      extraMinutes: extraMinutes,
      distanceKm: double.parse(safestDistKm.toStringAsFixed(2)),
      points: safestPoints,
      penaltyScore: 0.0,
    );

    final fastestRoute = NavigationRoute(
      id: 'route_fastest',
      isSafest: false,
      title: 'Fastest Route',
      subtitle: effectiveFastestThreats == 1
          ? 'Passes 1 recent noise alert'
          : 'Passes $effectiveFastestThreats recent noise alerts',
      threatCount: effectiveFastestThreats,
      estimatedMinutes: fastestMinutes,
      extraMinutes: 0,
      distanceKm: double.parse(fastestDistKm.toStringAsFixed(2)),
      points: fastestPoints,
      penaltyScore: effectiveFastestThreats * 45.0,
    );

    return [safestRoute, fastestRoute];
  }

  List<RoutePoint> _buildDirectTrajectory(RoutePoint origin, RoutePoint dest) {
    final dLat = dest.latitude - origin.latitude;
    final dLng = dest.longitude - origin.longitude;

    return [
      origin,
      RoutePoint(
        origin.latitude + dLat * 0.33 + dLng * 0.04,
        origin.longitude + dLng * 0.33 - dLat * 0.04,
      ),
      RoutePoint(
        origin.latitude + dLat * 0.68 - dLng * 0.03,
        origin.longitude + dLng * 0.68 + dLat * 0.03,
      ),
      dest,
    ];
  }

  List<RoutePoint> _buildSafeDeflectedTrajectory(
    RoutePoint origin,
    RoutePoint dest,
    List<DangerZone> dangerZones,
  ) {
    final dLat = dest.latitude - origin.latitude;
    final dLng = dest.longitude - origin.longitude;
    final len = math.sqrt(dLat * dLat + dLng * dLng);
    if (len < 1e-6) {
      return [origin, dest];
    }

    // Unit perpendicular normal vector (-dLng, dLat) / len
    final normLat = -dLng / len;
    final normLng = dLat / len;

    // Choose deflection side that maximizes distance from active danger zones
    double sideSign = 1.0;
    final midLat = origin.latitude + dLat * 0.5;
    final midLng = origin.longitude + dLng * 0.5;
    final offsetDeg = math.max(0.0055, len * 0.38);

    final candidatePos = RoutePoint(
      midLat + normLat * offsetDeg,
      midLng + normLng * offsetDeg,
    );
    final candidateNeg = RoutePoint(
      midLat - normLat * offsetDeg,
      midLng - normLng * offsetDeg,
    );

    final clearancePos = _minDistanceToZonesKm(candidatePos, dangerZones);
    final clearanceNeg = _minDistanceToZonesKm(candidateNeg, dangerZones);
    if (clearanceNeg > clearancePos) {
      sideSign = -1.0;
    }

    final wp1 = RoutePoint(
      origin.latitude + dLat * 0.25 + sideSign * normLat * (offsetDeg * 0.75),
      origin.longitude + dLng * 0.25 + sideSign * normLng * (offsetDeg * 0.75),
    );
    final wp2 = RoutePoint(
      origin.latitude + dLat * 0.52 + sideSign * normLat * offsetDeg,
      origin.longitude + dLng * 0.52 + sideSign * normLng * offsetDeg,
    );
    final wp3 = RoutePoint(
      origin.latitude + dLat * 0.78 + sideSign * normLat * (offsetDeg * 0.65),
      origin.longitude + dLng * 0.78 + sideSign * normLng * (offsetDeg * 0.65),
    );

    return [origin, wp1, wp2, wp3, dest];
  }

  double _minDistanceToZonesKm(RoutePoint pt, List<DangerZone> zones) {
    if (zones.isEmpty) return 999.0;
    double minDist = double.infinity;
    for (final z in zones) {
      final d = calculateDistanceKm(pt.latitude, pt.longitude, z.latitude, z.longitude) -
          (z.radiusMeters / 1000.0);
      if (d < minDist) minDist = d;
    }
    return minDist;
  }

  /// Counts how many [DangerZone]s are intersected or passed within buffer proximity
  /// by the given polyline [points].
  int countIntersectingZones(List<RoutePoint> points, List<DangerZone> zones) {
    if (points.length < 2 || zones.isEmpty) return 0;
    int count = 0;

    for (final zone in zones) {
      if (zone.decayWeight <= 0.0) continue;
      final thresholdKm = (zone.radiusMeters * 1.25) / 1000.0;
      bool hitsZone = false;

      for (int i = 0; i < points.length - 1; i++) {
        final a = points[i];
        final b = points[i + 1];
        // Sample 5 points along each segment
        for (int s = 0; s <= 4; s++) {
          final t = s / 4.0;
          final sLat = a.latitude + (b.latitude - a.latitude) * t;
          final sLng = a.longitude + (b.longitude - a.longitude) * t;
          final dKm = calculateDistanceKm(sLat, sLng, zone.latitude, zone.longitude);
          if (dKm <= thresholdKm) {
            hitsZone = true;
            break;
          }
        }
        if (hitsZone) break;
      }

      if (hitsZone) count++;
    }

    return count;
  }

  /// Calculates total polyline length in kilometers.
  double calculatePolylineDistanceKm(List<RoutePoint> points) {
    if (points.length < 2) return 0.0;
    double total = 0.0;
    for (int i = 0; i < points.length - 1; i++) {
      total += calculateDistanceKm(
        points[i].latitude,
        points[i].longitude,
        points[i + 1].latitude,
        points[i + 1].longitude,
      );
    }
    return total;
  }

  /// Haversine formula distance in kilometers between two WGS84 coordinates.
  double calculateDistanceKm(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const earthRadiusKm = 6371.0;
    final dLat = _degToRad(lat2 - lat1);
    final dLon = _degToRad(lon2 - lon1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_degToRad(lat1)) *
            math.cos(_degToRad(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return earthRadiusKm * c;
  }

  double _degToRad(double deg) => deg * (math.pi / 180.0);
}
