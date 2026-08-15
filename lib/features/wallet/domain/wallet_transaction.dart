/// Satu baris mutasi saldo mitra.
///
/// Shape backend: `GET /v1/zasha/wallet/transactions?wallet=komisi|utama`
/// → `items[]`. Sumber data = tabel bavix `transactions` (deposit/withdraw)
/// yang di-present ZashaWalletController::presentTransaction. List SUDAH
/// scoped ke satu wallet (app tampilkan 2 tab terpisah) — tidak ada lagi
/// field sumber/sumberLabel per-baris (redundan, tab sudah menunjukkan itu).
///
/// Parsing DEFENSIF — tiap field bisa absent / tipe beda (jangan crash
/// kalau backend tambah/ubah field). `meta_safe` sudah di-whitelist server
/// (cuma order_uuid + reference_id), aman ditampilkan.
class WalletTransaction {
  /// Arah bavix: `deposit` = saldo masuk (kredit), `withdraw` = keluar (debit).
  final String type;

  final int id;

  /// Nominal absolut (Rupiah bulat). Tanda +/- diturunkan dari [isDebit].
  final int amount;

  /// Saldo wallet PERSIS setelah transaksi ini (dihitung backend via window
  /// function dari saldo saat ini, bukan data tersimpan — selalu akurat).
  final int saldoSetelah;

  /// Label human-friendly dari backend (pengganti field `description` lama).
  final String keterangan;

  /// Backend explicit, konvensi akuntansi asset-account: true = saldo MASUK
  /// (deposit), false = saldo KELUAR (withdraw). JANGAN dibaca gaya bahasa
  /// sehari-hari ("debit = keluar") — di sini kebalikannya, ikuti nama field
  /// backend apa adanya.
  final bool isDebit;

  /// Kode semantik: `komisi_order` | `topup` | `referral_payout` |
  /// `welcome_bonus` | `welcome_bonus_expired` | `topup_reversed` | null.
  final String? typeCode;

  final DateTime? createdAt;

  /// Whitelist meta dari server: `order_uuid`, `reference_id`.
  final Map<String, dynamic> metaSafe;

  const WalletTransaction({
    required this.id,
    required this.type,
    required this.amount,
    required this.saldoSetelah,
    required this.keterangan,
    required this.isDebit,
    this.typeCode,
    this.createdAt,
    this.metaSafe = const {},
  });

  /// Convenience: uang masuk (saldo naik). Inverse of [isDebit].
  bool get isCredit => !isDebit;

  factory WalletTransaction.fromJson(Map<String, dynamic> json) {
    return WalletTransaction(
      id: _toInt(json['id']),
      type: (json['type'] ?? '').toString(),
      amount: _toInt(json['amount']),
      saldoSetelah: _toInt(json['saldo_setelah']),
      keterangan: (json['keterangan'] ?? 'Transaksi').toString(),
      isDebit: json['is_debit'] == true,
      typeCode: json['type_code'] as String?,
      createdAt: _parseDate(json['created_at']),
      metaSafe:
          (json['meta_safe'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  static int _toInt(dynamic v) {
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    return DateTime.tryParse(v.toString());
  }
}
