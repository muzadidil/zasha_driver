import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../data/referral_repository.dart';
import '../domain/referral_data.dart';

class ReferralScreen extends ConsumerWidget {
  const ReferralScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(referralProvider);

    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        backgroundColor: AppColors.navy,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Ajak Teman',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
      ),
      body: async.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: AppColors.slate800),
        ),
        error: (e, _) => _ErrorView(
          message: e.toString().replaceAll('Exception: ', ''),
          onRetry: () => ref.invalidate(referralProvider),
        ),
        data: (data) => RefreshIndicator(
          color: AppColors.slate800,
          onRefresh: () async {
            ref.invalidate(referralProvider);
            await ref.read(referralProvider.future);
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
            children: [
              _KodeCard(data: data),
              const SizedBox(height: 16),
              _StatsRow(data: data),
              const SizedBox(height: 16),
              _InfoBanner(),
              const SizedBox(height: 20),
              _DownlineList(downlines: data.downlines),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Kartu kode referral ──────────────────────────────────────────────────────

class _KodeCard extends ConsumerStatefulWidget {
  final ReferralData data;
  const _KodeCard({required this.data});

  @override
  ConsumerState<_KodeCard> createState() => _KodeCardState();
}

class _KodeCardState extends ConsumerState<_KodeCard> {
  late String _kode;

  @override
  void initState() {
    super.initState();
    _kode = widget.data.referralCode.isNotEmpty ? widget.data.referralCode : '—';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.navy, AppColors.navyDark, AppColors.navyDeepest],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Kode Referral Kamu',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  _kode,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 32,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 4,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Edit kode referral',
                icon: const Icon(Icons.edit_rounded, size: 20),
                color: Colors.white70,
                onPressed: () => _showEditDialog(context),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: _ActionButton(
                  icon: Icons.copy_rounded,
                  label: 'Salin',
                  onTap: () => _salin(context, _kode),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _ActionButton(
                  icon: Icons.share_rounded,
                  label: 'Bagikan',
                  filled: true,
                  onTap: () => _bagikan(_kode),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _salin(BuildContext context, String kode) {
    if (kode == '—') return;
    Clipboard.setData(ClipboardData(text: kode));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Kode disalin'),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _bagikan(String kode) {
    if (kode == '—') return;
    Share.share(
      'Yuk gabung jadi mitra Zasha! Pakai kode referral aku: $kode. '
      'Download: https://zasha.online/downloads/mitra.apk',
    );
  }

  Future<void> _showEditDialog(BuildContext context) async {
    final ctrl = TextEditingController(
      text: _kode == '—' ? '' : _kode,
    );
    // Riverpod ref valid di sini karena widget masih mounted.
    final repo = ref.read(referralRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => _EditKodeDialog(
        initialKode: _kode == '—' ? '' : _kode,
        ctrl: ctrl,
        repo: repo,
        onSuccess: (newKode) {
          if (mounted) setState(() => _kode = newKode);
          messenger.showSnackBar(
            const SnackBar(
              content: Text('Kode referral diperbarui'),
              behavior: SnackBarBehavior.floating,
              duration: Duration(seconds: 2),
            ),
          );
        },
      ),
    );

    ctrl.dispose();
  }
}

/// Dialog edit kode — StatefulWidget sendiri supaya loading state terisolasi
/// di dalam dialog, tidak rebuild kartu utama.
class _EditKodeDialog extends StatefulWidget {
  final String initialKode;
  final TextEditingController ctrl;
  final ReferralRepository repo;
  final ValueChanged<String> onSuccess;

  const _EditKodeDialog({
    required this.initialKode,
    required this.ctrl,
    required this.repo,
    required this.onSuccess,
  });

  @override
  State<_EditKodeDialog> createState() => _EditKodeDialogState();
}

class _EditKodeDialogState extends State<_EditKodeDialog> {
  bool _loading = false;
  String? _error;

  bool _isValid(String v) =>
      v.length >= 4 && v.length <= 16 && RegExp(r'^[A-Z0-9]+$').hasMatch(v);

  Future<void> _simpan() async {
    final kode = widget.ctrl.text.trim().toUpperCase();
    if (!_isValid(kode)) {
      setState(() => _error = 'Kode harus 4–16 karakter huruf/angka.');
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final result = await widget.repo.updateCode(kode);
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onSuccess(result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(
        'Edit Kode Referral',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: widget.ctrl,
            enabled: !_loading,
            autofocus: true,
            maxLength: 16,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [
              // Hanya huruf + angka, auto-uppercase
              FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9]')),
              _UpperCaseFormatter(),
            ],
            decoration: InputDecoration(
              hintText: 'Contoh: ZAINAL99',
              counterText: '',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              errorText: _error,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _loading ? null : _simpan(),
          ),
          const SizedBox(height: 8),
          const Text(
            '4–16 karakter, huruf dan angka saja.',
            style: TextStyle(fontSize: 11, color: AppColors.slate600),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _loading ? null : () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.navy),
          onPressed: _loading ? null : _simpan,
          child: _loading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Simpan'),
        ),
      ],
    );
  }
}

/// Formatter yang paksa semua input ke uppercase secara realtime.
class _UpperCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return newValue.copyWith(text: newValue.text.toUpperCase());
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool filled;
  final VoidCallback onTap;

  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    if (filled) {
      return FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.gold,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          minimumSize: const Size(double.infinity, 0),
        ),
        onPressed: onTap,
        icon: Icon(icon, size: 16),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
      );
    }
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        side: const BorderSide(color: Colors.white54),
        padding: const EdgeInsets.symmetric(vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        minimumSize: const Size(double.infinity, 0),
      ),
      onPressed: onTap,
      icon: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
    );
  }
}

// ─── 2 kartu statistik ────────────────────────────────────────────────────────

class _StatsRow extends StatelessWidget {
  final ReferralData data;
  const _StatsRow({required this.data});

  @override
  Widget build(BuildContext context) {
    final rupiah = NumberFormat.currency(
      locale: 'id_ID',
      symbol: 'Rp ',
      decimalDigits: 0,
    );

    return Row(
      children: [
        Expanded(
          child: _StatCard(
            icon: Icons.group_rounded,
            iconColor: AppColors.info,
            label: 'Total Rekrutan',
            value: data.totalDownline.toString(),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _StatCard(
            icon: Icons.monetization_on_rounded,
            iconColor: AppColors.success,
            label: 'Total Bonus',
            value: rupiah.format(data.totalBonus),
            smallValue: true,
          ),
        ),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final bool smallValue;

  const _StatCard({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    this.smallValue = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: iconColor, size: 18),
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: TextStyle(
              fontSize: smallValue ? 14 : 22,
              fontWeight: FontWeight.w900,
              color: AppColors.slate800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.slate600,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Banner info ──────────────────────────────────────────────────────────────

class _InfoBanner extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.info.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.info.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded, color: AppColors.info, size: 16),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Ajak teman jadi mitra. Tiap mereka selesaikan order, kamu dapat bonus 1%.',
              style: TextStyle(
                fontSize: 13,
                color: AppColors.slate800,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Daftar rekrutan ──────────────────────────────────────────────────────────

class _DownlineList extends StatelessWidget {
  final List<ReferralDownline> downlines;
  const _DownlineList({required this.downlines});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            'REKRUTAN',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: AppColors.slate600,
              letterSpacing: 0.5,
            ),
          ),
        ),
        if (downlines.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 32),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.slate200),
            ),
            child: const Column(
              children: [
                Icon(Icons.people_outline_rounded,
                    size: 40, color: AppColors.slate400),
                SizedBox(height: 10),
                Text(
                  'Belum ada rekrutan. Bagikan kodemu!',
                  style: TextStyle(
                    fontSize: 13,
                    color: AppColors.slate600,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.slate200),
            ),
            child: Column(
              children: List.generate(downlines.length, (i) {
                return Column(
                  children: [
                    _DownlineTile(downline: downlines[i]),
                    if (i < downlines.length - 1)
                      const Divider(
                          height: 1, indent: 56, color: AppColors.slate200),
                  ],
                );
              }),
            ),
          ),
      ],
    );
  }
}

class _DownlineTile extends StatelessWidget {
  final ReferralDownline downline;
  const _DownlineTile({required this.downline});

  @override
  Widget build(BuildContext context) {
    final (Color badgeColor, String badgeLabel) = switch (downline.status) {
      'active'    => (AppColors.success, 'Aktif'),
      'pending'   => (AppColors.warning, 'Pending'),
      'suspended' => (AppColors.danger,  'Suspend'),
      _           => (AppColors.slate400, downline.status),
    };

    final formattedDate = _formatDate(downline.joinedAt);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.navy.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: Text(
              downline.nama.isNotEmpty
                  ? downline.nama.substring(0, 1).toUpperCase()
                  : '?',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w900,
                color: AppColors.slate800,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  downline.nama.isNotEmpty ? downline.nama : 'Anonim',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.slate800,
                  ),
                ),
                Text(
                  'Bergabung $formattedDate',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.slate600,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              badgeLabel,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: badgeColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _formatDate(String raw) {
    if (raw.isEmpty) return '—';
    try {
      final dt = DateTime.parse(raw);
      return DateFormat('d MMM yyyy', 'id').format(dt);
    } catch (_) {
      return raw;
    }
  }
}

// ─── Error view ───────────────────────────────────────────────────────────────

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off_rounded,
                size: 48, color: AppColors.slate400),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 13, color: AppColors.slate600, height: 1.5),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: AppColors.navy),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Coba Lagi'),
            ),
          ],
        ),
      ),
    );
  }
}
