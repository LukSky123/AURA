import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../domain.dart';
import '../services/smart_routing_service.dart';
import '../theme/aura_theme.dart';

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
  });

  final Position? currentPosition;
  final List<Incident> incidents;
  final Future<void> Function() onRequestLocation;
  final UserEntitlements? entitlements;
  final VoidCallback? onShowUpgradePaywall;
  final VoidCallback? onTriggerSos;
  final SmartRoutingService routingService;

  @override
  State<MapTab> createState() => _MapTabState();
}

class _MapTabState extends State<MapTab> {
  final MapController _mapController = MapController();
  final TextEditingController _searchController = TextEditingController();

  late List<SafeHaven> _safeHavens;
  late List<DangerZone> _dangerZones;
  late List<NavigationRoute> _routes;

  SafeHaven? _selectedDestination;
  String _destinationLabel = 'Divisional Police Rapid Response HQ';
  bool _selectedSafestRoute = true;
  bool _isDrawerMinimized = false;
  bool _isDarkTacticalMap = true;
  bool _isNavigating = false;

  // 45-minute Smart Transit Watch state
  Timer? _transitWatchTimer;
  int _transitWatchSecondsRemaining = 45 * 60;
  bool _transitWatchActive = false;

  // Dark tactical color matrix transforming standard OSM tiles into
  // deep midnight-blue protective intelligence vector aesthetics.
  static const List<double> _tacticalDarkMatrix = <double>[
    -0.85, 0.0, 0.0, 0.0, 210.0, // R
    0.0, -0.82, 0.0, 0.0, 225.0, // G
    0.0, 0.0, -0.70, 0.0, 245.0, // B
    0.0, 0.0, 0.0, 1.0, 0.0,     // A
  ];

  LatLng get _currentLatLng {
    if (widget.currentPosition != null) {
      return LatLng(
        widget.currentPosition!.latitude,
        widget.currentPosition!.longitude,
      );
    }
    // Default to Lagos mainland/island central coordinates
    return const LatLng(6.5244, 3.3792);
  }

  @override
  void initState() {
    super.initState();
    _recomputeTacticalData();
  }

  @override
  void didUpdateWidget(covariant MapTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentPosition != widget.currentPosition ||
        oldWidget.incidents.length != widget.incidents.length) {
      _recomputeTacticalData();
    }
  }

  @override
  void dispose() {
    _transitWatchTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _recomputeTacticalData() {
    final origin = _currentLatLng;

    _dangerZones = widget.routingService.buildDangerZones(
      originLat: origin.latitude,
      originLng: origin.longitude,
      incidents: widget.incidents,
    );

    _safeHavens = widget.routingService.getSafeHavensNear(
      lat: origin.latitude,
      lng: origin.longitude,
    );

    final destHaven = _selectedDestination ?? _safeHavens.first;
    _selectedDestination = destHaven;
    _destinationLabel = destHaven.name;

    _routes = widget.routingService.calculateRoutes(
      originLat: origin.latitude,
      originLng: origin.longitude,
      destLat: destHaven.latitude,
      destLng: destHaven.longitude,
      dangerZones: _dangerZones,
    );
  }

  void _selectSafeHavenDestination(SafeHaven haven) {
    final origin = _currentLatLng;
    setState(() {
      _selectedDestination = haven;
      _destinationLabel = haven.name;
      _searchController.text = haven.name;
      _isDrawerMinimized = false;
      _routes = widget.routingService.calculateRoutes(
        originLat: origin.latitude,
        originLng: origin.longitude,
        destLat: haven.latitude,
        destLng: haven.longitude,
        dangerZones: _dangerZones,
      );
    });

    try {
      final midLat = (origin.latitude + haven.latitude) / 2;
      final midLng = (origin.longitude + haven.longitude) / 2;
      _mapController.move(LatLng(midLat, midLng), 14.2);
    } catch (_) {}
  }

  void _handleSearchSubmitted(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    final lower = trimmed.toLowerCase();
    SafeHaven? match;
    for (final h in _safeHavens) {
      if (h.name.toLowerCase().contains(lower) ||
          h.address.toLowerCase().contains(lower)) {
        match = h;
        break;
      }
    }

    if (match != null) {
      _selectSafeHavenDestination(match);
      return;
    }

    // Create a custom tactical destination offset for arbitrary search queries
    final origin = _currentLatLng;
    final customHaven = SafeHaven(
      id: 'custom_dest',
      name: trimmed,
      type: SafeHavenType.shelter,
      latitude: origin.latitude + 0.0095,
      longitude: origin.longitude + 0.0065,
      address: 'Custom Tactical Destination',
    );
    _selectSafeHavenDestination(customHaven);
  }

  void _recenter() {
    try {
      _mapController.move(_currentLatLng, 14.8);
    } catch (_) {}
  }

  void _startNavigation() {
    setState(() {
      _isNavigating = true;
      _transitWatchActive = true;
      _transitWatchSecondsRemaining = 45 * 60;
    });

    _transitWatchTimer?.cancel();
    _transitWatchTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        if (_transitWatchSecondsRemaining > 0) {
          _transitWatchSecondsRemaining--;
        } else {
          timer.cancel();
        }
      });
    });
  }

  void _stopNavigation({bool arrivedSafely = false}) {
    _transitWatchTimer?.cancel();
    setState(() {
      _isNavigating = false;
      _transitWatchActive = false;
    });

    if (arrivedSafely && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Arrival confirmed. Smart Transit Watch disarmed safely.',
          ),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  String _formatTransitWatch(int totalSeconds) {
    final mins = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  void _showSafeHavenDetails(SafeHaven haven) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AuraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AuraColors.cyan.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      haven.type == SafeHavenType.police
                          ? Icons.local_police_rounded
                          : haven.type == SafeHavenType.hospital
                              ? Icons.local_hospital_rounded
                              : Icons.verified_user_rounded,
                      color: AuraColors.cyan,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          haven.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          haven.address,
                          style: const TextStyle(
                            color: AuraColors.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _InfoPill(
                    icon: Icons.access_time_filled_rounded,
                    label: haven.isOpen24Hours ? 'Open 24/7' : 'Standard Hours',
                    color: Colors.greenAccent,
                  ),
                  if (haven.distanceKm != null)
                    _InfoPill(
                      icon: Icons.near_me_rounded,
                      label: '${haven.distanceKm} km away',
                      color: AuraColors.cyan,
                    ),
                  _InfoPill(
                    icon: Icons.phone_in_talk_rounded,
                    label: 'Emergency: ${haven.phone}',
                    color: Colors.amberAccent,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _selectSafeHavenDestination(haven);
                  },
                  icon: const Icon(Icons.shield_rounded, size: 18),
                  label: const Text(
                    'CALCULATE SAFEST ROUTE HERE',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                      letterSpacing: 0.8,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AuraColors.cyan,
                    foregroundColor: AuraColors.background,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final latLng = _currentLatLng;
    final safestRoute = _routes.firstWhere((r) => r.isSafest);
    final fastestRoute = _routes.firstWhere((r) => !r.isSafest);
    final activeRoute = _selectedSafestRoute ? safestRoute : fastestRoute;

    final safestLatLngs =
        safestRoute.points.map((p) => LatLng(p.latitude, p.longitude)).toList();
    final fastestLatLngs =
        fastestRoute.points.map((p) => LatLng(p.latitude, p.longitude)).toList();

    return Stack(
      children: [
        // 1. Tactical OpenStreetMap with Danger Zones, Polylines & Safe Havens
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: latLng,
            initialZoom: 14.3,
          ),
          children: [
            if (_isDarkTacticalMap)
              ColorFiltered(
                colorFilter: const ColorFilter.matrix(_tacticalDarkMatrix),
                child: TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.aura.safety',
                ),
              )
            else
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.aura.safety',
              ),

            // Acoustic Danger Heatmap Circles (30-Day Crime Risk Decay)
            CircleLayer(
              circles: [
                for (final zone in _dangerZones) ...[
                  // Outer soft heatmap glow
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
                  // Inner high-risk acoustic core
                  CircleMarker(
                    point: LatLng(zone.latitude, zone.longitude),
                    radius: zone.radiusMeters * 0.45,
                    useRadiusInMeter: true,
                    color: AuraColors.crimson.withValues(
                      alpha: (0.28 * zone.decayWeight).clamp(0.10, 0.35),
                    ),
                    borderColor: Colors.transparent,
                  ),
                ],
                // User GPS Accuracy Halo
                CircleMarker(
                  point: latLng,
                  radius: widget.currentPosition?.accuracy ?? 35,
                  useRadiusInMeter: true,
                  color: AuraColors.cyan.withValues(alpha: 0.14),
                  borderColor: AuraColors.cyan.withValues(alpha: 0.6),
                  borderStrokeWidth: 1.5,
                ),
              ],
            ),

            // Dual-Trajectory Route Polylines (Fastest vs. Safest)
            PolylineLayer(
              polylines: [
                // Fastest / Risky Route (Crimson)
                Polyline(
                  points: fastestLatLngs,
                  color: AuraColors.crimson.withValues(
                    alpha: _selectedSafestRoute ? 0.55 : 0.95,
                  ),
                  strokeWidth: _selectedSafestRoute ? 3.5 : 5.0,
                ),
                // Safest Route Outer Glow
                if (_selectedSafestRoute)
                  Polyline(
                    points: safestLatLngs,
                    color: AuraColors.cyan.withValues(alpha: 0.28),
                    strokeWidth: 10.0,
                  ),
                // Safest Route Core Line (Cyan)
                Polyline(
                  points: safestLatLngs,
                  color: AuraColors.cyan.withValues(
                    alpha: _selectedSafestRoute ? 1.0 : 0.5,
                  ),
                  strokeWidth: _selectedSafestRoute ? 4.5 : 3.0,
                ),
              ],
            ),

            // Tactical Markers: Safe Havens, Danger Zones, Destination & User
            MarkerLayer(
              markers: [
                // Safe Haven Markers (Police, Hospitals, Shelters)
                for (final haven in _safeHavens.take(5))
                  Marker(
                    point: LatLng(haven.latitude, haven.longitude),
                    width: 38,
                    height: 38,
                    child: GestureDetector(
                      onTap: () => _showSafeHavenDetails(haven),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AuraColors.surface,
                          border: Border.all(
                            color: haven.type == SafeHavenType.police
                                ? AuraColors.cyan
                                : Colors.greenAccent,
                            width: 2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: (haven.type == SafeHavenType.police
                                      ? AuraColors.cyan
                                      : Colors.greenAccent)
                                  .withValues(alpha: 0.5),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                        child: Icon(
                          haven.type == SafeHavenType.police
                              ? Icons.local_police_rounded
                              : haven.type == SafeHavenType.hospital
                                  ? Icons.local_hospital_rounded
                                  : Icons.verified_user_rounded,
                          color: haven.type == SafeHavenType.police
                              ? AuraColors.cyan
                              : Colors.greenAccent,
                          size: 18,
                        ),
                      ),
                    ),
                  ),

                // Danger Zone Center Icons
                for (final zone in _dangerZones)
                  Marker(
                    point: LatLng(zone.latitude, zone.longitude),
                    width: 32,
                    height: 32,
                    child: Tooltip(
                      message:
                          '${zone.label} • Risk weight ${(zone.decayWeight * 100).round()}%',
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AuraColors.crimson.withValues(alpha: 0.9),
                          border: Border.all(color: Colors.white, width: 1.5),
                          boxShadow: [
                            BoxShadow(
                              color: AuraColors.crimson.withValues(alpha: 0.7),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.warning_amber_rounded,
                          color: Colors.white,
                          size: 16,
                        ),
                      ),
                    ),
                  ),

                // Active Destination Pin
                if (_selectedDestination != null)
                  Marker(
                    point: LatLng(
                      _selectedDestination!.latitude,
                      _selectedDestination!.longitude,
                    ),
                    width: 42,
                    height: 42,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AuraColors.cyan,
                        border: Border.all(color: Colors.white, width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: AuraColors.cyan.withValues(alpha: 0.8),
                            blurRadius: 12,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.flag_rounded,
                        color: AuraColors.background,
                        size: 20,
                      ),
                    ),
                  ),

                // User Current Location Marker
                Marker(
                  point: latLng,
                  width: 32,
                  height: 32,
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

        // 2. Subtle Top/Bottom Tactical Vignette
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

        // 3. Top Floating UI: Search Capsule + Quick Safe-Haven Chips
        Positioned(
          top: 12,
          left: 14,
          right: 14,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Search Capsule matching safe_route_map/code.html
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: AuraColors.surface.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 16,
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.explore_rounded,
                      color: AuraColors.cyan,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        onSubmitted: _handleSearchSubmitted,
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: const InputDecoration(
                          hintText: 'Ask and plan your routes...',
                          hintStyle: TextStyle(
                            color: AuraColors.onSurfaceVariant,
                            fontSize: 13,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(vertical: 8),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () {
                        if (_searchController.text.trim().isNotEmpty) {
                          _handleSearchSubmitted(_searchController.text);
                        } else if (_safeHavens.isNotEmpty) {
                          _selectSafeHavenDestination(_safeHavens.first);
                        }
                      },
                      borderRadius: BorderRadius.circular(999),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AuraColors.cyan.withValues(alpha: 0.15),
                          border: Border.all(
                            color: AuraColors.cyan.withValues(alpha: 0.4),
                          ),
                        ),
                        child: const Icon(
                          Icons.auto_awesome_rounded,
                          color: AuraColors.cyan,
                          size: 16,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 8),

              // Quick Safe-Haven & Map Mode Chips
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _QuickFilterChip(
                      icon: Icons.local_police_rounded,
                      label: 'Nearest Police HQ',
                      onTap: () {
                        final police = _safeHavens.firstWhere(
                          (h) => h.type == SafeHavenType.police,
                          orElse: () => _safeHavens.first,
                        );
                        _selectSafeHavenDestination(police);
                      },
                    ),
                    const SizedBox(width: 8),
                    _QuickFilterChip(
                      icon: Icons.local_hospital_rounded,
                      label: '24/7 Trauma Hospital',
                      onTap: () {
                        final hospital = _safeHavens.firstWhere(
                          (h) => h.type == SafeHavenType.hospital,
                          orElse: () => _safeHavens.first,
                        );
                        _selectSafeHavenDestination(hospital);
                      },
                    ),
                    const SizedBox(width: 8),
                    _QuickFilterChip(
                      icon: Icons.dark_mode_rounded,
                      label: _isDarkTacticalMap ? 'Tactical Dark' : 'Street Map',
                      onTap: () => setState(
                        () => _isDarkTacticalMap = !_isDarkTacticalMap,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _QuickFilterChip(
                      icon: Icons.my_location_rounded,
                      label: 'Recenter GPS',
                      onTap: () async {
                        await widget.onRequestLocation();
                        _recenter();
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // 4. Bottom AI Route Selection Drawer OR Active Navigation HUD
        Positioned(
          left: 14,
          right: 14,
          bottom: 12,
          child: _isNavigating
              ? _buildActiveNavigationHud(activeRoute)
              : _buildRouteSelectionDrawer(safestRoute, fastestRoute),
        ),
      ],
    );
  }

  Widget _buildRouteSelectionDrawer(
    NavigationRoute safest,
    NavigationRoute fastest,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AuraColors.background.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.55),
            blurRadius: 24,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Drawer Header & Collapse Handle
          InkWell(
            onTap: () => setState(() => _isDrawerMinimized = !_isDrawerMinimized),
            child: Column(
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(
                      Icons.route_rounded,
                      color: AuraColors.cyan,
                      size: 16,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'To: $_destinationLabel',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Icon(
                      _isDrawerMinimized
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: AuraColors.onSurfaceVariant,
                      size: 20,
                    ),
                  ],
                ),
              ],
            ),
          ),

          if (!_isDrawerMinimized) ...[
            const SizedBox(height: 10),

            // Option 1: Safest Route Card
            GestureDetector(
              onTap: () => setState(() => _selectedSafestRoute = true),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _selectedSafestRoute
                      ? AuraColors.surfaceHigh
                      : AuraColors.surface.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _selectedSafestRoute
                        ? AuraColors.cyan
                        : Colors.white.withValues(alpha: 0.1),
                    width: _selectedSafestRoute ? 1.5 : 1.0,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AuraColors.cyan.withValues(alpha: 0.18),
                        border: Border.all(
                          color: AuraColors.cyan.withValues(alpha: 0.45),
                        ),
                      ),
                      child: const Icon(
                        Icons.shield_rounded,
                        color: AuraColors.cyan,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            safest.title,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AuraColors.cyan,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${safest.subtitle} • ${safest.distanceKm} km',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AuraColors.onSurfaceVariant,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              '${safest.estimatedMinutes}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(width: 3),
                            const Text(
                              'MIN',
                              style: TextStyle(
                                color: AuraColors.onSurfaceVariant,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          '+${safest.extraMinutes} MINS',
                          style: const TextStyle(
                            color: AuraColors.cyan,
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 8),

            // Option 2: Fastest Route Card
            GestureDetector(
              onTap: () => setState(() => _selectedSafestRoute = false),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: !_selectedSafestRoute
                      ? AuraColors.crimsonContainer.withValues(alpha: 0.35)
                      : AuraColors.surface.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: !_selectedSafestRoute
                        ? AuraColors.crimson
                        : AuraColors.crimson.withValues(alpha: 0.35),
                    width: !_selectedSafestRoute ? 1.5 : 1.0,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AuraColors.crimson.withValues(alpha: 0.18),
                        border: Border.all(
                          color: AuraColors.crimson.withValues(alpha: 0.45),
                        ),
                      ),
                      child: const Icon(
                        Icons.bolt_rounded,
                        color: AuraColors.crimson,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            fastest.title,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AuraColors.crimson.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: AuraColors.crimson.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.warning_amber_rounded,
                                  color: AuraColors.crimson,
                                  size: 12,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    fastest.subtitle,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AuraColors.crimson,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          '${fastest.estimatedMinutes}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: 3),
                        const Text(
                          'MIN',
                          style: TextStyle(
                            color: AuraColors.onSurfaceVariant,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 10),

            // Begin Navigation CTA Button
            SizedBox(
              width: double.infinity,
              height: 46,
              child: OutlinedButton(
                onPressed: _startNavigation,
                style: OutlinedButton.styleFrom(
                  backgroundColor: AuraColors.surfaceHigh.withValues(alpha: 0.8),
                  foregroundColor: AuraColors.cyan,
                  side: BorderSide(
                    color: AuraColors.cyan.withValues(alpha: 0.65),
                    width: 1.5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Begin Navigation',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActiveNavigationHud(NavigationRoute activeRoute) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AuraColors.background.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AuraColors.cyan.withValues(alpha: 0.5)),
        boxShadow: [
          BoxShadow(
            color: AuraColors.cyan.withValues(alpha: 0.2),
            blurRadius: 20,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AuraColors.cyan.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.navigation_rounded,
                  color: AuraColors.cyan,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Active ${activeRoute.title} • ${activeRoute.estimatedMinutes} min (${activeRoute.distanceKm} km)',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AuraColors.cyan,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Heading to $_destinationLabel',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // 45-Minute Smart Transit Watch Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AuraColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(
                        Icons.timer_outlined,
                        color: _transitWatchActive
                            ? Colors.amberAccent
                            : AuraColors.onSurfaceVariant,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                      const Flexible(
                        child: Text(
                          'Smart Transit Watch',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  _formatTransitWatch(_transitWatchSecondsRemaining),
                  style: const TextStyle(
                    color: Colors.amberAccent,
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _stopNavigation(arrivedSafely: false),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AuraColors.onSurfaceVariant,
                    side: const BorderSide(color: Colors.white24),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    'Exit Route',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _stopNavigation(arrivedSafely: true),
                  icon: const Icon(Icons.check_circle_rounded, size: 16),
                  label: const Text(
                    'Arrived Safely',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.greenAccent.shade700,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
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
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
