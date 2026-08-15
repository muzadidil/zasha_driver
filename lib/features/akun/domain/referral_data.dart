/// Domain model untuk response GET /api/v1/zasha/referral.
class ReferralDownline {
  final String nama;
  final String joinedAt;
  final String status;

  const ReferralDownline({
    required this.nama,
    required this.joinedAt,
    required this.status,
  });

  factory ReferralDownline.fromJson(Map<String, dynamic> j) {
    return ReferralDownline(
      nama:     (j['nama']      as String? ?? '').trim(),
      joinedAt: (j['joined_at'] as String? ?? ''),
      status:   (j['status']    as String? ?? ''),
    );
  }
}

class ReferralData {
  final String referralCode;
  final int totalDownline;
  final int totalBonus;
  final List<ReferralDownline> downlines;

  const ReferralData({
    required this.referralCode,
    required this.totalDownline,
    required this.totalBonus,
    required this.downlines,
  });

  factory ReferralData.fromJson(Map<String, dynamic> j) {
    final raw = j['downlines'];
    final list = raw is List
        ? raw
            .whereType<Map<String, dynamic>>()
            .map(ReferralDownline.fromJson)
            .toList()
        : <ReferralDownline>[];

    return ReferralData(
      referralCode:  (j['referral_code']  as String? ?? ''),
      totalDownline: (j['total_downline'] as num? ?? 0).toInt(),
      totalBonus:    (j['total_bonus']    as num? ?? 0).toInt(),
      downlines:     list,
    );
  }
}
