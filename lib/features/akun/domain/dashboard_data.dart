class DashboardStats {
  final int totalOrder;
  final double ratingAvg;
  final double totalKomisiDibayar;
  final double saldoKomisi;
  final double saldoUtama;

  const DashboardStats({
    required this.totalOrder,
    required this.ratingAvg,
    required this.totalKomisiDibayar,
    required this.saldoKomisi,
    required this.saldoUtama,
  });

  factory DashboardStats.fromJson(Map<String, dynamic> j) => DashboardStats(
        totalOrder: (j['total_order'] as num?)?.toInt() ?? 0,
        ratingAvg: _d(j['rating_avg']),
        totalKomisiDibayar: _d(j['total_komisi_dibayar']),
        saldoKomisi: _d(j['saldo_komisi']),
        saldoUtama: _d(j['saldo_utama']),
      );
}

class OrderCounts {
  final int selesai;
  final int batal;
  final int mencari;
  final int berjalan;
  final int sepakat;

  const OrderCounts({
    required this.selesai,
    required this.batal,
    required this.mencari,
    required this.berjalan,
    required this.sepakat,
  });

  factory OrderCounts.fromJson(Map<String, dynamic> j) => OrderCounts(
        selesai: (j['selesai'] as num?)?.toInt() ?? 0,
        batal: (j['batal'] as num?)?.toInt() ?? 0,
        mencari: (j['mencari'] as num?)?.toInt() ?? 0,
        berjalan: (j['berjalan'] as num?)?.toInt() ?? 0,
        sepakat: (j['sepakat'] as num?)?.toInt() ?? 0,
      );
}

class DashboardRecentOrder {
  final String uuid;
  final String deskripsi;
  final double budget;
  final String status;
  final DateTime? createdAt;

  const DashboardRecentOrder({
    required this.uuid,
    required this.deskripsi,
    required this.budget,
    required this.status,
    this.createdAt,
  });

  factory DashboardRecentOrder.fromJson(Map<String, dynamic> j) =>
      DashboardRecentOrder(
        uuid: (j['uuid'] ?? '') as String,
        deskripsi: (j['deskripsi'] ?? '') as String,
        budget: _d(j['budget']),
        status: (j['status'] ?? '') as String,
        createdAt: j['created_at'] != null
            ? DateTime.tryParse(j['created_at'].toString())
            : null,
      );
}

class DashboardRecentRating {
  final int bintang;
  final String? komentar;
  final String fromNama;
  final DateTime? createdAt;

  const DashboardRecentRating({
    required this.bintang,
    required this.fromNama,
    this.komentar,
    this.createdAt,
  });

  factory DashboardRecentRating.fromJson(Map<String, dynamic> j) =>
      DashboardRecentRating(
        bintang: (j['bintang'] as num?)?.toInt() ?? 0,
        komentar: j['komentar'] as String?,
        fromNama: (j['from_nama'] ?? j['pelanggan_nama'] ?? 'Pelanggan') as String,
        createdAt: j['created_at'] != null
            ? DateTime.tryParse(j['created_at'].toString())
            : null,
      );
}

class DashboardData {
  final DashboardStats stats;
  final OrderCounts orderCounts;
  final List<DashboardRecentOrder> recentOrders;
  final List<DashboardRecentRating> recentRatings;

  const DashboardData({
    required this.stats,
    required this.orderCounts,
    required this.recentOrders,
    required this.recentRatings,
  });

  factory DashboardData.fromJson(Map<String, dynamic> j) => DashboardData(
        stats: DashboardStats.fromJson(
            (j['stats'] as Map<String, dynamic>?) ?? {}),
        orderCounts: OrderCounts.fromJson(
            (j['order_counts'] as Map<String, dynamic>?) ?? {}),
        recentOrders: ((j['recent_orders'] as List?) ?? [])
            .map((e) =>
                DashboardRecentOrder.fromJson(e as Map<String, dynamic>))
            .toList(),
        recentRatings: ((j['recent_ratings'] as List?) ?? [])
            .map((e) =>
                DashboardRecentRating.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

double _d(dynamic v) {
  if (v == null) return 0;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ?? 0;
}
