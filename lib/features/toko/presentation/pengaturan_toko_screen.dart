import 'package:zasha_core/zasha_core.dart';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../data/toko_settings_repository.dart';
import '../domain/toko_profil.dart';

/// Layar "Pengaturan Toko" — mitra ganti sendiri foto profil/logo & foto
/// background/cover toko (20 Juli 2026, sebelumnya cuma bisa diisi admin
/// lewat Filament). Route: `/toko/pengaturan`.
///
/// Layout: cover 16:9 di atas (tap → ganti), foto profil bulat menjorok di
/// atas cover (tap → ganti) + nama toko di bawahnya — gaya header profil
/// media sosial standar.
class PengaturanTokoScreen extends ConsumerStatefulWidget {
  const PengaturanTokoScreen({super.key});

  @override
  ConsumerState<PengaturanTokoScreen> createState() =>
      _PengaturanTokoScreenState();
}

class _PengaturanTokoScreenState extends ConsumerState<PengaturanTokoScreen> {
  late Future<TokoProfil> _tokoFuture;

  // Baris terpisah biar overlay spinner cuma nempel di tile yang lagi
  // diupload (bukan nge-block seluruh layar).
  bool _uploadingFoto = false;
  bool _uploadingCover = false;

  @override
  void initState() {
    super.initState();
    _tokoFuture = ref.read(tokoSettingsRepositoryProvider).getTokoProfil();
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

  Future<void> _pickAndUpload({required bool isCover}) async {
    if (_uploadingFoto || _uploadingCover) return;

    final source = await _showSourceSheet();
    if (source == null || !mounted) return;

    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 90,
    );
    if (picked == null || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      if (isCover) {
        _uploadingCover = true;
      } else {
        _uploadingFoto = true;
      }
    });

    try {
      final repo = ref.read(tokoSettingsRepositoryProvider);
      final toko = isCover
          ? await repo.uploadCoverToko(File(picked.path))
          : await repo.uploadFotoToko(File(picked.path));
      if (!mounted) return;
      setState(() => _tokoFuture = Future.value(toko));
      messenger.showSnackBar(SnackBar(
        content: Text(isCover
            ? 'Foto cover toko berhasil diperbarui.'
            : 'Foto profil toko berhasil diperbarui.'),
        backgroundColor: AppColors.success,
        behavior: SnackBarBehavior.floating,
      ));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text(e.message),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    } finally {
      if (mounted) {
        setState(() {
          if (isCover) {
            _uploadingCover = false;
          } else {
            _uploadingFoto = false;
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        title: const Text('Pengaturan Toko'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => context.pop(),
        ),
      ),
      body: FutureBuilder<TokoProfil>(
        future: _tokoFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
              child: CircularProgressIndicator(color: AppColors.slate800),
            );
          }
          if (snapshot.hasError || !snapshot.hasData) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Gagal memuat data toko.'),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: () => setState(() {
                        _tokoFuture = ref.read(tokoSettingsRepositoryProvider).getTokoProfil();
                      }),
                      child: const Text('Coba Lagi'),
                    ),
                  ],
                ),
              ),
            );
          }

          final toko = snapshot.data!;
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    _CoverTile(
                      url: toko.fotoCoverUrl,
                      uploading: _uploadingCover,
                      onTap: () => _pickAndUpload(isCover: true),
                    ),
                    Positioned(
                      left: 20,
                      bottom: -40,
                      child: _ProfilAvatar(
                        url: toko.fotoUrl,
                        uploading: _uploadingFoto,
                        onTap: () => _pickAndUpload(isCover: false),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 52),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    toko.namaToko,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppColors.slate800,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    'Ketuk foto profil atau cover di atas untuk menggantinya.',
                    style: TextStyle(fontSize: 12, color: AppColors.slate600),
                  ),
                ),
                const SizedBox(height: 24),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _TarifSection(
                    key: ValueKey(toko.tarifPerKm),
                    tarifPerKm: toko.tarifPerKm,
                    onSaved: (updated) => setState(() {
                      _tokoFuture = Future.value(updated);
                    }),
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Section "Tarif Ongkir per KM" — input angka + tombol simpan. Nilai
/// dibaca LANGSUNG (tanpa cache) oleh kalkulasi ongkir order jastip
/// berikutnya, jadi berubah instan setelah disimpan.
class _TarifSection extends ConsumerStatefulWidget {
  final double? tarifPerKm;
  final ValueChanged<TokoProfil> onSaved;

  const _TarifSection({super.key, required this.tarifPerKm, required this.onSaved});

  @override
  ConsumerState<_TarifSection> createState() => _TarifSectionState();
}

class _TarifSectionState extends ConsumerState<_TarifSection> {
  late final TextEditingController _ctrl;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(
      text: widget.tarifPerKm == null ? '' : widget.tarifPerKm!.round().toString(),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _simpan() async {
    final text = _ctrl.text.trim();
    final tarif = text.isEmpty ? null : double.tryParse(text);

    if (text.isNotEmpty && (tarif == null || tarif < 0)) {
      setState(() => _error = 'Tarif harus berupa angka positif.');
      return;
    }

    setState(() {
      _error = null;
      _saving = true;
    });

    final messenger = ScaffoldMessenger.of(context);
    try {
      final updated = await ref.read(tokoSettingsRepositoryProvider).updateTarif(tarif);
      if (!mounted) return;
      widget.onSaved(updated);
      messenger.showSnackBar(const SnackBar(
        content: Text('Tarif ongkir berhasil disimpan.'),
        backgroundColor: AppColors.success,
        behavior: SnackBarBehavior.floating,
      ));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text(e.message),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Tarif Ongkir per KM',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: AppColors.slate800,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Kosongkan kalau ongkir diurus di luar app / flat rate.',
            style: TextStyle(fontSize: 12, color: AppColors.slate600),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  keyboardType: const TextInputType.numberWithOptions(),
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    hintText: '0',
                    prefixText: 'Rp ',
                    isDense: true,
                    errorText: _error,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.slate200),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.slate200),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.gold, width: 1.5),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 46,
                child: ElevatedButton(
                  onPressed: _saving ? null : _simpan,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.gold,
                    foregroundColor: AppColors.navy,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.navy),
                        )
                      : const Text('Simpan', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CoverTile extends StatelessWidget {
  final String? url;
  final bool uploading;
  final VoidCallback onTap;
  const _CoverTile({required this.url, required this.uploading, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(
              color: AppColors.slate200,
              child: url != null
                  ? CachedNetworkImage(
                      imageUrl: url!,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => const Icon(
                        Icons.image_not_supported_outlined,
                        color: AppColors.slate400,
                      ),
                    )
                  : const Center(
                      child: Icon(
                        Icons.add_photo_alternate_outlined,
                        size: 36,
                        color: AppColors.slate400,
                      ),
                    ),
            ),
            Positioned(
              right: 12,
              bottom: 12,
              child: _EditBadge(uploading: uploading),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfilAvatar extends StatelessWidget {
  final String? url;
  final bool uploading;
  final VoidCallback onTap;
  const _ProfilAvatar({required this.url, required this.uploading, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 88,
        height: 88,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 3),
          color: AppColors.slate200,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            url != null
                ? CachedNetworkImage(
                    imageUrl: url!,
                    fit: BoxFit.cover,
                    errorWidget: (_, _, _) => const Icon(
                      Icons.storefront_outlined,
                      color: AppColors.slate400,
                    ),
                  )
                : const Icon(Icons.storefront_outlined, color: AppColors.slate400, size: 32),
            Positioned(
              right: 0,
              bottom: 0,
              child: _EditBadge(uploading: uploading, small: true),
            ),
          ],
        ),
      ),
    );
  }
}

class _EditBadge extends StatelessWidget {
  final bool uploading;
  final bool small;
  const _EditBadge({required this.uploading, this.small = false});

  @override
  Widget build(BuildContext context) {
    final size = small ? 26.0 : 34.0;
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: AppColors.gold,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: uploading
          ? SizedBox(
              width: size * 0.5,
              height: size * 0.5,
              child: const CircularProgressIndicator(strokeWidth: 2, color: AppColors.navy),
            )
          : Icon(Icons.camera_alt_rounded, size: size * 0.55, color: AppColors.navy),
    );
  }
}
