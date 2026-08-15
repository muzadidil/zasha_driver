import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../data/laporan_bug_repository.dart';

/// Form "Laporkan Bug" / penyalahgunaan. Pola sama dgn screen form lain
/// (AppBar back + Form + InputField + PrimaryButton). Severity TIDAK
/// ditampilkan — di-hardcode "medium" di repository.
class LaporanBugScreen extends ConsumerStatefulWidget {
  const LaporanBugScreen({super.key});

  @override
  ConsumerState<LaporanBugScreen> createState() => _LaporanBugScreenState();
}

class _LaporanBugScreenState extends ConsumerState<LaporanBugScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleCtrl = TextEditingController();
  final _deskripsiCtrl = TextEditingController();

  // 'bug' | 'abuse' — value yang dikirim ke backend.
  String _kategori = 'bug';
  bool _submitting = false;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _deskripsiCtrl.dispose();
    super.dispose();
  }

  String? _validTitle(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return 'Judul wajib diisi';
    if (s.length < 3) return 'Judul minimal 3 karakter';
    if (s.length > 200) return 'Judul maksimal 200 karakter';
    return null;
  }

  String? _validDeskripsi(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return 'Penjelasan wajib diisi';
    if (s.length < 10) return 'Penjelasan minimal 10 karakter';
    if (s.length > 5000) return 'Penjelasan maksimal 5000 karakter';
    return null;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);
    try {
      await ref.read(laporanBugRepositoryProvider).kirim(
            kategori: _kategori,
            title: _titleCtrl.text.trim(),
            deskripsi: _deskripsiCtrl.text.trim(),
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Laporan terkirim, terima kasih'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ),
      );
      // Clear form + balik ke halaman sebelumnya.
      _formKey.currentState!.reset();
      _titleCtrl.clear();
      _deskripsiCtrl.clear();
      context.pop();
    } on ApiException catch (e) {
      // 429 (Too Many Attempts) → pesan ramah, jangan tampilkan teks mentah
      // backend. Status lain biarkan pakai pesan aslinya.
      _snack(e.statusCode == 429
          ? 'Kamu sudah mengirim beberapa laporan. Tunggu sebentar lalu '
              'coba lagi ya.'
          : e.message);
    } catch (_) {
      _snack('Gagal mengirim laporan. Coba lagi.');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        title: const Text('Laporkan Bug'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => context.pop(),
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            const Text(
              'Temukan masalah atau penyalahgunaan? Ceritakan ke kami — tim '
              'Zasha akan menindaklanjuti.',
              style: TextStyle(fontSize: 13, color: AppColors.slate600),
            ),
            const SizedBox(height: 20),
            // ── Jenis laporan ──────────────────────────────────────────────
            const Text(
              'Jenis Laporan',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.slate800,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.slate200),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _kategori,
                  isExpanded: true,
                  borderRadius: BorderRadius.circular(12),
                  items: const [
                    DropdownMenuItem(
                      value: 'bug',
                      child: Text('Bug / Error Aplikasi'),
                    ),
                    DropdownMenuItem(
                      value: 'abuse',
                      child: Text('Laporan Penyalahgunaan'),
                    ),
                  ],
                  onChanged: _submitting
                      ? null
                      : (v) {
                          if (v != null) setState(() => _kategori = v);
                        },
                ),
              ),
            ),
            const SizedBox(height: 18),
            InputField(
              label: 'Judul',
              hint: 'Ringkas masalahnya dalam 1 kalimat',
              controller: _titleCtrl,
              keyboardType: TextInputType.text,
              prefixIcon: Icons.title_rounded,
              inputFormatters: [LengthLimitingTextInputFormatter(200)],
              validator: _validTitle,
            ),
            const SizedBox(height: 18),
            InputField(
              label: 'Penjelasan',
              hint: 'Jelaskan detail masalah / kejadiannya (min. 10 karakter)',
              controller: _deskripsiCtrl,
              keyboardType: TextInputType.multiline,
              maxLines: 6,
              inputFormatters: [LengthLimitingTextInputFormatter(5000)],
              validator: _validDeskripsi,
            ),
            const SizedBox(height: 24),
            PrimaryButton(
              label: 'Kirim Laporan',
              loading: _submitting,
              onPressed: _submit,
            ),
          ],
        ),
      ),
    );
  }
}
