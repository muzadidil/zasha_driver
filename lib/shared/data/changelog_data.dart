import 'package:zasha_core/zasha_core.dart';

/// Hardcode untuk sekarang — isi manual tiap rilis. Bisa dibuat dinamis
/// (fetch dari backend) di sesi terpisah kalau perlu. Data spesifik
/// zasha_mitra — [ChangelogEntry]/[ChangelogScreen] sendiri ada di
/// package:zasha_core (dipakai lintas app).
const List<ChangelogEntry> kChangelogMitra = [
  ChangelogEntry(
    versi: '1.1.0',
    tanggal: '20 Juli 2026',
    poin: [
      'Mitra bisa ganti sendiri foto profil & cover toko.',
      'Mitra bisa atur sendiri tarif ongkir per km.',
    ],
  ),
];
