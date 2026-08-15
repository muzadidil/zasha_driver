import 'package:zasha_core/zasha_core.dart';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../features/bidding/data/bidding_mitra_repository.dart';
import 'profile_provider.dart';

class ProfilScreen extends ConsumerStatefulWidget {
  const ProfilScreen({super.key});

  @override
  ConsumerState<ProfilScreen> createState() => _ProfilScreenState();
}

class _ProfilScreenState extends ConsumerState<ProfilScreen> {
  bool _uploading = false;

  Future<void> _pickAndUpload() async {
    final source = await _showSourceSheet();
    if (source == null) return;

    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: source,
      maxWidth: 800,
      maxHeight: 800,
      imageQuality: 85,
    );
    if (picked == null) return;
    if (!mounted) return;

    setState(() => _uploading = true);
    try {
      final repo = ref.read(biddingMitraRepositoryProvider);
      await repo.uploadAvatar(File(picked.path));
      ref.invalidate(profileProvider);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message), backgroundColor: Colors.red),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gagal upload foto. Coba lagi.'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<ImageSource?> _showSourceSheet() async {
    return showModalBottomSheet<ImageSource>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.slate200,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Ganti Foto Profil',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppColors.slate800,
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: AppColors.slate800),
              title: const Text('Pilih dari Galeri'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded, color: AppColors.slate800),
              title: const Text('Ambil Foto'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profileAsync = ref.watch(profileProvider);
    final profile = profileAsync.valueOrNull;

    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        title: const Text('Profil Mitra'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => context.pop(),
        ),
      ),
      body: profile == null && profileAsync.isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.slate800),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                _avatarHeader(profile),
                const SizedBox(height: 16),
                _detailCard(context, profile),
              ],
            ),
    );
  }

  // ── Header avatar + nama ──────────────────────────────────────────────────
  Widget _avatarHeader(ZashaProfile? profile) {
    final nama = profile?.nama ?? '';
    return Column(
      children: [
        GestureDetector(
          onTap: _uploading ? null : _pickAndUpload,
          child: Stack(
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: AppColors.gold,
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: Colors.white, width: 2),
                ),
                clipBehavior: Clip.antiAlias,
                alignment: Alignment.center,
                child: _uploading
                    ? const CircularProgressIndicator(
                        color: AppColors.navyDeepest,
                        strokeWidth: 2.5,
                      )
                    : _avatar(nama, profile?.avatarUrl),
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: _uploading ? AppColors.slate400 : AppColors.navy,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  child: const Icon(
                    Icons.photo_camera_rounded,
                    size: 14,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          profile == null ? 'Memuat...' : (nama.isEmpty ? '—' : nama),
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w900,
            color: AppColors.slate800,
          ),
        ),
      ],
    );
  }

  Widget _avatar(String nama, String? avatarUrl) {
    if (avatarUrl != null && avatarUrl.isNotEmpty) {
      return CachedNetworkImage(
        imageUrl: avatarUrl,
        width: 96,
        height: 96,
        fit: BoxFit.cover,
        placeholder: (_, _) => _avatarFallback(nama),
        errorWidget: (_, _, _) => _avatarFallback(nama),
      );
    }
    return _avatarFallback(nama);
  }

  Widget _avatarFallback(String nama) {
    if (nama.isEmpty) {
      return const Icon(
        Icons.person_rounded,
        size: 44,
        color: AppColors.navyDeepest,
      );
    }
    return Text(
      nama.substring(0, 1).toUpperCase(),
      style: const TextStyle(
        fontSize: 40,
        fontWeight: FontWeight.w900,
        color: AppColors.navyDeepest,
      ),
    );
  }

  // ── Detail card ───────────────────────────────────────────────────────────
  Widget _detailCard(BuildContext context, ZashaProfile? profile) {
    final rows = <Widget>[
      _detailRow(
        icon: Icons.phone_rounded,
        label: 'Nomor HP',
        value: _displayHp(profile?.hp),
      ),
      _detailRow(
        icon: Icons.badge_rounded,
        label: 'NIK KTP',
        value: _maskNik(profile?.ktpNik),
        muted: profile?.ktpNik == null || (profile?.ktpNik?.isEmpty ?? true),
      ),
      _detailRow(
        icon: Icons.location_on_rounded,
        label: 'Alamat',
        value: (profile?.alamat != null && profile!.alamat!.isNotEmpty)
            ? profile.alamat!
            : 'Belum diset',
        muted: profile?.alamat == null || (profile?.alamat?.isEmpty ?? true),
        onTap: () => context.push('/akun/lokasi'),
      ),
      if (profile?.createdAt != null)
        _detailRow(
          icon: Icons.event_rounded,
          label: 'Bergabung sejak',
          value: _displayDate(profile!.createdAt!),
        ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        children: List.generate(rows.length, (i) {
          return Column(
            children: [
              rows[i],
              if (i < rows.length - 1)
                const Divider(
                  height: 1,
                  indent: 56,
                  color: AppColors.slate200,
                ),
            ],
          );
        }),
      ),
    );
  }

  Widget _detailRow({
    required IconData icon,
    required String label,
    required String value,
    bool muted = false,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.navy.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, size: 16, color: AppColors.slate800),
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
                  const SizedBox(height: 2),
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: muted ? AppColors.slate400 : AppColors.slate800,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            if (onTap != null)
              const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.slate400,
              ),
          ],
        ),
      ),
    );
  }

  String _displayHp(String? hp) {
    final v = (hp ?? '').trim();
    return v.isEmpty ? '—' : v;
  }

  String _maskNik(String? nik) {
    final v = (nik ?? '').trim();
    if (v.isEmpty) return 'Belum tersedia';
    if (v.length < 10) return v;
    final head = v.substring(0, 6);
    final tail = v.substring(v.length - 4);
    final masked = 'X' * (v.length - 10);
    return '$head$masked$tail';
  }

  String _displayDate(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year}';
}
