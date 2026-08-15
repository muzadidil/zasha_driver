// Popup review pelanggan — muncul saat mitra tap avatar pelanggan di kartu
// info pelanggan (order_detail_screen.dart, _PelangganRatingCard). Header
// pakai data yang SUDAH ADA di kartu itu (parameter, bukan fetch) — cuma
// daftar review yang di-fetch dari GET /v1/zasha/pelanggan/{id}/reviews.
//
// Sama polanya dengan zasha_review_sheet.dart di project zasha_mobile
// (kebalikan arahnya: mitra lihat review pelanggan, bukan pelanggan lihat
// review mitra). Referensi visual bintang: RatingPelangganSheet di
// order_action_sheets.dart — project ini TIDAK punya preseden
// DraggableScrollableSheet, jadi dipakai di sini sebagai pola baru (paling
// cocok untuk daftar review yang panjangnya bisa bervariasi).

import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../bidding/data/bidding_mitra_repository.dart';

class _Review {
  final int id;
  final int bintang;
  final String? komentar;
  final String fromNama;
  final String? waktuRelatif;

  const _Review({
    required this.id,
    required this.bintang,
    required this.komentar,
    required this.fromNama,
    required this.waktuRelatif,
  });

  factory _Review.fromJson(Map<String, dynamic> json) {
    return _Review(
      id: (json['id'] as num?)?.toInt() ?? 0,
      bintang: (json['bintang'] as num?)?.toInt() ?? 0,
      komentar: json['komentar'] as String?,
      fromNama: (json['from_nama'] as String?) ?? 'Mitra',
      waktuRelatif: json['waktu_relatif'] as String?,
    );
  }
}

class PelangganReviewSheet extends ConsumerStatefulWidget {
  final int pelangganId;
  final String nama;
  final double? ratingAvg;
  final int totalOrder;

  const PelangganReviewSheet({
    super.key,
    required this.pelangganId,
    required this.nama,
    required this.ratingAvg,
    required this.totalOrder,
  });

  /// Helper — cara dipanggil standar dari kartu info pelanggan.
  static Future<void> show(
    BuildContext context, {
    required int pelangganId,
    required String nama,
    required double? ratingAvg,
    required int totalOrder,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PelangganReviewSheet(
        pelangganId: pelangganId,
        nama: nama,
        ratingAvg: ratingAvg,
        totalOrder: totalOrder,
      ),
    );
  }

  @override
  ConsumerState<PelangganReviewSheet> createState() =>
      _PelangganReviewSheetState();
}

class _PelangganReviewSheetState extends ConsumerState<PelangganReviewSheet> {
  late Future<List<_Review>> _future;

  @override
  void initState() {
    super.initState();
    _future = _fetchReviews();
  }

  Future<List<_Review>> _fetchReviews() async {
    final json = await ref
        .read(biddingMitraRepositoryProvider)
        .getPelangganReviews(widget.pelangganId);
    final reviews = (json['reviews'] as List? ?? const [])
        .map((r) => _Review.fromJson(r as Map<String, dynamic>))
        .toList(growable: false);
    return reviews;
  }

  void _retry() {
    setState(() => _future = _fetchReviews());
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.55,
      minChildSize: 0.35,
      maxChildSize: 0.9,
      expand: false,
      builder: (context, scrollController) => Container(
        decoration: const BoxDecoration(
          color: AppColors.bgWash,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        clipBehavior: Clip.antiAlias,
        child: FutureBuilder<List<_Review>>(
          future: _future,
          builder: (context, snapshot) {
            return ListView(
              controller: scrollController,
              physics: const ClampingScrollPhysics(),
              padding: EdgeInsets.zero,
              children: [
                _buildHeader(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  child: _buildBody(snapshot),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ── Header — navy, data dari parameter (sudah tersedia di
  // _PelangganRatingCard, tidak perlu tunggu fetch review selesai). ───────
  Widget _buildHeader() {
    final avg = widget.ratingAvg;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.navy, AppColors.navyDark],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 44,
              height: 4.5,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: Colors.white54,
                borderRadius: BorderRadius.circular(100),
              ),
            ),
          ),
          Row(
            children: [
              // Pelanggan tidak punya foto asli di model saat ini
              // (OrderPelangganRef tanpa field avatar) — fallback inisial.
              _AvatarFallback(nama: widget.nama),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.nama,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (avg != null) ...[
                      Row(
                        children: [
                          _StarRow(value: avg, size: 15),
                          const SizedBox(width: 6),
                          Text(
                            avg.toStringAsFixed(1),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      '${widget.totalOrder} order',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBody(AsyncSnapshot<List<_Review>> snapshot) {
    if (snapshot.connectionState == ConnectionState.waiting) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppColors.slate800),
              SizedBox(height: 14),
              Text(
                'Memuat review…',
                style: TextStyle(fontSize: 13, color: AppColors.slate600),
              ),
            ],
          ),
        ),
      );
    }

    if (snapshot.hasError) {
      final err = snapshot.error!;
      final message = err is ApiException ? err.message : 'Terjadi kesalahan.';
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: AppColors.danger, size: 32),
            const SizedBox(height: 10),
            const Text(
              'Gagal memuat review',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.slate800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: AppColors.slate600),
            ),
            const SizedBox(height: 14),
            TextButton(
              onPressed: _retry,
              child: const Text(
                'Coba lagi',
                style: TextStyle(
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

    final reviews = snapshot.data ?? const [];
    if (reviews.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.star_outline_rounded, size: 36, color: AppColors.gold),
              SizedBox(height: 10),
              Text(
                'Belum ada review',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.slate800,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        for (final review in reviews) ...[
          _ReviewTile(review: review),
          if (review != reviews.last) const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _AvatarFallback extends StatelessWidget {
  final String nama;
  const _AvatarFallback({required this.nama});

  @override
  Widget build(BuildContext context) {
    final ch = nama.isEmpty ? '?' : nama[0].toUpperCase();
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: 0.15),
      ),
      child: Center(
        child: Text(
          ch,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: 22,
          ),
        ),
      ),
    );
  }
}

class _ReviewTile extends StatelessWidget {
  final _Review review;
  const _ReviewTile({required this.review});

  @override
  Widget build(BuildContext context) {
    final komen = review.komentar?.trim();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  review.fromNama,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.slate800,
                  ),
                ),
              ),
              _StarRow(value: review.bintang.toDouble(), size: 14),
            ],
          ),
          if (komen != null && komen.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              komen,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.slate800,
                height: 1.5,
              ),
            ),
          ],
          if (review.waktuRelatif != null) ...[
            const SizedBox(height: 8),
            Text(
              review.waktuRelatif!,
              style: const TextStyle(
                fontSize: 10,
                color: AppColors.slate400,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 5 bintang dengan partial fill.
class _StarRow extends StatelessWidget {
  final double value;
  final double size;
  const _StarRow({required this.value, required this.size});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(5, (i) {
        final pos = i + 1;
        final IconData icon;
        if (value >= pos) {
          icon = Icons.star_rounded;
        } else if (value >= pos - 0.5) {
          icon = Icons.star_half_rounded;
        } else {
          icon = Icons.star_border_rounded;
        }
        return Icon(icon, size: size, color: AppColors.gold);
      }),
    );
  }
}
