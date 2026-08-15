import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import '../../bidding/data/bidding_mitra_repository.dart';
import '../data/alamat_repository.dart';
import '../data/lokasi_mode.dart';
import '../data/places_repository.dart';
import 'map_picker_screen.dart';
import 'profile_provider.dart';

/// Lokasi Operasional — daftar alamat tersimpan mitra + tambah/ubah/hapus/
/// jadikan default. Alamat dipilih lewat map picker (OSM + autocomplete via
/// proxy /v1/zasha/places). Backend: /v1/zasha/alamats (max 5).
class LokasiScreen extends ConsumerStatefulWidget {
  const LokasiScreen({super.key});

  @override
  ConsumerState<LokasiScreen> createState() => _LokasiScreenState();
}

class _LokasiScreenState extends ConsumerState<LokasiScreen> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(alamatsProvider);
    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        title: const Text('Lokasi Operasional'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => context.pop(),
        ),
      ),
      body: Stack(
        children: [
          RefreshIndicator(
            color: AppColors.slate800,
            onRefresh: () async {
              ref.invalidate(alamatsProvider);
              await ref.read(alamatsProvider.future);
            },
            child: async.when(
              loading: () => const Center(
                child: CircularProgressIndicator(color: AppColors.slate800),
              ),
              error: (err, _) => _ErrorView(
                message: err is ApiException
                    ? err.message
                    : 'Gagal memuat alamat.',
                onRetry: () => ref.invalidate(alamatsProvider),
              ),
              data: (result) => _content(result),
            ),
          ),
          if (_busy)
            const ColoredBox(
              color: Color(0x33000000),
              child: Center(
                child: CircularProgressIndicator(color: AppColors.slate800),
              ),
            ),
        ],
      ),
    );
  }

  Widget _content(AlamatListResult result) {
    final alamats = result.alamats;
    final defaultAlamat = alamats.where((a) => a.isDefault).firstOrNull;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        _GpsQuickSetCard(
          defaultAlamat: defaultAlamat,
          onSaved: () {
            ref.invalidate(alamatsProvider);
            ref.invalidate(profileProvider);
          },
        ),
        const SizedBox(height: 12),
        const _LokasiOperasiKurirCard(),
        const SizedBox(height: 12),
        const _LokasiModeCard(),
        const SizedBox(height: 16),
        if (alamats.isEmpty)
          _emptyState()
        else
          ...alamats.map((a) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _AlamatCard(
                  alamat: a,
                  onSetDefault: a.isDefault ? null : () => _setDefault(a),
                  onEdit: () => _editAlamat(a),
                  onDelete: () => _deleteAlamat(a),
                ),
              )),
        const SizedBox(height: 4),
        if (result.isFull)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.warning.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'Maksimal ${result.max} alamat tersimpan. Hapus yang tidak '
              'terpakai untuk menambah yang baru.',
              style: const TextStyle(fontSize: 12, color: AppColors.slate600),
            ),
          )
        else
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _busy ? null : _addAlamat,
              icon: const Icon(Icons.add_location_alt_rounded, size: 18),
              label: Text(
                alamats.isEmpty ? 'Tambah Lokasi Operasional' : 'Tambah Alamat',
              ),
            ),
          ),
        const SizedBox(height: 16),
        _infoCard(
          icon: Icons.adjust_rounded,
          label: 'Radius operasional',
          value: '10 km dari lokasi default',
        ),
        const SizedBox(height: 8),
        const Text(
          'Alamat default dipakai sebagai titik acuan jarak order. Kamu bisa '
          'simpan beberapa lokasi (mis. rumah, pos mangkal).',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: AppColors.slate400, height: 1.5),
        ),
      ],
    );
  }

  Widget _emptyState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.slate200),
      ),
      child: const Column(
        children: [
          Icon(Icons.location_off_rounded, size: 44, color: AppColors.slate400),
          SizedBox(height: 10),
          Text(
            'Belum ada lokasi tersimpan',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: AppColors.slate800,
            ),
          ),
          SizedBox(height: 4),
          Text(
            'Tambahkan lokasi operasionalmu agar order terdekat lebih mudah '
            'ditemukan.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: AppColors.slate600, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _infoCard({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.navy.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: AppColors.slate800),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.slate400,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.slate800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  Future<void> _addAlamat() async {
    final isFirst = (ref.read(alamatsProvider).valueOrNull?.total ?? 0) == 0;
    final picked = await Navigator.of(context).push<MapPickerResult>(
      MaterialPageRoute(builder: (_) => const MapPickerScreen()),
    );
    if (picked == null || !mounted) return;
    final form = await _showLabelForm(
      alamatPreview: picked.alamat,
      initialDefault: isFirst,
      lockDefault: isFirst,
    );
    if (form == null || !mounted) return;
    await _runAction(
      () => ref.read(alamatRepositoryProvider).createAlamat(
            label: form.label,
            alamat: picked.alamat,
            lokasiLat: picked.lat,
            lokasiLng: picked.lng,
            isDefault: form.isDefault,
          ),
      success: 'Alamat "${form.label}" disimpan.',
    );
  }

  Future<void> _editAlamat(MitraAlamat a) async {
    final ({double lat, double lng})? initial =
        a.hasCoord ? (lat: a.lokasiLat!, lng: a.lokasiLng!) : null;
    final picked = await Navigator.of(context).push<MapPickerResult>(
      MaterialPageRoute(builder: (_) => MapPickerScreen(initial: initial)),
    );
    if (picked == null || !mounted) return;
    final form = await _showLabelForm(
      alamatPreview: picked.alamat,
      initialLabel: a.label,
      initialDefault: a.isDefault,
      lockDefault: a.isDefault, // default tidak bisa di-uncheck dari sini
    );
    if (form == null || !mounted) return;
    await _runAction(
      () => ref.read(alamatRepositoryProvider).updateAlamat(
            id: a.id,
            label: form.label,
            alamat: picked.alamat,
            lokasiLat: picked.lat,
            lokasiLng: picked.lng,
            isDefault: form.isDefault,
          ),
      success: 'Alamat diperbarui.',
    );
  }

  Future<void> _setDefault(MitraAlamat a) async {
    await _runAction(
      () => ref.read(alamatRepositoryProvider).setDefaultAlamat(a.id),
      success: '"${a.label}" dijadikan alamat default.',
    );
  }

  Future<void> _deleteAlamat(MitraAlamat a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus alamat?'),
        content: Text('Alamat "${a.label}" akan dihapus.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _runAction(
      () => ref.read(alamatRepositoryProvider).deleteAlamat(a.id),
      success: 'Alamat dihapus.',
    );
  }

  /// Jalankan aksi async dengan guard _busy + invalidate + snackbar hasil.
  Future<void> _runAction(
    Future<void> Function() action, {
    required String success,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      ref.invalidate(alamatsProvider);
      // Alamat default berubah → profil (header akun & profil screen) ikut
      // refresh supaya konsisten.
      ref.invalidate(profileProvider);
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
        content: Text(success),
        backgroundColor: AppColors.success,
        behavior: SnackBarBehavior.floating,
      ));
    } on ApiException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
        content: Text(e.message),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(
        content: Text('Terjadi kesalahan. Coba lagi.'),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<({String label, bool isDefault})?> _showLabelForm({
    required String alamatPreview,
    String? initialLabel,
    bool initialDefault = false,
    bool lockDefault = false,
  }) {
    return showModalBottomSheet<({String label, bool isDefault})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _LabelFormSheet(
        alamatPreview: alamatPreview,
        initialLabel: initialLabel,
        initialDefault: initialDefault,
        lockDefault: lockDefault,
      ),
    );
  }
}

// ── GPS quick-set card ──────────────────────────────────────────────────────
class _GpsQuickSetCard extends ConsumerStatefulWidget {
  final MitraAlamat? defaultAlamat;
  final VoidCallback onSaved;

  const _GpsQuickSetCard({required this.defaultAlamat, required this.onSaved});

  @override
  ConsumerState<_GpsQuickSetCard> createState() => _GpsQuickSetCardState();
}

class _GpsQuickSetCardState extends ConsumerState<_GpsQuickSetCard> {
  bool _loading = false;
  String? _lastAddress;

  @override
  void initState() {
    super.initState();
    // Tampilkan alamat default yang sudah ada saat screen dibuka.
    final a = widget.defaultAlamat;
    if (a != null && a.alamat.isNotEmpty) _lastAddress = a.alamat;
  }

  Future<void> _useGps() async {
    if (_loading) return;
    setState(() => _loading = true);
    final messenger = ScaffoldMessenger.of(context);

    try {
      // 1. Cek & minta permission.
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        _snack(messenger, 'Izin lokasi ditolak. Aktifkan di pengaturan HP.',
            AppColors.danger);
        return;
      }

      // 2. Ambil posisi GPS.
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 15),
      );

      // 3. Reverse geocode → alamat teks. Kalau gagal/kosong, JANGAN
      // simpan string koordinat sebagai alamat (bikin data permanen rusak,
      // tampil sebagai angka mentah di app pelanggan) — minta mitra
      // coba lagi.
      final alamat = await ref
          .read(placesRepositoryProvider)
          .reverse(pos.latitude, pos.longitude);
      if (alamat == null || alamat.isEmpty) {
        _snack(
          messenger,
          'Gagal mendapatkan nama alamat dari lokasi ini. Coba lagi.',
          AppColors.danger,
        );
        return;
      }

      // 4. Simpan: update default kalau ada, buat baru kalau belum punya.
      final repo = ref.read(alamatRepositoryProvider);
      final def = widget.defaultAlamat;
      if (def != null) {
        await repo.updateAlamat(
          id: def.id,
          label: def.label,
          alamat: alamat,
          lokasiLat: pos.latitude,
          lokasiLng: pos.longitude,
          isDefault: true,
        );
      } else {
        await repo.createAlamat(
          label: 'Lokasi Saya',
          alamat: alamat,
          lokasiLat: pos.latitude,
          lokasiLng: pos.longitude,
          isDefault: true,
        );
      }

      setState(() => _lastAddress = alamat);
      widget.onSaved();
      _snack(messenger, 'Lokasi berhasil diperbarui.', AppColors.success);
    } on ApiException catch (e) {
      _snack(messenger, e.message, AppColors.danger);
    } catch (_) {
      _snack(messenger, 'Gagal mendapatkan lokasi. Coba lagi.', AppColors.danger);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(ScaffoldMessengerState m, String msg, Color color) {
    if (!mounted) return;
    m.showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: color,
      behavior: SnackBarBehavior.floating,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final hasLokasi = _lastAddress != null;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.navy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.my_location_rounded,
                    size: 17, color: AppColors.slate800),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Lokasi Saya',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.slate800,
                  ),
                ),
              ),
            ],
          ),
          if (hasLokasi) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.place_outlined,
                    size: 14, color: AppColors.slate400),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _lastAddress!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.slate600,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _loading ? null : _useGps,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.slate800,
                side: const BorderSide(color: AppColors.slate800),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
              icon: _loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: AppColors.slate800),
                    )
                  : const Icon(Icons.gps_fixed_rounded, size: 16),
              label: Text(
                hasLokasi ? 'Perbarui Lokasi' : 'Gunakan Lokasi Saya Sekarang',
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Lokasi operasi kurir-talangan ────────────────────────────────────────────
/// Set lokasi operasi mandiri (`zashas.lokasi_lat/lng`) — dipakai gerbang
/// radius kurir-talangan (JastipKurirService), independen dari alamat
/// tersimpan di atas (yang dipakai untuk jarak order bidding biasa) dan
/// independen dari order bidding aktif (yang selama ini satu-satunya cara
/// kolom ini terisi, lewat live tracking saat order status sepakat).
class _LokasiOperasiKurirCard extends ConsumerStatefulWidget {
  const _LokasiOperasiKurirCard();

  @override
  ConsumerState<_LokasiOperasiKurirCard> createState() =>
      _LokasiOperasiKurirCardState();
}

class _LokasiOperasiKurirCardState
    extends ConsumerState<_LokasiOperasiKurirCard> {
  bool _loading = false;
  DateTime? _lastSavedAt;

  Future<void> _setLokasi() async {
    if (_loading) return;
    setState(() => _loading = true);
    final messenger = ScaffoldMessenger.of(context);

    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        _snack(messenger, 'Izin lokasi ditolak. Aktifkan di pengaturan HP.',
            AppColors.danger);
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 15),
      );

      await ref
          .read(biddingMitraRepositoryProvider)
          .updateLokasiOperasi(pos.latitude, pos.longitude);

      setState(() => _lastSavedAt = DateTime.now());
      _snack(messenger, 'Lokasi operasi berhasil disimpan.', AppColors.success);
    } on ApiException catch (e) {
      _snack(messenger, e.message, AppColors.danger);
    } catch (_) {
      _snack(messenger, 'Gagal mendapatkan lokasi. Coba lagi.', AppColors.danger);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(ScaffoldMessengerState m, String msg, Color color) {
    if (!mounted) return;
    m.showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: color,
      behavior: SnackBarBehavior.floating,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.navy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.two_wheeler_rounded,
                    size: 17, color: AppColors.slate800),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Lokasi Operasi Kurir-Talangan',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.slate800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Dipakai khusus untuk menentukan jarak kamu ke toko saat mengambil '
            'order antar (talangan) toko mitra lain. Beda dari alamat '
            'operasional di atas.',
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.slate600,
              height: 1.5,
            ),
          ),
          if (_lastSavedAt != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.check_circle_outline_rounded,
                    size: 14, color: AppColors.success),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'Lokasi tersimpan.',
                    style: TextStyle(fontSize: 12, color: AppColors.slate600),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _loading ? null : _setLokasi,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.slate800,
                side: const BorderSide(color: AppColors.slate800),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
              icon: _loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: AppColors.slate800),
                    )
                  : const Icon(Icons.gps_fixed_rounded, size: 16),
              label: const Text(
                'Set Lokasi Operasi Saya',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Alamat card ─────────────────────────────────────────────────────────────
class _AlamatCard extends StatelessWidget {
  final MitraAlamat alamat;
  final VoidCallback? onSetDefault;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _AlamatCard({
    required this.alamat,
    required this.onSetDefault,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: alamat.isDefault ? AppColors.navy : AppColors.slate200,
          width: alamat.isDefault ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.location_on_rounded,
                  size: 18, color: AppColors.slate800),
              const SizedBox(width: 6),
              Text(
                alamat.label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppColors.slate800,
                ),
              ),
              const SizedBox(width: 8),
              if (alamat.isDefault)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.success.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'Default',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: AppColors.success,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            alamat.alamat,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.slate600,
              height: 1.4,
            ),
          ),
          if (alamat.hasCoord) ...[
            const SizedBox(height: 4),
            Text(
              '${alamat.lokasiLat!.toStringAsFixed(5)}, '
              '${alamat.lokasiLng!.toStringAsFixed(5)}',
              style: const TextStyle(fontSize: 11, color: AppColors.slate400),
            ),
          ],
          const Divider(height: 18, color: AppColors.slate200),
          Row(
            children: [
              if (onSetDefault != null)
                _action(
                  icon: Icons.push_pin_outlined,
                  label: 'Jadikan default',
                  color: AppColors.slate800,
                  onTap: onSetDefault!,
                ),
              const Spacer(),
              _action(
                icon: Icons.edit_outlined,
                label: 'Ubah',
                color: AppColors.slate600,
                onTap: onEdit,
              ),
              const SizedBox(width: 4),
              _action(
                icon: Icons.delete_outline_rounded,
                label: 'Hapus',
                color: AppColors.danger,
                onTap: onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _action({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Label form sheet ────────────────────────────────────────────────────────
class _LabelFormSheet extends StatefulWidget {
  final String alamatPreview;
  final String? initialLabel;
  final bool initialDefault;
  final bool lockDefault;

  const _LabelFormSheet({
    required this.alamatPreview,
    this.initialLabel,
    this.initialDefault = false,
    this.lockDefault = false,
  });

  @override
  State<_LabelFormSheet> createState() => _LabelFormSheetState();
}

class _LabelFormSheetState extends State<_LabelFormSheet> {
  late final TextEditingController _labelCtrl;
  late bool _isDefault;

  static const _quickLabels = ['Rumah', 'Pos Mangkal', 'Kantor'];

  @override
  void initState() {
    super.initState();
    _labelCtrl = TextEditingController(text: widget.initialLabel ?? '');
    _isDefault = widget.initialDefault;
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final label = _labelCtrl.text.trim();
    if (label.isEmpty) return;
    Navigator.of(context).pop((label: label, isDefault: _isDefault));
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.slate200,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Beri label lokasi',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppColors.slate800,
              ),
            ),
            const SizedBox(height: 12),
            // Preview alamat (read-only dari map picker).
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.bgWash,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.place_outlined,
                      size: 16, color: AppColors.slate800),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.alamatPreview,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.slate600,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _labelCtrl,
              textCapitalization: TextCapitalization.words,
              maxLength: 50,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Label (mis. Rumah)',
                counterText: '',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: _quickLabels
                  .map((l) => ActionChip(
                        label: Text(l),
                        onPressed: () {
                          _labelCtrl.text = l;
                          setState(() {});
                        },
                      ))
                  .toList(),
            ),
            const SizedBox(height: 8),
            // Toggle default. Saat lockDefault (alamat pertama / sudah default)
            // → dikunci aktif supaya mitra selalu punya 1 default.
            Opacity(
              opacity: widget.lockDefault ? 0.6 : 1,
              child: CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: AppColors.navy,
                value: _isDefault,
                onChanged: widget.lockDefault
                    ? null
                    : (v) => setState(() => _isDefault = v ?? false),
                title: const Text(
                  'Jadikan alamat default',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.slate800,
                  ),
                ),
                subtitle: widget.lockDefault
                    ? const Text(
                        'Lokasi ini menjadi titik acuan default.',
                        style:
                            TextStyle(fontSize: 11, color: AppColors.slate400),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _labelCtrl.text.trim().isEmpty ? null : _save,
                child: const Text('Simpan Alamat'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Mode lokasi operasional (Tetap / Dinamis) ───────────────────────────────
class _LokasiModeCard extends ConsumerWidget {
  const _LokasiModeCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(lokasiModeProvider);
    final subtitle = mode == LokasiMode.dinamis
        ? 'Jarak ke order dihitung dari posisi GPS-mu saat menawar. Cocok '
            'untuk jastip / kurir yang berpindah-pindah.'
        : 'Jarak ke order dihitung dari alamat default. Cocok untuk jasa '
            'dengan lokasi tetap (servis, bengkel panggilan).';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Mode Lokasi Operasional',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: AppColors.slate800,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _seg(ref, mode, LokasiMode.tetap, Icons.home_rounded,
                    'Tetap'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _seg(ref, mode, LokasiMode.dinamis,
                    Icons.my_location_rounded, 'Dinamis'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            subtitle,
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.slate600,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _seg(
    WidgetRef ref,
    LokasiMode current,
    LokasiMode value,
    IconData icon,
    String label,
  ) {
    final active = current == value;
    return InkWell(
      onTap: () => ref.read(lokasiModeProvider.notifier).set(value),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: active ? AppColors.navy : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? AppColors.navy : AppColors.slate200,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: active ? Colors.white : AppColors.slate800),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: active ? Colors.white : AppColors.slate800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Error view ──────────────────────────────────────────────────────────────
class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 80, 24, 24),
      children: [
        const Icon(Icons.cloud_off_rounded, size: 48, color: AppColors.slate400),
        const SizedBox(height: 12),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, color: AppColors.slate600),
        ),
        const SizedBox(height: 16),
        Center(
          child: OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Coba lagi'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.slate800,
              side: const BorderSide(color: AppColors.slate800),
            ),
          ),
        ),
      ],
    );
  }
}
