import 'package:zasha_core/zasha_core.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../akun/presentation/profile_provider.dart';
import '../data/jastip_repository.dart';
import '../data/toko_settings_repository.dart';
import '../domain/jastip_order.dart';
import '../domain/toko_profil.dart';

/// Layar "Pesanan Toko" — daftar order produk jastip yang masuk ke toko
/// milik mitra. READ-ONLY (Tahap 1): tampil daftar + tap untuk buka detail.
///
/// Route: `/toko/pesanan`. Tap kartu → push `/toko/pesanan/{uuid}` dengan
/// objek [JastipOrder] lewat `extra` (data sudah lengkap dari list, tidak
/// perlu fetch detail terpisah).
///
/// AppBar `actions` — dipindah dari Papan (17→18 Juli 2026, biar Papan
/// tidak numpuk 3 card toko sekaligus): tombol "Kelola Produk" + toggle
/// mini "Toko Buka/Tutup". Keduanya cuma tampil di sini (bukan lagi di
/// Papan) supaya semua urusan toko ngumpul 1 tempat.
///
/// Realtime (case-27, sama root cause dengan Papan Jastip): update list
/// SEBELUMNYA cuma bergantung `ref.invalidate(jastipOrdersProvider)` dari
/// event Pusher channel notif mitra (`JastipOrderBaru`/`OrderSepakat`/dst
/// di `pusher_controller.dart`) — layar ini tadinya `ConsumerWidget` polos
/// TANPA initState refresh, TANPA app-resume refresh, TANPA polling apa
/// pun. Kalau subscribe/connect Pusher awal gagal diam-diam (root cause
/// yang sama seperti Papan), pesanan baru tidak pernah muncul sampai
/// mitra pull-to-refresh manual atau force-close app. Sekarang dikonversi
/// jadi StatefulWidget dengan refresh saat dibuka/resume + polling
/// fallback ringan 30 detik selama layar visible — Pusher tetap jalur
/// utama (instan), polling cuma pelapis.
class PesananTokoScreen extends ConsumerStatefulWidget {
  // false kalau dipasang sebagai tab root shell Jastip (/jastip/toko) — tidak
  // ada halaman sebelumnya untuk di-pop di sana. true (default) untuk
  // pemakaian push-route lama dari Papan Umum (/toko/pesanan).
  final bool showBackButton;
  const PesananTokoScreen({super.key, this.showBackButton = true});

  @override
  ConsumerState<PesananTokoScreen> createState() => _PesananTokoScreenState();
}

class _PesananTokoScreenState extends ConsumerState<PesananTokoScreen>
    with WidgetsBindingObserver {
  Timer? _fallbackTimer;
  static const Duration _kFallbackInterval = Duration(seconds: 30);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startFallbackPolling();
  }

  @override
  void dispose() {
    _fallbackTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(jastipOrdersProvider(null));
      _startFallbackPolling();
    } else {
      _fallbackTimer?.cancel();
      _fallbackTimer = null;
    }
  }

  void _startFallbackPolling() {
    _fallbackTimer?.cancel();
    _fallbackTimer = Timer.periodic(_kFallbackInterval, (_) {
      if (!mounted) return;
      ref.invalidate(jastipOrdersProvider(null));
    });
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(jastipOrdersProvider(null));

    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        title: const Text('Pesanan Toko'),
        leading: widget.showBackButton
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => context.pop(),
              )
            : null,
        automaticallyImplyLeading: widget.showBackButton,
        actions: const [
          _PengaturanTokoButton(),
          _TokoAktifMiniToggle(),
          SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          const _JamOperasionalBar(),
          Expanded(
            child: async.when(
              loading: () => const Center(
                child: CircularProgressIndicator(color: AppColors.slate800),
              ),
              error: (err, _) => _ErrorView(
                message:
                    err is ApiException ? err.message : 'Gagal memuat pesanan.',
                onRetry: () => ref.invalidate(jastipOrdersProvider(null)),
              ),
              data: (orders) {
                if (orders.isEmpty) {
                  return RefreshIndicator(
                    color: AppColors.slate800,
                    onRefresh: () async {
                      ref.invalidate(jastipOrdersProvider(null));
                      await ref.read(jastipOrdersProvider(null).future);
                    },
                    child: ListView(
                      // ListView (bukan Center) supaya pull-to-refresh tetap
                      // jalan walau kosong.
                      children: const [
                        SizedBox(height: 120),
                        EmptyState(
                          icon: Icons.storefront_outlined,
                          title: 'Belum ada pesanan masuk',
                          subtitle:
                              'Pesanan produk dari pelanggan akan muncul di sini.',
                        ),
                      ],
                    ),
                  );
                }
                return RefreshIndicator(
                  color: AppColors.slate800,
                  onRefresh: () async {
                    ref.invalidate(jastipOrdersProvider(null));
                    await ref.read(jastipOrdersProvider(null).future);
                  },
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    itemCount: orders.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (_, i) => _OrderCard(order: orders[i]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Baris jam operasional — ringkas (1 baris, ikon + teks + tombol edit),
/// ditaruh di atas list Pesanan Toko (18 Juli 2026, per keputusan: jam
/// operasional tetap SCOPE PER-TOKO untuk sekarang, bukan per-produk).
/// Mitra atur sendiri lewat bottom sheet TimePicker — sebelumnya cuma bisa
/// diatur admin via Filament.
class _JamOperasionalBar extends ConsumerStatefulWidget {
  const _JamOperasionalBar();

  @override
  ConsumerState<_JamOperasionalBar> createState() =>
      _JamOperasionalBarState();
}

class _JamOperasionalBarState extends ConsumerState<_JamOperasionalBar> {
  late Future<TokoProfil> _tokoFuture;

  @override
  void initState() {
    super.initState();
    _tokoFuture = ref.read(tokoSettingsRepositoryProvider).getTokoProfil();
  }

  void _reload() {
    setState(() {
      _tokoFuture = ref.read(tokoSettingsRepositoryProvider).getTokoProfil();
    });
  }

  Future<TimeOfDay?> _pickTime(BuildContext context, String? initial) async {
    TimeOfDay initTime = TimeOfDay.now();
    if (initial != null) {
      final parts = initial.split(':');
      if (parts.length == 2) {
        final h = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        if (h != null && m != null) initTime = TimeOfDay(hour: h, minute: m);
      }
    }
    return showTimePicker(context: context, initialTime: initTime);
  }

  String _fmt(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _editJamOperasional(TokoProfil toko) async {
    final messenger = ScaffoldMessenger.of(context);
    String? jamBuka = toko.jamBuka;
    String? jamTutup = toko.jamTutup;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(sheetContext).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Jam Operasional Toko',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppColors.slate800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Kosongkan salah satu/keduanya kalau toko buka 24 jam. '
                    'Berlaku sama setiap hari.',
                    style: TextStyle(fontSize: 12, color: AppColors.slate600),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _TimeField(
                          label: 'Jam Buka',
                          value: jamBuka,
                          onTap: () async {
                            final picked =
                                await _pickTime(sheetContext, jamBuka);
                            if (picked != null) {
                              setSheetState(() => jamBuka = _fmt(picked));
                            }
                          },
                          onClear: () => setSheetState(() => jamBuka = null),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _TimeField(
                          label: 'Jam Tutup',
                          value: jamTutup,
                          onTap: () async {
                            final picked =
                                await _pickTime(sheetContext, jamTutup);
                            if (picked != null) {
                              setSheetState(() => jamTutup = _fmt(picked));
                            }
                          },
                          onClear: () => setSheetState(() => jamTutup = null),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(sheetContext, true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.navy,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Simpan',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (saved != true || !mounted) return;

    try {
      await ref.read(tokoSettingsRepositoryProvider).updateJamOperasional(
            jamBuka: jamBuka,
            jamTutup: jamTutup,
          );
      if (!mounted) return;
      _reload();
      messenger.showSnackBar(const SnackBar(
        content: Text('Jam operasional berhasil disimpan.'),
        backgroundColor: AppColors.success,
        behavior: SnackBarBehavior.floating,
      ));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text(e.message),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<TokoProfil>(
      future: _tokoFuture,
      builder: (context, snapshot) {
        final toko = snapshot.data;
        final isLoading = snapshot.connectionState == ConnectionState.waiting;
        // Error eksplisit (mis. gagal jaringan, atau 404 belum punya toko —
        // walau harusnya tidak kejadian karena entry-point Papan sudah
        // gating punyaToko) → tampilkan pesan + tombol retry, JANGAN diam-
        // diam disable tanpa penjelasan (sebelumnya tombol "Atur" cuma
        // hilang tanpa alasan kalau fetch gagal).
        final hasError =
            !isLoading && snapshot.hasError && toko == null;

        final String label;
        if (isLoading) {
          label = 'Memuat…';
        } else if (hasError) {
          label = 'Gagal memuat jam operasional';
        } else if (toko == null) {
          label = '—';
        } else if (toko.jamBuka != null && toko.jamTutup != null) {
          label = '${toko.jamBuka} – ${toko.jamTutup}';
        } else {
          label = 'Buka 24 jam';
        }

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: AppColors.surface,
          child: Row(
            children: [
              Icon(
                Icons.schedule_rounded,
                size: 15,
                color: hasError ? AppColors.danger : AppColors.slate400,
              ),
              const SizedBox(width: 6),
              const Text(
                'Jam Operasional: ',
                style: TextStyle(fontSize: 12, color: AppColors.slate600),
              ),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: hasError ? AppColors.danger : AppColors.slate800,
                  ),
                ),
              ),
              GestureDetector(
                onTap: hasError
                    ? _reload
                    : (toko == null ? null : () => _editJamOperasional(toko)),
                child: Text(
                  hasError ? 'Coba Lagi' : 'Atur',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.slate800,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TimeField extends StatelessWidget {
  final String label;
  final String? value;
  final VoidCallback onTap;
  final VoidCallback onClear;

  const _TimeField({
    required this.label,
    required this.value,
    required this.onTap,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: AppColors.slate600,
          ),
        ),
        const SizedBox(height: 6),
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.slate200),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    value ?? 'Kosong (24 jam)',
                    style: TextStyle(
                      fontSize: 13,
                      color: value == null
                          ? AppColors.slate400
                          : AppColors.slate800,
                    ),
                  ),
                ),
                if (value != null)
                  GestureDetector(
                    onTap: onClear,
                    child: const Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: AppColors.slate400,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Tombol "Pengaturan Toko" — icon button di AppBar (20 Juli 2026). Tap →
/// halaman ganti foto profil & cover toko (`/toko/pengaturan`).
class _PengaturanTokoButton extends StatelessWidget {
  const _PengaturanTokoButton();

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: () => context.push('/toko/pengaturan'),
      icon: const Icon(Icons.settings_outlined),
      tooltip: 'Pengaturan Toko',
    );
  }
}

/// Toggle mini "Toko Buka/Tutup" — dulu card besar (`_TokoAktifCard`) di
/// Papan, sekarang baris kecil (label + Switch) di AppBar biar irit tempat.
/// Status toko sungguhan (`jastip_toko.is_aktif`) dari backend, dibaca
/// pelanggan untuk filter list toko/produk jastip.
class _TokoAktifMiniToggle extends ConsumerStatefulWidget {
  const _TokoAktifMiniToggle();

  @override
  ConsumerState<_TokoAktifMiniToggle> createState() =>
      _TokoAktifMiniToggleState();
}

class _TokoAktifMiniToggleState extends ConsumerState<_TokoAktifMiniToggle> {
  bool _busy = false;

  Future<void> _toggle() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(tokoSettingsRepositoryProvider).toggleTokoAktif();
      ref.invalidate(profileProvider);
      await ref.read(profileProvider.future);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final aktif = ref.watch(profileProvider).valueOrNull?.tokoAktif ?? false;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            aktif ? 'Buka' : 'Tutup',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: aktif ? AppColors.success : AppColors.slate400,
            ),
          ),
          const SizedBox(width: 4),
          _busy
              ? const SizedBox(
                  width: 32,
                  height: 20,
                  child: Center(
                    child: SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              : Transform.scale(
                  scale: 0.8,
                  child: Switch.adaptive(
                    value: aktif,
                    onChanged: (_) => _toggle(),
                    activeThumbColor: Colors.white,
                    activeTrackColor: AppColors.success,
                    inactiveThumbColor: Colors.white,
                    inactiveTrackColor: AppColors.slate400,
                  ),
                ),
        ],
      ),
    );
  }
}

class _OrderCard extends ConsumerStatefulWidget {
  final JastipOrder order;
  const _OrderCard({required this.order});

  @override
  ConsumerState<_OrderCard> createState() => _OrderCardState();
}

class _OrderCardState extends ConsumerState<_OrderCard> {
  bool _rejecting = false;

  JastipOrder get order => widget.order;

  /// Pesanan baru yang butuh keputusan mitra: belum sepakat/berjalan.
  bool get _butuhTindakan {
    final s = order.status.toLowerCase().trim();
    return s == 'mencari' || s == 'nego';
  }

  Future<void> _tolak() async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tolak pesanan ini?'),
        content: const Text(
          'Pesanan akan dibatalkan dan pelanggan diberi tahu. '
          'Tindakan ini tidak bisa dibatalkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya, Tolak'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _rejecting = true);
    try {
      await ref.read(jastipRepositoryProvider).tolakOrder(order.uuid);
      ref.invalidate(jastipOrdersProvider(null));
      messenger.showSnackBar(const SnackBar(
        content: Text('Pesanan ditolak. Pelanggan sudah diberi tahu.'),
        behavior: SnackBarBehavior.floating,
      ));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text(e.message),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    } finally {
      if (mounted) setState(() => _rejecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final harga = order.hargaSepakat ?? order.hargaAjuan;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: _butuhTindakan
            ? Border.all(color: AppColors.gold, width: 1.5)
            : null,
        boxShadow: [
          BoxShadow(
            color: AppColors.shadowTint.withValues(alpha: 0.06),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/toko/pesanan/${order.uuid}', extra: order),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.person_rounded,
                    size: 16,
                    color: AppColors.slate400,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      order.pelanggan.nama.isEmpty
                          ? 'Pelanggan'
                          : order.pelanggan.nama,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: AppColors.slate800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _StatusBadge(status: order.status),
                ],
              ),
              const SizedBox(height: 10),
              // Ringkasan item (nama + qty), maksimal 2 baris.
              Text(
                _itemSummary(order.items),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.slate600,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 10),
              if (order.alamatAntar != null &&
                  order.alamatAntar!.trim().isNotEmpty) ...[
                Row(
                  children: [
                    const Icon(
                      Icons.location_on_outlined,
                      size: 14,
                      color: AppColors.slate400,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        order.alamatAntar!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.slate600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.bgWash,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${order.totalQty} item',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.slate800,
                      ),
                    ),
                  ),
                  if (order.createdAt != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      Formatters.agoFrom(order.createdAt!),
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.slate400,
                      ),
                    ),
                  ],
                  const Spacer(),
                  Text(
                    Formatters.rupiah(harga),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppColors.slate800,
                    ),
                  ),
                ],
              ),
              // Pesanan baru → aksi cepat langsung dari kartu (gaya papan
              // order): Tolak (outlined merah) / Detail Pesanan (filled navy,
              // buka detail utk cek lokasi dulu sebelum terima+kirim ongkir —
              // label sengaja BUKAN "Terima..." biar gak berkesan
              // konfirmasi instan bersebelahan dgn tombol Tolak).
              if (_butuhTindakan) ...[
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _rejecting ? null : _tolak,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.danger,
                          side: const BorderSide(color: AppColors.danger),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: _rejecting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.danger,
                                ),
                              )
                            : const Text(
                                'Tolak',
                                style: TextStyle(fontWeight: FontWeight.w800),
                              ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        onPressed: _rejecting
                            ? null
                            : () => context.push(
                                  '/toko/pesanan/${order.uuid}',
                                  extra: order,
                                ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.navy,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(
                          Icons.local_shipping_outlined,
                          size: 18,
                        ),
                        label: const Text(
                          'Detail Pesanan',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Ringkasan item: "Indomie ×2 · Telur ×1 · +2 lainnya".
  static String _itemSummary(List<JastipOrderItem> items) {
    if (items.isEmpty) return 'Tidak ada rincian item';
    const maxShown = 3;
    final shown = items
        .take(maxShown)
        .map((it) => '${it.nama.isEmpty ? 'Produk' : it.nama} ×${it.qty}')
        .join(' · ');
    final sisa = items.length - maxShown;
    return sisa > 0 ? '$shown · +$sisa lainnya' : shown;
  }
}

/// Badge status order jastip. Status backend belum baku → mapping defensif
/// by keyword (lowercase contains), fallback ke warning (perlu ditindak).
class _StatusBadge extends StatelessWidget {
  final String status;
  const _StatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final (label, color) = jastipStatusLook(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Mapping status → (label, warna). Public supaya dipakai ulang oleh layar
/// detail tanpa duplikasi logika.
(String, Color) jastipStatusLook(String status) {
  final s = status.toLowerCase().trim();
  if (s.isEmpty) return ('—', AppColors.slate600);
  if (s.contains('selesai')) return (_titleCase(status), AppColors.success);
  if (s.contains('batal') ||
      s.contains('expired') ||
      s.contains('tolak') ||
      s.contains('gagal')) {
    return (_titleCase(status), AppColors.danger);
  }
  if (s.contains('kirim') ||
      s.contains('proses') ||
      s.contains('ambil') ||
      s.contains('terima') ||
      s.contains('antar')) {
    return (_titleCase(status), AppColors.info);
  }
  // Default (baru/pending/menunggu) → warning = butuh perhatian mitra.
  return (_titleCase(status), AppColors.warning);
}

String _titleCase(String s) {
  final t = s.trim().replaceAll('_', ' ');
  if (t.isEmpty) return t;
  return t[0].toUpperCase() + t.substring(1);
}

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Icon(
                Icons.cloud_off_rounded,
                size: 32,
                color: AppColors.danger,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.slate600,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: onRetry,
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.navy),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Coba Lagi'),
            ),
          ],
        ),
      ),
    );
  }
}
