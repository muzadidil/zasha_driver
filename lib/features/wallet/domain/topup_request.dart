/// Request topup Tokopay QRIS. Satu model untuk DUA shape backend:
///
///  - `POST /v1/zasha/topup` (201) → { topup_id, reference_id, amount,
///       payment_url, qr_link, expired_at, status }
///  - `GET /v1/zasha/topup/{id}/status` → { id, status, amount, paid_at,
///       expired_at, is_*, expired_in_s, failed_reason }
///
/// fromJson DEFENSIF: field yang cuma ada di salah satu shape di-null-kan.
/// `topup_id` (store) ↔ `id` (status) di-normalisasi ke [id].
class TopupRequest {
  final int id;
  final String? referenceId;
  final int amount;
  final String? paymentUrl;

  /// URL gambar PNG QRIS dari Tokopay (REAL mode). null di FAKE mode.
  final String? qrLink;

  /// `pending` | `paid` | `expired` | `failed` | `reversed`.
  final String status;

  final DateTime? expiredAt;
  final DateTime? paidAt;

  /// Sisa detik sampai expired (dari endpoint status, pending only).
  final int? expiredInS;

  final String? failedReason;

  const TopupRequest({
    required this.id,
    required this.amount,
    required this.status,
    this.isFake = false,
    this.referenceId,
    this.paymentUrl,
    this.qrLink,
    this.expiredAt,
    this.paidAt,
    this.expiredInS,
    this.failedReason,
  });

  bool get isPending => status == 'pending';
  bool get isPaid => status == 'paid';
  bool get isExpired => status == 'expired';

  /// `failed` + `reversed` (topup yang di-reverse admin) → diperlakukan gagal.
  bool get isFailed => status == 'failed' || status == 'reversed';

  /// Backend signal: true = Tokopay FAKE mode (kredensial belum dikonfigurasi).
  /// FAKE → pakai payment_url (Blade page), bukan qr_link PNG asli Tokopay.
  final bool isFake;

  /// True kalau [qrLink] berupa URL gambar (http/https) AND bukan mode fake.
  bool get hasQrImage => !isFake && (qrLink?.startsWith('http') ?? false);

  factory TopupRequest.fromJson(Map<String, dynamic> json) {
    return TopupRequest(
      id: _toInt(json['topup_id'] ?? json['id']),
      referenceId: json['reference_id'] as String?,
      amount: _toInt(json['amount']),
      paymentUrl: json['payment_url'] as String?,
      qrLink: json['qr_link'] as String?,
      status: (json['status'] ?? 'pending').toString(),
      expiredAt: _parseDate(json['expired_at']),
      paidAt: _parseDate(json['paid_at']),
      expiredInS: _toIntOrNull(json['expired_in_s']),
      failedReason: json['failed_reason'] as String?,
      isFake: json['is_fake'] == true,
    );
  }

  static int _toInt(dynamic v) {
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }

  static int? _toIntOrNull(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString());
  }

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    return DateTime.tryParse(v.toString());
  }
}
