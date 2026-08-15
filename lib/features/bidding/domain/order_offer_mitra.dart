/// Tawaran yang MITRA submit ke order tertentu. Shape ini dipakai untuk
/// field `my_offer` di board detail dan response `submitOffer`.
class OrderOfferMitra {
  // ── Status canonical ────────────────────────────────────────────────────
  static const String statusPending = 'pending';
  static const String statusAccepted = 'accepted';
  static const String statusRejected = 'rejected';

  final int id;
  final int hargaTawar;
  final String status;
  final DateTime? acceptedAt;
  final DateTime? rejectedAt;
  final DateTime? createdAt;

  const OrderOfferMitra({
    required this.id,
    required this.hargaTawar,
    required this.status,
    this.acceptedAt,
    this.rejectedAt,
    this.createdAt,
  });

  bool get isPending => status == statusPending;
  bool get isAccepted => status == statusAccepted;
  bool get isRejected => status == statusRejected;

  factory OrderOfferMitra.fromJson(Map<String, dynamic> json) {
    return OrderOfferMitra(
      id: (json['id'] as num).toInt(),
      hargaTawar: (json['harga_tawar'] as num).toInt(),
      status: (json['status'] ?? statusPending) as String,
      acceptedAt: _parseDate(json['accepted_at']),
      rejectedAt: _parseDate(json['rejected_at']),
      createdAt: _parseDate(json['created_at']),
    );
  }

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    return DateTime.tryParse(v.toString());
  }
}
