import 'package:zasha_core/zasha_core.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmap;
import 'package:latlong2/latlong.dart' as ll;
import 'package:url_launcher/url_launcher.dart';
import '../../../core/config/polling_config.dart';
import '../../../core/location/location_tracking_controller.dart';
import '../../bidding/data/bidding_mitra_repository.dart';
import '../../bidding/domain/bidding_order_mitra.dart';
import 'board_detail_provider.dart';
import 'widgets/order_action_sheets.dart';
import 'widgets/pin_verbal_confirm_sheet.dart';

/// Tracking order winner mitra — layout gaya Gojek driver:
/// Google Map full-screen in-app (posisi mitra realtime + marker pelanggan
/// + rute), bottom sheet draggable berisi info pelanggan/harga/status, dan
/// action bar (slide to confirm) di bawah.
///
/// Reuse [boardDetailProvider] — backend auto-switch audience ke
/// `mitra_active` saat order.zasha_id == auth user, jadi HP & alamat full.
class TrackingScreen extends ConsumerStatefulWidget {
  final String orderId; // UUID
  const TrackingScreen({super.key, required this.orderId});

  @override
  ConsumerState<TrackingScreen> createState() => _TrackingScreenState();
}

class _TrackingScreenState extends ConsumerState<TrackingScreen>
    with WidgetsBindingObserver {
  bool _appInForeground = true;

  // Polling fallback — websocket (Reverb) bisa mati di shared hosting;
  // tanpa ini perubahan status order tidak sampai ke layar tracking.
  Timer? _fallbackPoll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Refresh saat layar dibuka. Update instan via event Reverb
    // (OrderSepakat/OrderDibatalkan via PusherController), PLUS polling
    // fallback (interval dari PollingConfig — admin atur via Filament)
    // selama order belum final.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pollOnce();
      _syncLocationTracking();
    });
    _fallbackPoll = Timer.periodic(PollingConfig.interval, (_) {
      if (!mounted || !PollingConfig.trackingEnabled || !_appInForeground) {
        return;
      }
      final detail =
          ref.read(boardDetailProvider(widget.orderId)).valueOrNull;
      if (detail != null && detail.order.isFinal) return;
      _pollOnce();
    });
  }

  @override
  void dispose() {
    _fallbackPoll?.cancel();
    // Stop GPS sampling pas leave screen — TAPI guard biar gak kill sampling
    // yang masih dibutuhkan order_detail_screen untuk order yang sama. Cuma
    // stop kalau status order udah BUKAN sepakat. Status masih sepakat =
    // biarkan; screen lain / status transition via ref.listen yang nanti
    // stop. Controller idempotent jadi aman dipanggil.
    final detail =
        ref.read(boardDetailProvider(widget.orderId)).valueOrNull;
    if (detail == null ||
        detail.order.status != BiddingOrderMitra.statusSepakat) {
      ref.read(locationTrackingControllerProvider.notifier).stop();
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Refresh SEKALI saat app kembali ke foreground — bukan loop.
    final inForeground = state == AppLifecycleState.resumed;
    if (_appInForeground != inForeground) {
      _appInForeground = inForeground;
      _syncLocationTracking();
      if (inForeground) _pollOnce();
    }
  }

  /// Sync GPS sampling sesuai status order + app foreground. Sampling aktif
  /// kalau: app foreground + status order = sepakat. Status berubah / leave
  /// screen / app background → stop. Controller idempotent: pemanggilan
  /// `start` ulang dengan uuid sama = noop.
  ///
  /// Guard "Jastip multi-lokasi" (case-15) DIHAPUS (case-22) — jastip
  /// sudah tidak pernah mendarat di tracking_screen sama sekali sejak
  /// status `sepakat` (lihat order_detail_screen.dart
  /// `_maybeRedirectToTracking`), jadi order di sini SELALU bukan jastip.
  void _syncLocationTracking() {
    if (!mounted) return;
    final detail =
        ref.read(boardDetailProvider(widget.orderId)).valueOrNull;
    final order = detail?.order;
    final shouldTrack =
        _appInForeground && (order?.status == BiddingOrderMitra.statusSepakat);
    final notifier = ref.read(locationTrackingControllerProvider.notifier);
    if (shouldTrack) {
      notifier.start(widget.orderId);
    } else {
      notifier.stop();
    }
  }

  void _pollOnce() {
    if (!mounted) return;
    // GANTI dari silentRefresh() → invalidate(). Alasan: keluar-masuk
    // screen (yang trigger build ulang) terbukti dapat status terbaru,
    // tapi silentRefresh() entah kenapa tidak update di lapangan.
    // invalidate() maksa build() ulang via jalur yang kebukti jalan.
    // valueOrNull pattern di build tetap pertahankan no-flicker.
    ref.invalidate(boardDetailProvider(widget.orderId));
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(boardDetailProvider(widget.orderId));

    // Re-sync GPS sampling saat status order berubah dari sepakat → !sepakat
    // (PIN sukses → selesai, atau batal) — bukan terkait polling lagi.
    ref.listen<AsyncValue<BoardDetailResult>>(
      boardDetailProvider(widget.orderId),
      (prev, next) {
        final prevStatus = prev?.valueOrNull?.order.status;
        final nextStatus = next.valueOrNull?.order.status;
        if (prevStatus != nextStatus) _syncLocationTracking();
      },
    );

    // Snackbar 1x kalau permission lokasi ditolak. Controller set flag,
    // listener tampilin snackbar, lalu acknowledge biar flag reset.
    ref.listen<LocationTrackingState>(
      locationTrackingControllerProvider,
      (prev, next) {
        if (next.permissionDenied && !(prev?.permissionDenied ?? false)) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Aktifkan izin lokasi untuk berbagi posisi ke pelanggan.',
              ),
              backgroundColor: AppColors.warning,
              behavior: SnackBarBehavior.floating,
            ),
          );
          ref
              .read(locationTrackingControllerProvider.notifier)
              .acknowledgePermissionDenied();
        }
      },
    );

    // Pakai data TERAKHIR (valueOrNull) supaya body & bottomNavigationBar
    // tidak kolaps ke kosong saat refetch (lihat catatan lama).
    final detail = detailAsync.valueOrNull;

    if (detail == null) {
      if (detailAsync.hasError) {
        final err = detailAsync.error;
        return Scaffold(
          backgroundColor: AppColors.bgWash,
          body: _ErrorScaffold(
            message:
                err is ApiException ? err.message : 'Gagal memuat order.',
            onRetry: () =>
                ref.invalidate(boardDetailProvider(widget.orderId)),
          ),
        );
      }
      return const Scaffold(
        backgroundColor: AppColors.bgWash,
        body: _LoadingScaffold(),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.bgWash,
      body: Stack(
        children: [
          // ── Peta full-screen (Google Map in-app, realtime) ─────────────
          Positioned.fill(
            child: _TrackingMap(order: detail.order),
          ),
          // ── Back button overlay (kiri-atas) ───────────────────────────
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 12,
            child: Material(
              color: Colors.white,
              shape: const CircleBorder(),
              elevation: 4,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () {
                  final r = GoRouter.of(context);
                  if (r.canPop()) {
                    r.pop();
                  } else {
                    r.go('/aktif');
                  }
                },
                child: const Padding(
                  padding: EdgeInsets.all(10),
                  child: Icon(
                    Icons.arrow_back_rounded,
                    color: AppColors.slate800,
                    size: 22,
                  ),
                ),
              ),
            ),
          ),
          // ── Badge "Lokasi dibagi" (kanan-atas) ────────────────────────
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            right: 12,
            child: const _LocationBadge(),
          ),
          // ── Bottom sheet draggable gaya Gojek ─────────────────────────
          _TrackingSheet(uuid: widget.orderId, order: detail.order),
        ],
      ),
      bottomNavigationBar:
          _BottomBar(uuid: widget.orderId, order: detail.order),
    );
  }
}

// ═════════════════════════════ PETA ═══════════════════════════════════════

/// Google Map in-app: posisi mitra pakai blue dot bawaan Google Maps
/// (realtime dari GPS lokal — sumber sama dengan yang dikirim ke pelanggan),
/// marker pelanggan, rute Google Directions. Kamera auto-follow posisi mitra;
/// geser manual mematikan follow, tombol recenter menyalakannya lagi.
class _TrackingMap extends ConsumerStatefulWidget {
  final BiddingOrderMitra order;
  const _TrackingMap({required this.order});

  @override
  ConsumerState<_TrackingMap> createState() => _TrackingMapState();
}

class _TrackingMapState extends ConsumerState<_TrackingMap> {
  gmap.GoogleMapController? _mapCtrl;
  List<gmap.LatLng>? _route;
  ll.LatLng? _lastRouteOrigin;
  bool _routeFetching = false;
  bool _follow = true;
  bool _didInitialFit = false;
  // True selama kita sendiri yang menggerakkan kamera — supaya
  // onCameraMoveStarted bisa bedakan gesture user vs animasi program.
  bool _programmaticMove = false;
  gmap.BitmapDescriptor? _storeIcon;
  gmap.BitmapDescriptor? _pelangganIcon;

  // Seed instan dari cache OS (Geolocator.getLastKnownPosition) — dipakai
  // sebagai driverPos SEMENTARA selagi locationTrackingController menunggu
  // fix GPS pertamanya sendiri (yang selalu mulai dari null tiap kali
  // start() dipanggil, lihat LocationTrackingController.start). Tanpa ini,
  // polyline & marker mitra kosong total di beberapa detik pertama setelah
  // order di-accept / screen dibuka.
  ll.LatLng? _seedPosition;

  static const _distance = ll.Distance();
  static const double _routeRecalcMinMeters = 200;
  // Default center Gresik — dipakai kalau lokasi pelanggan belum ada.
  static const _fallbackCenter = gmap.LatLng(-7.1566, 112.6551);

  @override
  void initState() {
    super.initState();
    storeMarkerIcon().then((icon) {
      if (mounted) setState(() => _storeIcon = icon);
    });
    destinationMarkerIcon().then((icon) {
      if (mounted) setState(() => _pelangganIcon = icon);
    });
    Geolocator.getLastKnownPosition().then((pos) {
      if (!mounted || pos == null) return;
      // Cuma buat tampilan (marker + fallback garis lurus) — TIDAK fetch
      // rute di sini biar tidak dobel call. Request rute asli tetap nunggu
      // posisi live pertama dari locationTrackingController (lihat
      // ref.listen di build()).
      setState(() {
        _seedPosition = ll.LatLng(pos.latitude, pos.longitude);
      });
    });
  }

  gmap.LatLng? get _customerPos {
    final lat = widget.order.lokasiLat;
    final lng = widget.order.lokasiLng;
    if (lat == null || lng == null) return null;
    return gmap.LatLng(lat, lng);
  }

  /// Titik penjemputan/belanja (kategori jastip/kurir) — null untuk
  /// kategori biasa. Kalau ada, rute jadi 3 waypoint: mitra → pickup →
  /// pelanggan, plus marker oranye di peta.
  gmap.LatLng? get _pickupPos {
    final lat = widget.order.pickupLat;
    final lng = widget.order.pickupLng;
    if (lat == null || lng == null) return null;
    return gmap.LatLng(lat, lng);
  }

  /// Fetch rute Google Directions — waypoint: driver (kalau posisinya
  /// tersedia) → [pickup kalau ada] → pelanggan. Rute TETAP diambil dari
  /// pickup→pelanggan walau posisi GPS mitra belum ada (izin lokasi belum
  /// diberikan / GPS lambat) — sebelumnya method ini cuma pernah dipanggil
  /// dari listener posisi live, jadi tanpa GPS mitra, rute (bahkan garis
  /// putus-putus fallback) tidak pernah muncul sama sekali. Refetch kalau
  /// driver bergeser >200m dari origin rute terakhir.
  Future<void> _maybeFetchRoute(ll.LatLng? driver) async {
    final customer = _customerPos;
    if (customer == null || _routeFetching) return;
    final origin = _lastRouteOrigin;
    if (driver != null &&
        origin != null &&
        _distance(origin, driver) < _routeRecalcMinMeters &&
        _route != null) {
      return;
    }
    if (driver == null && _route != null) return;
    _routeFetching = true;
    _lastRouteOrigin = driver;
    final pickup = _pickupPos;
    final repo = ref.read(routeRepositoryProvider);
    final points = await repo.getRoute([
      ?driver,
      if (pickup != null) ll.LatLng(pickup.latitude, pickup.longitude),
      ll.LatLng(customer.latitude, customer.longitude),
    ]);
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

  Future<void> _animateTo(gmap.LatLng target, {double zoom = 16}) async {
    final ctrl = _mapCtrl;
    if (ctrl == null) return;
    _programmaticMove = true;
    await ctrl.animateCamera(
      gmap.CameraUpdate.newLatLngZoom(target, zoom),
    );
  }

  /// Fit bounds driver+pickup+pelanggan sekali di awal (semua titik yang
  /// tersedia kelihatan). Pickup ikut dihitung kalau order jastip/kurir.
  Future<void> _initialFit(ll.LatLng? driver) async {
    if (_didInitialFit || _mapCtrl == null) return;
    final customer = _customerPos;
    final points = <gmap.LatLng>[
      if (driver != null) gmap.LatLng(driver.latitude, driver.longitude),
      ?_pickupPos,
      ?customer,
    ];
    if (points.length >= 2) {
      _didInitialFit = true;
      _programmaticMove = true;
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
          72,
        ),
      );
    } else if (customer != null) {
      _didInitialFit = true;
      await _animateTo(customer, zoom: 15);
    }
  }

  @override
  Widget build(BuildContext context) {
    final driverLl = ref.watch(
      locationTrackingControllerProvider.select((s) => s.lastPosition),
    );

    // Posisi driver berubah → follow kamera (kalau follow aktif) + cek rute.
    ref.listen<ll.LatLng?>(
      locationTrackingControllerProvider.select((s) => s.lastPosition),
      (prev, next) {
        if (next == null) return;
        _maybeFetchRoute(next);
        if (!_didInitialFit) {
          _initialFit(next);
        } else if (_follow) {
          _animateTo(gmap.LatLng(next.latitude, next.longitude));
        }
      },
    );

    final customer = _customerPos;
    final effectiveDriverLl = driverLl ?? _seedPosition;
    final driverPos = effectiveDriverLl == null
        ? null
        : gmap.LatLng(effectiveDriverLl.latitude, effectiveDriverLl.longitude);

    // Rute tetap diambil dari pickup/pelanggan walau GPS mitra belum ada
    // (lihat docblock _maybeFetchRoute) — panggil eager di build(), bukan
    // cuma nunggu listener posisi live yang bisa tidak pernah trigger.
    if (_route == null && !_routeFetching) {
      _maybeFetchRoute(effectiveDriverLl);
    }

    final pickup = _pickupPos;

    final markers = <gmap.Marker>{
      if (customer != null)
        gmap.Marker(
          markerId: const gmap.MarkerId('pelanggan'),
          position: customer,
          icon: _pelangganIcon ??
              gmap.BitmapDescriptor.defaultMarkerWithHue(
                gmap.BitmapDescriptor.hueRed,
              ),
          infoWindow: gmap.InfoWindow(
            title: widget.order.pelanggan.nama,
            snippet: widget.order.alamat ?? widget.order.alamatArea,
          ),
        ),
      // Titik penjemputan/belanja (kategori jastip/kurir) — oranye, sama
      // konvensi warna dengan RouteTrackingMap (toko = hueOrange).
      if (pickup != null)
        gmap.Marker(
          markerId: const gmap.MarkerId('pickup'),
          position: pickup,
          icon: _storeIcon ??
              gmap.BitmapDescriptor.defaultMarkerWithHue(
                gmap.BitmapDescriptor.hueOrange,
              ),
          infoWindow: gmap.InfoWindow(
            title: 'Penjemputan / Belanja',
            snippet: widget.order.alamatPickup,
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
      else if (customer != null && (driverPos != null || pickup != null))
        // Fallback garis lurus tipis selama rute Google Directions belum
        // ada — lewat titik penjemputan dulu kalau ada. Tetap digambar
        // walau posisi GPS mitra belum tersedia (pickup → pelanggan saja).
        gmap.Polyline(
          polylineId: const gmap.PolylineId('rute-lurus'),
          points: [?driverPos, ?pickup, customer],
          width: 3,
          color: AppColors.navy.withValues(alpha: 0.45),
          patterns: [gmap.PatternItem.dash(24), gmap.PatternItem.gap(12)],
        ),
    };

    return Stack(
      children: [
        gmap.GoogleMap(
          initialCameraPosition: gmap.CameraPosition(
            target: customer ?? _fallbackCenter,
            zoom: 14.5,
          ),
          onMapCreated: (c) {
            _mapCtrl = c;
            _initialFit(effectiveDriverLl);
          },
          markers: markers,
          polylines: polylines,
          // Blue dot bawaan Google Maps untuk posisi mitra sendiri — sama
          // pola dengan zasha_mobile (OrderFlowMap / matched_screen.dart).
          myLocationEnabled: true,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          mapToolbarEnabled: false,
          compassEnabled: false,
          onCameraMoveStarted: () {
            // Gesture user (bukan animasi program) → matikan follow.
            if (!_programmaticMove && _follow) {
              setState(() => _follow = false);
            }
          },
          onCameraIdle: () => _programmaticMove = false,
        ),
        // Tombol recenter — muncul saat follow mati (user geser peta).
        if (!_follow)
          Positioned(
            right: 14,
            bottom: MediaQuery.sizeOf(context).height * 0.42 + 16,
            child: Material(
              color: Colors.white,
              shape: const CircleBorder(),
              elevation: 4,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () {
                  setState(() => _follow = true);
                  final d = ref
                      .read(locationTrackingControllerProvider)
                      .lastPosition;
                  if (d != null) {
                    _animateTo(gmap.LatLng(d.latitude, d.longitude));
                  } else if (customer != null) {
                    _animateTo(customer, zoom: 15);
                  }
                },
                child: const Padding(
                  padding: EdgeInsets.all(11),
                  child: Icon(
                    Icons.my_location_rounded,
                    color: AppColors.navy,
                    size: 22,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ═══════════════════════ BOTTOM SHEET GAYA GOJEK ══════════════════════════

class _TrackingSheet extends StatelessWidget {
  final String uuid;
  final BiddingOrderMitra order;
  const _TrackingSheet({required this.uuid, required this.order});

  @override
  Widget build(BuildContext context) {
    final desc = (order.title?.isNotEmpty ?? false)
        ? order.title!
        : (order.deskripsi ?? '—');

    return DraggableScrollableSheet(
      initialChildSize: 0.40,
      minChildSize: 0.24,
      maxChildSize: 0.86,
      builder: (context, scrollCtrl) => Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 24,
              offset: const Offset(0, -6),
            ),
          ],
        ),
        child: ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
          children: [
            // Grabber
            Center(
              child: Container(
                width: 44,
                height: 4.5,
                decoration: BoxDecoration(
                  color: AppColors.slate200,
                  borderRadius: BorderRadius.circular(100),
                ),
              ),
            ),
            const SizedBox(height: 14),
            // Status + harga — baris utama gaya Gojek (harga gede kanan).
            Row(
              children: [
                _StatusBadge(status: order.status),
                const Spacer(),
                Text(
                  Formatters.rupiah(order.hargaSepakat ?? order.hargaAjuan),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                    color: AppColors.slate800,
                    letterSpacing: -0.4,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Text(
                  order.kategori.nama,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.slate600,
                  ),
                ),
                const Spacer(),
                Text(
                  'Bayar: ${order.metodeBayar ?? 'Cash'}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.goldDark,
                  ),
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Divider(height: 1, color: AppColors.slate100),
            ),
            // Kartu pelanggan gaya Gojek: avatar + nama + alamat, tombol
            // chat & telepon bulat di kanan.
            _CustomerRow(order: order),
            // Alamat penjemputan/belanja (kategori jastip/kurir) — mitra
            // harus tahu belanja/jemput ke mana sebelum ke pelanggan.
            if ((order.alamatPickup ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF6E8),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFF5D9A8)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.storefront_rounded,
                      size: 18,
                      color: Color(0xFF977100),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'PENJEMPUTAN / BELANJA',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                              color: Color(0xFFA07700),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            order.alamatPickup!,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.slate800,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Divider(height: 1, color: AppColors.slate100),
            ),
            // Deskripsi order
            const Text(
              'Detail Order',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: AppColors.slate800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              desc,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AppColors.slate600,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            // Status steps (dipertahankan dari layar lama)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.bgWash,
                borderRadius: BorderRadius.circular(16),
              ),
              child: _StatusSteps(status: order.status),
            ),
          ],
        ),
      ),
    );
  }
}

/// Baris pelanggan: avatar inisial + nama + alamat + tombol chat/telepon
/// bulat (ikon gaya Gojek).
class _CustomerRow extends StatelessWidget {
  final BiddingOrderMitra order;
  const _CustomerRow({required this.order});

  Future<void> _telepon(BuildContext context) async {
    final hp = order.pelanggan.hp;
    if (hp == null || hp.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Nomor pelanggan belum tersedia.'),
      ));
      return;
    }
    final uri = Uri.parse('tel:$hp');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Tidak bisa membuka aplikasi telepon.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final nama = order.pelanggan.nama;
    final canChat = (order.id ?? 0) > 0;
    return Row(
      children: [
        CircleAvatar(
          radius: 24,
          backgroundColor: AppColors.navySoft,
          child: Text(
            nama.isEmpty ? '?' : nama[0].toUpperCase(),
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.slate800,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                nama,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14.5,
                  color: AppColors.slate800,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 1.5),
                    child: Icon(
                      Icons.location_on_rounded,
                      size: 13,
                      color: AppColors.danger,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Expanded(
                    child: Text(
                      order.alamat ?? order.alamatArea ?? '—',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: AppColors.slate600,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        // Tombol chat & telepon bulat gaya Gojek.
        _RoundAction(
          icon: Icons.forum_rounded,
          enabled: canChat,
          onTap: canChat
              ? () => context.push(
                    '/chat/${order.id}',
                    extra: {'pelangganNama': order.pelanggan.nama},
                  )
              : null,
        ),
        const SizedBox(width: 8),
        _RoundAction(
          icon: Icons.call_rounded,
          enabled: true,
          onTap: () => _telepon(context),
        ),
      ],
    );
  }
}

class _RoundAction extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final VoidCallback? onTap;
  const _RoundAction({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: enabled ? AppColors.navySoft : AppColors.slate100,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(11),
          child: Icon(
            icon,
            size: 20,
            color: enabled ? AppColors.slate800 : AppColors.slate400,
          ),
        ),
      ),
    );
  }
}

class _LocationBadge extends ConsumerWidget {
  const _LocationBadge();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTracking = ref.watch(
      locationTrackingControllerProvider.select((s) => s.isTracking),
    );
    if (!isTracking) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.success,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppColors.success.withValues(alpha: 0.3),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: const [
          Icon(
            Icons.my_location_rounded,
            size: 14,
            color: Colors.white,
          ),
          SizedBox(width: 6),
          Text(
            'Lokasi dibagi',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusSteps extends StatelessWidget {
  final String status;
  const _StatusSteps({required this.status});

  // Alur baru (backend): sepakat → PIN → SELESAI langsung (tidak via
  // berjalan). Step 'Sedang dikerjakan' dibuang. Status berjalan kalau
  // muncul (legacy / race) dipetakan ke step 1 (Selesai) defensively.
  static const _steps = [
    ('Menunggu konfirmasi PIN', 'Minta PIN ke pelanggan, lalu input di app'),
    ('Selesai', 'Order tuntas, tunggu rating pelanggan'),
  ];

  int get _activeIdx {
    switch (status) {
      case BiddingOrderMitra.statusSepakat:
        return 0;
      case BiddingOrderMitra.statusBerjalan:
      case BiddingOrderMitra.statusSelesai:
        return 1;
      default:
        return -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeIdx;
    return Column(
      children: List.generate(_steps.length, (i) {
        final done = active >= 0 && i <= active;
        final isActive = i == active;
        final last = i == _steps.length - 1;
        return _StepTile(
          title: _steps[i].$1,
          subtitle: _steps[i].$2,
          done: done,
          active: isActive,
          isLast: last,
        );
      }),
    );
  }
}

class _BottomBar extends ConsumerWidget {
  final String uuid;
  final BiddingOrderMitra order;
  const _BottomBar({required this.uuid, required this.order});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 20,
              offset: const Offset(0, -4),
            ),
          ],
        ),
        child: _content(context, ref),
      ),
    );
  }

  Widget _content(BuildContext context, WidgetRef ref) {
    if (order.isSepakat) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SlideToConfirm(
            label: 'Saya sudah berada di titik lokasi',
            // Jastip/Ojek/Kurir → PIN pertama 4-digit verbal-only (swipe,
            // case 14 + case 21 perluasan kurir). Kategori Umum → tetap
            // form input PIN 6-digit tervalidasi.
            onConfirmed: () => order.kategori.pinVerbalOnly
                ? showPinVerbalConfirmSheet(
                    context,
                    uuid,
                    pin: order.pinVerbal,
                    order: order,
                  )
                : showPinConfirmSheet(context, uuid),
          ),
        ],
      );
    }

    // Alur baru: PIN sukses → status langsung SELESAI (tidak via berjalan).
    // Fold isBerjalan ke isSelesai defensively biar legacy/race state
    // berjalan tetap nampilin UI rating, bukan fallback "tidak ada aksi".
    if (order.isSelesai || order.isBerjalan) {
      final rated = ref.watch(ratedOrdersProvider).contains(uuid);
      if (rated) {
        // Sudah dinilai di session ini — info read-only.
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.success.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: const [
              Icon(Icons.star_rounded,
                  size: 18, color: AppColors.success),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Sudah kamu nilai. Terima kasih!',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.success,
                  ),
                ),
              ),
            ],
          ),
        );
      }
      // Belum dinilai — tombol Beri Nilai (jaga-jaga kalau auto-open
      // habis PIN ke-skip / user navigate ulang).
      return SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: () => showRatingPelangganSheet(context, uuid),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.success,
            padding: const EdgeInsets.symmetric(vertical: 16),
          ),
          child: const Text(
            'Beri Nilai Pelanggan',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
        ),
      );
    }

    // Status batal / expired / lainnya
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.slate200,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: AppColors.slate600,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Order ini berstatus ${order.status} — tidak ada aksi lagi.',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.slate800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadingScaffold extends StatelessWidget {
  const _LoadingScaffold();
  @override
  Widget build(BuildContext context) => const Center(
        child: CircularProgressIndicator(color: AppColors.slate800),
      );
}

class _ErrorScaffold extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorScaffold({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Icon(
                Icons.cloud_off_rounded,
                size: 40,
                color: AppColors.danger,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Gagal memuat order',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppColors.slate800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.slate600,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: onRetry,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.navy,
              ),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Coba Lagi'),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String status;
  const _StatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final (label, color) = _look();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: color,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }

  (String, Color) _look() {
    switch (status) {
      case BiddingOrderMitra.statusSepakat:
        return ('MENUNGGU PIN', AppColors.warning);
      case BiddingOrderMitra.statusBerjalan:
        return ('BERJALAN', AppColors.success);
      case BiddingOrderMitra.statusSelesai:
        return ('SELESAI', AppColors.success);
      case BiddingOrderMitra.statusBatal:
        return ('BATAL', AppColors.danger);
      case BiddingOrderMitra.statusExpired:
        return ('EXPIRED', AppColors.slate400);
      default:
        return (status.toUpperCase(), AppColors.slate600);
    }
  }
}

class _StepTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool done;
  final bool active;
  final bool isLast;
  const _StepTile({
    required this.title,
    required this.subtitle,
    required this.done,
    required this.active,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    final color = done ? AppColors.success : AppColors.slate200;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color: AppColors.success.withValues(alpha: 0.3),
                            blurRadius: 14,
                            spreadRadius: 2,
                          ),
                        ]
                      : null,
                ),
                child: Icon(
                  done ? Icons.check_rounded : Icons.circle,
                  color: Colors.white,
                  size: 16,
                ),
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 2,
                    color: done ? AppColors.success : AppColors.slate200,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: done ? AppColors.slate800 : AppColors.slate400,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.slate600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
