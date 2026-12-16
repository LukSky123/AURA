import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../domain.dart';
import '../services/safe_haven_service.dart';
import '../services/smart_routing_service.dart';
import '../theme/aura_theme.dart';
import '../widgets/aura_ui.dart';

/// Returns true when the device can reach the map tile server.
typedef ConnectivityCheck = Future<bool> Function();

/// Loads real police stations / hospitals near a point.
typedef HavenLoader = Future<({List<SafeHaven> havens, bool fromCache})>
    Function(double lat, double lng);

Future<({List<SafeHaven> havens, bool fromCache})> _defaultHavenLoader(
        double lat, double lng) =>
    SafeHavenService().nearby(lat: lat, lng: lng);

Future<bool> _defaultConnectivityCheck() async {
  try {
    final result = await InternetAddress.lookup('tile.openstreetmap.org')
        .timeout(const Duration(seconds: 4));
    return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
  } catch (_) {
    return false;
  }
}

/// Live situational map: centred on the device's real GPS fix, showing only
/// acoustic incidents that were actually recorded (30-day decay). No
/// placeholder destinations or synthetic routes are drawn.
class MapTab extends StatefulWidget {
  const MapTab({
    super.key,
    required this.currentPosition,
    required this.incidents,
    required this.onRequestLocation,
    this.entitlements,
    this.onShowUpgradePaywall,
    this.onTriggerSos,
    this.routingService = const SmartRoutingService(),
    this.connectivityCheck,
    this.havenLoader,
    this.mapTilerKey = AuraConfig.mapTilerKey,
  });

  final Position? currentPosition;
  final List<Incident> incidents;
  final Future<void> Function() onRequestLocation;
  final UserEntitlements? entitlements;
  final VoidCallback? onShowUpgradePaywall;
  final VoidCallback? onTriggerSos;
  final SmartRoutingService routingService;

  /// Override for tests; defaults to a DNS lookup of the tile server.
  final ConnectivityCheck? connectivityCheck;

  /// Override for tests; defaults to OpenStreetMap's Overpass API.
  final HavenLoader? havenLoader;

  /// MapTiler key; empty uses OpenStreetMap tiles.
  final String mapTilerKey;

  @override
  State<MapTab> createState() => _MapTabState();
}

class _MapTabState extends State<MapTab> {
  static const double _nearbyRadiusKm = 2.0;
  static const Duration _connectivityInterval = Duration(seconds: 30);

  final MapController _mapController = MapController();

  List<DangerZone> _dangerZones = const [];
  bool _isDarkTacticalMap = true;
  bool _followUser = true;
  bool _isLocating = false;
  bool _locationAttempted = false;
  bool? _isOnline;
  Timer? _connectivityTimer;

  List<SafeHaven> _havens = const [];
  bool _havensLoading = false;
  bool _havensFromCache = false;
  LatLng? _havensOrigin;

  // Dark tactical colour matrix applied to standard OSM tiles.
  static const List<double> _tacticalDarkMatrix = <double>[
    -0.85, 0.0, 0.0, 0.0, 210.0, // R
    0.0, -0.82, 0.0, 0.0, 225.0, // G
    0.0, 0.0, -0.70, 0.0, 245.0, // B
    0.0, 0.0, 0.0, 1.0, 0.0, //     A
  ];

  LatLng? get _currentLatLng {
    final pos = widget.currentPosition;
    if (pos == null) return null;
    return LatLng(pos.latitude, pos.longitude);
  }

  @override
  void initState() {
    super.initState();
    _recomputeZones();
    _checkConnectivity();
    _connectivityTimer =
        Timer.periodic(_connectivityInterval, (_) => _checkConnectivity());
    if (widget.currentPosition == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _requestLocation());
    } else {
      _locationAttempted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadHavens());
    }
  }

  @override
  void didUpdateWidget(covariant MapTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.incidents, widget.incidents) ||
        oldWidget.incidents.length != widget.incidents.length) {
      _recomputeZones();
    }
    final hadFix = oldWidget.currentPosition != null;
    if (oldWidget.currentPosition != widget.currentPosition &&
        widget.currentPosition != null &&
        hadFix &&
        _followUser) {
      _recenter();
    }
    if (widget.currentPosition != null) _loadHavens();
  }

  @override
  void dispose() {
    _connectivityTimer?.cancel();
    super.dispose();
  }

  void _recomputeZones() {
    _dangerZones = widget.routingService.buildDangerZones(
      incidents: widget.incidents,
    );
  }

  /// Refreshes nearby help when there's no result yet or the user moved >1 km.
  Future<void> _loadHavens() async {
    final here = _currentLatLng;
    if (here == null || _havensLoading || !mounted) return;
    final origin = _havensOrigin;
    if (origin != null &&
        widget.routingService.calculateDistanceKm(origin.latitude,
                origin.longitude, here.latitude, here.longitude) <
            1.0) {
      return;
    }
    setState(() => _havensLoading = true);
    try {
      final loader = widget.havenLoader ?? _defaultHavenLoader;
      final result = await loader(here.latitude, here.longitude);
      if (!mounted) return;
      setState(() {
        _havens = result.havens;
        _havensFromCache = result.fromCache;
        _havensOrigin = here;
      });
    } catch (e) {
      debugPrint('[MapTab] Nearby help lookup failed: $e');
    } finally {
      if (mounted) setState(() => _havensLoading = false);
    }
  }

  Future<void> _openDirections(SafeHaven h) => launchUrl(
        Uri.parse(
          'https://www.google.com/maps/dir/?api=1&destination=${h.latitude},${h.longitude}',
        ),
        mode: LaunchMode.externalApplication,
      );

  Widget _tileLayer() {
    final key = widget.mapTilerKey;
    if (key.isNotEmpty) {
      final style = _isDarkTacticalMap ? 'streets-v2-dark' : 'streets-v2';
      return TileLayer(
        urlTemplate:
            'https://api.maptiler.com/maps/$style/256/{z}/{x}/{y}@2x.png?key=$key',
        userAgentPackageName: 'com.aura.safety',
        maxNativeZoom: 20,
      );
    }
    final osm = TileLayer(
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      userAgentPackageName: 'com.aura.safety',
    );
    return _isDarkTacticalMap
        ? ColorFiltered(
            colorFilter: const ColorFilter.matrix(_tacticalDarkMatrix),
            child: osm,
          )
        : osm;
  }

  Future<void> _checkConnectivity() async {
    final check = widget.connectivityCheck ?? _defaultConnectivityCheck;
    final online = await check();
    if (mounted && online != _isOnline) {
      final cameOnline = online && _isOnline == false;
      setState(() => _isOnline = online);
      if (cameOnline && _havensFromCache) {
        _havensOrigin = null;
        _loadHavens();
      }
    }
  }

  Future<void> _requestLocation() async {
    if (_isLocating || !mounted) return;
    setState(() => _isLocating = true);
    try {
      await widget.onRequestLocation();
    } finally {
      if (mounted) {
        setState(() {
          _isLocating = false;
          _locationAttempted = true;
        });
      }
    }
  }

  void _recenter() {
    final latLng = _currentLatLng;
    if (latLng == null) return;
    try {
      _mapController.move(latLng, _mapController.camera.zoom);
    } catch (_) {
      // Map not yet laid out; initialCenter already points here.
    }
  }

  Future<void> _onRecenterPressed() async {
    setState(() => _followUser = true);
    await _requestLocation();
    _recenter();
    unawaited(_checkConnectivity());
  }

  int get _nearbyZoneCount {
    final latLng = _currentLatLng;
    if (latLng == null) return 0;
    return _dangerZones.where((z) {
      return widget.routingService.calculateDistanceKm(
            latLng.latitude,
            latLng.longitude,
            z.latitude,
            z.longitude,
          ) <=
          _nearbyRadiusKm;
    }).length;
  }

  @override
  Widget build(BuildContext context) {
    final latLng = _currentLatLng;
    if (latLng == null) {
      return _buildNoFixState();
    }

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: latLng,
            initialZoom: 15.0,
            onPositionChanged: (_, hasGesture) {
              if (hasGesture && _followUser) {
                setState(() => _followUser = false);
              }
            },
          ),
          children: [
            _tileLayer(),

            // Recorded acoustic incidents (30-day decay) + GPS accuracy halo
            CircleLayer(
              circles: [
                for (final zone in _dangerZones) ...[
                  CircleMarker(
                    point: LatLng(zone.latitude, zone.longitude),
                    radius: zone.radiusMeters,
                    useRadiusInMeter: true,
                    color: AuraColors.crimson.withValues(
                      alpha: (0.18 * zone.decayWeight).clamp(0.06, 0.25),
                    ),
                    borderColor: AuraColors.crimson.withValues(
                      alpha: (0.45 * zone.decayWeight).clamp(0.15, 0.6),
                    ),
                    borderStrokeWidth: 1.5,
                  ),
                ],
                CircleMarker(
                  point: latLng,
                  radius: widget.currentPosition!.accuracy,
                  useRadiusInMeter: true,
                  color: AuraColors.cyan.withValues(alpha: 0.14),
                  borderColor: AuraColors.cyan.withValues(alpha: 0.6),
                  borderStrokeWidth: 1.5,
                ),
              ],
            ),

            MarkerLayer(
              markers: [
                for (final zone in _dangerZones)
                  Marker(
                    point: LatLng(zone.latitude, zone.longitude),
                    width: 30,
                    height: 30,
                    child: Tooltip(
                      message:
                          '${zone.label} • Risk weight ${(zone.decayWeight * 100).round()}%',
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AuraColors.crimson.withValues(alpha: 0.9),
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: const Icon(
                          Icons.warning_amber_rounded,
                          color: Colors.white,
                          size: 16,
                        ),
                      ),
                    ),
                  ),
                for (final h in _havens)
                  Marker(
                    point: LatLng(h.latitude, h.longitude),
                    width: 34,
                    height: 34,
                    child: GestureDetector(
                      onTap: () => _showHaven(h),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _havenColor(h.type),
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: Icon(_havenIcon(h.type),
                            color: AuraColors.background, size: 18),
                      ),
                    ),
                  ),
                Marker(
                  point: latLng,
                  width: 30,
                  height: 30,
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AuraColors.cyan,
                      border: Border.all(color: Colors.white, width: 2.5),
                      boxShadow: [
                        BoxShadow(
                          color: AuraColors.cyan.withValues(alpha: 0.9),
                          blurRadius: 12,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.my_location,
                      color: AuraColors.background,
                      size: 16,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),

        IgnorePointer(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  AuraColors.background.withValues(alpha: 0.65),
                  Colors.transparent,
                  Colors.transparent,
                  AuraColors.background.withValues(alpha: 0.80),
                ],
                stops: const [0.0, 0.18, 0.72, 1.0],
              ),
            ),
          ),
        ),

        // Top: connectivity / GPS status + map style toggle
        Positioned(
          top: 12,
          left: 14,
          right: 14,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _buildStatusBadge()),
              const SizedBox(width: 8),
              _QuickFilterChip(
                icon: _isDarkTacticalMap
                    ? Icons.dark_mode_rounded
                    : Icons.light_mode_rounded,
                label: _isDarkTacticalMap ? 'Dark' : 'Light',
                onTap: () =>
                    setState(() => _isDarkTacticalMap = !_isDarkTacticalMap),
              ),
            ],
          ),
        ),

        // Bottom: live GPS readout
        Positioned(
          left: 14,
          right: 14,
          bottom: 12,
          child: _buildGpsCard(widget.currentPosition!),
        ),
      ],
    );
  }

  Widget _buildStatusBadge() {
    final online = _isOnline;
    final String label;
    final Color color;
    final IconData icon;
    if (online == false) {
      label = 'OFFLINE MODE • Live GPS Lock Active';
      color = Colors.amberAccent;
      icon = Icons.cloud_off_rounded;
    } else {
      label = 'Live • GPS on';
      color = Colors.greenAccent;
      icon = Icons.gps_fixed_rounded;
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AuraColors.surface.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 14),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Color _havenColor(SafeHavenType t) => switch (t) {
        SafeHavenType.police => const Color(0xFF7FB2FF),
        SafeHavenType.hospital => AuraColors.mint,
        SafeHavenType.shelter => AuraColors.amber,
      };

  static IconData _havenIcon(SafeHavenType t) => switch (t) {
        SafeHavenType.police => Icons.local_police_rounded,
        SafeHavenType.hospital => Icons.local_hospital_rounded,
        SafeHavenType.shelter => Icons.night_shelter_rounded,
      };

  static String _distance(double? km) {
    if (km == null) return '';
    return km < 1 ? '${(km * 1000).round()} m away' : '${km.toStringAsFixed(1)} km away';
  }

  void _showHaven(SafeHaven h) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconBubble(icon: _havenIcon(h.type), color: _havenColor(h.type)),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(h.name, style: AuraText.title),
                        const SizedBox(height: 2),
                        Text(
                          [
                            _distance(h.distanceKm),
                            if (h.address.isNotEmpty) h.address,
                          ].where((x) => x.isNotEmpty).join(' · '),
                          style: AuraText.label,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () => _openDirections(h),
                icon: const Icon(Icons.directions_rounded),
                label: const Text('Directions'),
                style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 54)),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => launchUrl(Uri.parse('tel:${h.phone}')),
                icon: const Icon(Icons.call_rounded),
                label: Text(h.phone == '112' ? 'Call 112 (emergency)' : 'Call ${h.phone}'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 54)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGpsCard(Position pos) {
    final nearby = _nearbyZoneCount;
    final ts = pos.timestamp.toLocal();
    final fixTime =
        '${ts.hour.toString().padLeft(2, '0')}:${ts.minute.toString().padLeft(2, '0')}';
    final topHavens = _havens.take(2).toList();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AuraColors.background.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(AuraSpace.radius),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 24),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: Text('You are here', style: AuraText.heading)),
              Text('Updated $fixTime', style: AuraText.label.copyWith(fontSize: 12)),
            ],
          ),
          const SizedBox(height: 4),
          SelectableText(
            '${pos.latitude.toStringAsFixed(6)}, ${pos.longitude.toStringAsFixed(6)}',
            style: const TextStyle(
              color: AuraColors.cyan,
              fontSize: 15,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _InfoPill(
                icon: Icons.gps_fixed_rounded,
                label: 'Accuracy ±${pos.accuracy.toStringAsFixed(0)} m',
                color: pos.accuracy <= 25 ? AuraColors.mint : AuraColors.amber,
              ),
              _InfoPill(
                icon: nearby == 0 ? Icons.verified_user_rounded : Icons.warning_amber_rounded,
                label: nearby == 0
                    ? 'No alerts within ${_nearbyRadiusKm.toStringAsFixed(0)} km'
                    : '$nearby alert${nearby == 1 ? '' : 's'} within ${_nearbyRadiusKm.toStringAsFixed(0)} km',
                color: nearby == 0 ? AuraColors.mint : AuraColors.crimson,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  _havensFromCache ? 'Nearest help (saved)' : 'Nearest help',
                  style: AuraText.label.copyWith(color: AuraColors.onSurface),
                ),
              ),
              if (_havensLoading)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (topHavens.isEmpty && !_havensLoading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _havensFromCache
                          ? "Couldn't reach the map service just now."
                          : 'No police stations or hospitals found within 5 km.',
                      style: AuraText.label.copyWith(fontWeight: FontWeight.w400),
                    ),
                  ),
                  if (_havensFromCache)
                    TextButton(
                      onPressed: () {
                        _havensOrigin = null;
                        _loadHavens();
                      },
                      child: const Text('Try again'),
                    ),
                ],
              ),
            ),
          for (final h in topHavens)
            InkWell(
              onTap: () => _showHaven(h),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    IconBubble(icon: _havenIcon(h.type), color: _havenColor(h.type), size: 34),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        h.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AuraColors.onSurface,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(_distance(h.distanceKm), style: AuraText.label.copyWith(fontSize: 12)),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isLocating ? null : _onRecenterPressed,
                  icon: _isLocating
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.my_location_rounded, size: 18),
                  label: const Text('Recenter', overflow: TextOverflow.ellipsis),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                ),
              ),
              if (widget.onTriggerSos != null) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: widget.onTriggerSos,
                    icon: const Icon(Icons.sos_rounded, size: 18),
                    label: const Text('SOS', overflow: TextOverflow.ellipsis),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      backgroundColor: AuraColors.crimson,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNoFixState() {
    final failed = _locationAttempted && !_isLocating;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              failed ? Icons.location_off_rounded : Icons.gps_not_fixed_rounded,
              color: failed ? Colors.amberAccent : AuraColors.cyan,
              size: 56,
            ),
            const SizedBox(height: 16),
            Text(
              failed ? 'GPS position unavailable' : 'Finding you…',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              failed
                  ? 'Turn on location and let AURA use it, then try again.'
                  : 'Getting your location from GPS.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AuraColors.onSurfaceVariant,
                fontSize: 13,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 20),
            if (_isLocating)
              const CircularProgressIndicator()
            else
              ElevatedButton.icon(
                onPressed: _requestLocation,
                icon: const Icon(Icons.my_location_rounded, size: 18),
                label: const Text('Retry GPS'),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(160, 44),
                  backgroundColor: AuraColors.cyan,
                  foregroundColor: AuraColors.background,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _QuickFilterChip extends StatelessWidget {
  const _QuickFilterChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AuraColors.surface.withValues(alpha: 0.90),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: AuraColors.cyan, size: 14),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  const _InfoPill({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 12),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
