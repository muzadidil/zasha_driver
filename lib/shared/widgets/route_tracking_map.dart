import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmap;
import 'package:latlong2/latlong.dart' as ll;
import 'package:url_launcher/url_launcher.dart';
import '../../core/location/location_tracking_controller.dart';

/// Baca posisi GPS mitra SATU KALI (bukan sampling terus) — pola sama
/// dengan `_menujuPickup` (order_detail_screen.dart, case-15 checkpoint).
/// Dipakai untuk snapshot rute ojek: GPS gagal (timeout/izin mati) →
/// return null diam-diam, widget fallback ke tanpa titik mitra.
Future<ll.LatLng?> _readOneShotPosition() async {
  try {
    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) return null;
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      return null;
    }
    final pos = await Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.high,
      timeLimit: const Duration(seconds: 5),
    );
    return ll.LatLng(pos.latitude, pos.longitude);
  } catch (_) {
    return null;
  }
}

/// Tracking map generic mitra — Google Map IN-APP dengan N waypoint bebas
/// (titik 1 → titik 2 → ... → tujuan akhir), dipakai untuk jastip
/// form-biasa (multi-pickup), jastip toko, dan ojek (case-29).
///
/// Rute digambar dari WAYPOINTS SAJA — posisi mitra (kalau ada) cuma
/// ditambahkan sebagai titik awal opsional. Sebelumnya polyline butuh
/// posisi GPS mitra dulu baru mau digambar (`driver == null` → skip total),
/// jadi kalau app belum dapat izin lokasi / GPS lambat, mitra tidak pernah
/// lihat rute sama sekali walau titik pickup/tujuan sudah lengkap. Pola ini
/// disamakan dengan `_JastipCustomerMap` (zasha_mobile) yang sudah benar:
/// rute dari titik-titik order dulu, lokasi user cuma pemanis tambahan.
class RouteTrackingMap extends ConsumerStatefulWidget {
  /// Titik-titik tujuan (urutan terjaga): pickup(s) lalu tujuan akhir.
  /// Minimal 1 titik. TIDAK termasuk posisi mitra.
  final List<ll.LatLng> waypoints;

  /// Label per waypoint (opsional, sejajar index dengan [waypoints]) —
  /// dipakai untuk info window & pemilihan icon (titik terakhir = tujuan,
  /// selain itu = pickup/toko).
  final List<String>? labels;

  /// Posisi mitra eksplisit (opsional). Kalau null, widget ambil posisi
  /// live dari [locationTrackingControllerProvider] (GPS HP sendiri).
  final ll.LatLng? driverLocation;

  /// Kalau true, cuma gambar rute SEKALI (snapshot) dan tidak subscribe ke
  /// perubahan posisi live — dipakai untuk ojek (case-29: "tidak perlu
  /// live tracking dulu, fokus ke polyline").
  final bool snapshotOnly;

  final EdgeInsets padding;

  const RouteTrackingMap({
    super.key,
    required this.waypoints,
    this.labels,
    this.driverLocation,
    this.snapshotOnly = false,
    this.padding = EdgeInsets.zero,
  });

  @override
  ConsumerState<RouteTrackingMap> createState() => _RouteTrackingMapState();
}

class _RouteTrackingMapState extends ConsumerState<RouteTrackingMap> {
  gmap.GoogleMapController? _mapCtrl;
  List<gmap.LatLng>? _route;
  ll.LatLng? _lastRouteOrigin;
  ll.LatLng? _snapshotDriver;
  bool _routeFetching = false;
  bool _boundsFitDone = false;
  gmap.BitmapDescriptor? _pickupIcon;
  gmap.BitmapDescriptor? _destinationIcon;

  static const double _routeRecalcMinMeters = 200;
  static const ll.Distance _distance = ll.Distance();

  @override
  void initState() {
    super.initState();
    storeMarkerIcon().then((icon) {
      if (mounted) setState(() => _pickupIcon = icon);
    });
    destinationMarkerIcon().then((icon) {
      if (mounted) setState(() => _destinationIcon = icon);
    });
    if (widget.snapshotOnly && widget.driverLocation == null) {
      _readOneShotPosition().then((pos) {
        if (mounted && pos != null) setState(() => _snapshotDriver = pos);
      });
    }
  }

  ll.LatLng? _resolveDriver() {
    if (widget.driverLocation != null) return widget.driverLocation;
    if (widget.snapshotOnly) return _snapshotDriver;
    return ref.watch(locationTrackingControllerProvider).lastPosition;
  }

  /// Titik asal rute: posisi mitra kalau ada, kalau tidak titik waypoint
  /// pertama jadi asal dan sisanya jadi tujuan — supaya rute TETAP tergambar
  /// meski GPS mitra belum tersedia (lihat docblock kelas).
  Future<void> _maybeFetchRoute(ll.LatLng? driver) async {
    final waypoints = widget.waypoints;
    if (_routeFetching) return;
    if (widget.snapshotOnly && _route != null) return;

    final List<ll.LatLng> routePoints;
    if (driver != null) {
      routePoints = [driver, ...waypoints];
    } else if (waypoints.length >= 2) {
      routePoints = waypoints;
    } else {
      return;
    }

    final origin = _lastRouteOrigin;
    final currentOrigin = routePoints.first;
    if (origin != null &&
        _distance(origin, currentOrigin) < _routeRecalcMinMeters &&
        _route != null) {
      return;
    }

    _routeFetching = true;
    _lastRouteOrigin = currentOrigin;
    final repo = ref.read(routeRepositoryProvider);
    final points = await repo.getRoute(routePoints);
    if (!mounted) {
      _routeFetching = false;
      return;
    }
    setState(() {
      _routeFetching = false;
      if (points != null) {
        _route = [
          for (final p in points) gmap.LatLng(p.latitude, p.longitude),
        ];
      }
    });
  }

  Future<void> _maybeFitBounds(List<gmap.LatLng> points) async {
    if (_boundsFitDone || _mapCtrl == null || points.length < 2) return;
    _boundsFitDone = true;
    double minLat = points.first.latitude, maxLat = points.first.latitude;
    double minLng = points.first.longitude, maxLng = points.first.longitude;
    for (final p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    await _mapCtrl!.animateCamera(
      gmap.CameraUpdate.newLatLngBounds(
        gmap.LatLngBounds(
          southwest: gmap.LatLng(minLat, minLng),
          northeast: gmap.LatLng(maxLat, maxLng),
        ),
        56,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final waypoints = widget.waypoints;
    final waypointPos = [
      for (final w in waypoints) gmap.LatLng(w.latitude, w.longitude),
    ];
    final driverLl = _resolveDriver();
    final driverPos = driverLl == null
        ? null
        : gmap.LatLng(driverLl.latitude, driverLl.longitude);

    if (!widget.snapshotOnly || _route == null) {
      _maybeFetchRoute(driverLl);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeFitBounds([...waypointPos, ?driverPos]);
    });

    final markers = <gmap.Marker>{
      for (var i = 0; i < waypointPos.length; i++)
        gmap.Marker(
          markerId: gmap.MarkerId('titik-$i'),
          position: waypointPos[i],
          icon: i == waypointPos.length - 1
              ? (_destinationIcon ??
                  gmap.BitmapDescriptor.defaultMarkerWithHue(
                    gmap.BitmapDescriptor.hueRed,
                  ))
              : (_pickupIcon ??
                  gmap.BitmapDescriptor.defaultMarkerWithHue(
                    gmap.BitmapDescriptor.hueOrange,
                  )),
          infoWindow: gmap.InfoWindow(
            title: widget.labels != null && i < widget.labels!.length
                ? widget.labels![i]
                : (i == waypointPos.length - 1 ? 'Tujuan' : 'Titik ${i + 1}'),
          ),
        ),
    };

    final polylines = <gmap.Polyline>{
      if (_route != null && _route!.length >= 2)
        gmap.Polyline(
          polylineId: const gmap.PolylineId('rute'),
          points: _route!,
          width: 5,
          color: AppColors.navy,
          startCap: gmap.Cap.roundCap,
          endCap: gmap.Cap.roundCap,
        )
      else if (waypointPos.length >= 2 || driverPos != null)
        gmap.Polyline(
          polylineId: const gmap.PolylineId('rute-lurus'),
          points: [?driverPos, ...waypointPos],
          width: 3,
          color: AppColors.navy.withValues(alpha: 0.45),
          patterns: [gmap.PatternItem.dash(24), gmap.PatternItem.gap(12)],
        ),
    };

    final initialTarget = driverPos ??
        (waypointPos.isNotEmpty ? waypointPos.first : const gmap.LatLng(0, 0));

    return Stack(
      fit: StackFit.expand,
      children: [
        gmap.GoogleMap(
          initialCameraPosition: gmap.CameraPosition(
            target: initialTarget,
            zoom: 14,
          ),
          onMapCreated: (c) => _mapCtrl = c,
          padding: widget.padding,
          markers: markers,
          polylines: polylines,
          myLocationEnabled: true,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          mapToolbarEnabled: false,
          compassEnabled: false,
        ),
        Positioned(
          bottom: widget.padding.bottom + 12,
          right: 12,
          child: FloatingActionButton(
            mini: true,
            heroTag: 'route-tracking-nav',
            backgroundColor: Colors.white,
            elevation: 4,
            onPressed: () => _openGoogleMaps(context, driverLl),
            child: const Icon(
              Icons.navigation_rounded,
              color: AppColors.navy,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openGoogleMaps(
    BuildContext context,
    ll.LatLng? driverLocation,
  ) async {
    final waypoints = widget.waypoints;
    if (waypoints.isEmpty) return;
    final destination = waypoints.last;
    final middle = waypoints.sublist(0, waypoints.length - 1);

    String url = 'https://www.google.com/maps/dir/?api=1';
    if (driverLocation != null) {
      url += '&origin=${driverLocation.latitude},${driverLocation.longitude}';
    }
    url += '&destination=${destination.latitude},${destination.longitude}';
    if (middle.isNotEmpty) {
      url +=
          '&waypoints=${middle.map((w) => '${w.latitude},${w.longitude}').join('|')}';
    }

    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal buka Google Maps: $e')),
        );
      }
    }
  }
}
