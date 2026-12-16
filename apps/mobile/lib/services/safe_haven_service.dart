import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../domain.dart';
import 'smart_routing_service.dart';

/// Finds real police stations and hospitals near the user from
/// OpenStreetMap via the free Overpass API (no key needed).
///
/// The last successful result is cached so "nearby help" still shows when the
/// phone is offline. Nothing is ever invented: no data -> empty list.
class SafeHavenService {
  SafeHavenService({
    http.Client? client,
    this.radiusMeters = 5000,
    this.routing = const SmartRoutingService(),
  }) : _client = client ?? http.Client();

  /// Public Overpass servers, tried in order (the main one is often busy).
  static const _endpoints = [
    'https://overpass-api.de/api/interpreter',
    'https://overpass.kumi.systems/api/interpreter',
    'https://overpass.private.coffee/api/interpreter',
  ];
  static const _cacheKey = 'safe_havens_cache_v1';

  final http.Client _client;
  final int radiusMeters;
  final SmartRoutingService routing;

  /// Returns havens sorted nearest-first, plus whether they came from cache.
  Future<({List<SafeHaven> havens, bool fromCache})> nearby({
    required double lat,
    required double lng,
  }) async {
    try {
      final havens = await _fetch(lat, lng);
      await _saveCache(havens);
      return (havens: _sorted(havens, lat, lng), fromCache: false);
    } catch (e) {
      debugPrint('[SafeHavens] Live lookup failed ($e); using cache.');
      final cached = await _loadCache();
      return (havens: _sorted(cached, lat, lng), fromCache: true);
    }
  }

  List<SafeHaven> _sorted(List<SafeHaven> havens, double lat, double lng) =>
      routing.getSafeHavensNear(lat: lat, lng: lng, havens: havens);

  Future<List<SafeHaven>> _fetch(double lat, double lng) async {
    final query = '[out:json][timeout:20];('
        'nwr["amenity"="police"](around:$radiusMeters,$lat,$lng);'
        'nwr["amenity"="hospital"](around:$radiusMeters,$lat,$lng);'
        ');out center 40;';
    Object? lastError;
    for (final endpoint in _endpoints) {
      try {
        final response = await _client
            .post(
              Uri.parse(endpoint),
              headers: {'User-Agent': 'AURA-Safety-App/1.0'},
              body: {'data': query},
            )
            .timeout(const Duration(seconds: 20));
        if (response.statusCode == 200) return parseOverpass(response.body);
        lastError = StateError('Overpass HTTP ${response.statusCode}');
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? StateError('No Overpass server reachable');
  }

  /// Parses an Overpass JSON response into havens. Public for tests.
  static List<SafeHaven> parseOverpass(String body) {
    final data = jsonDecode(body) as Map<String, dynamic>;
    final elements = (data['elements'] as List?) ?? const [];
    final havens = <SafeHaven>[];
    for (final raw in elements) {
      final e = raw as Map<String, dynamic>;
      final tags = (e['tags'] as Map?)?.cast<String, dynamic>() ?? const {};
      final center = e['center'] as Map<String, dynamic>?;
      final lat = (e['lat'] ?? center?['lat']) as num?;
      final lon = (e['lon'] ?? center?['lon']) as num?;
      if (lat == null || lon == null) continue;

      final amenity = tags['amenity'] as String?;
      final type = amenity == 'police'
          ? SafeHavenType.police
          : SafeHavenType.hospital;
      final name = (tags['name'] as String?)?.trim();
      final street = [tags['addr:housenumber'], tags['addr:street'], tags['addr:city']]
          .whereType<String>()
          .join(' ')
          .trim();
      final phone = (tags['phone'] ?? tags['contact:phone']) as String?;

      havens.add(SafeHaven(
        id: '${e['type']}/${e['id']}',
        name: (name == null || name.isEmpty)
            ? (type == SafeHavenType.police ? 'Police station' : 'Hospital')
            : name,
        type: type,
        latitude: lat.toDouble(),
        longitude: lon.toDouble(),
        address: street,
        phone: phone ?? '112',
        isOpen24Hours: tags['opening_hours'] == '24/7' ||
            tags['emergency'] == 'yes' ||
            amenity == 'police',
      ));
    }
    return havens;
  }

  Future<void> _saveCache(List<SafeHaven> havens) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _cacheKey,
      jsonEncode(havens
          .map((h) => {
                'id': h.id,
                'name': h.name,
                'type': h.type.name,
                'lat': h.latitude,
                'lng': h.longitude,
                'address': h.address,
                'phone': h.phone,
                'open24': h.isOpen24Hours,
              })
          .toList()),
    );
  }

  Future<List<SafeHaven>> _loadCache() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey);
    if (raw == null) return const [];
    try {
      return (jsonDecode(raw) as List).map((item) {
        final m = item as Map<String, dynamic>;
        return SafeHaven(
          id: m['id'] as String,
          name: m['name'] as String,
          type: SafeHavenType.values.firstWhere(
            (t) => t.name == m['type'],
            orElse: () => SafeHavenType.hospital,
          ),
          latitude: (m['lat'] as num).toDouble(),
          longitude: (m['lng'] as num).toDouble(),
          address: m['address'] as String? ?? '',
          phone: m['phone'] as String? ?? '112',
          isOpen24Hours: m['open24'] as bool? ?? false,
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }
}
