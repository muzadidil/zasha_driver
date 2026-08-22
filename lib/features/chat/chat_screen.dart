import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'domain/chat_message.dart';
import 'state/chat_notifier.dart';

/// Chat per-order — PERSPEKTIF MITRA.
///
/// Beda dari app pelanggan:
/// - AppBar tampil nama PELANGGAN (lawan bicara).
/// - Bubble: pesan MITRA di KANAN (navy), pesan PELANGGAN di KIRI (putih).
class ChatScreen extends ConsumerStatefulWidget {
  final int orderId;
  final String? pelangganNama;

  const ChatScreen({super.key, required this.orderId, this.pelangganNama});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final TextEditingController _ctrl = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final FocusNode _focus = FocusNode();
  int _lastMsgCount = 0;

  @override
  void dispose() {
    _ctrl.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _maybeAutoScroll() {
    if (!_scroll.hasClients) return;
    // Pakai postFrame supaya layout dgn item baru udah selesai.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _send() async {
    final text = _ctrl.text;
    if (text.trim().isEmpty) return;
    _ctrl.clear();
    await ref.read(chatNotifierProvider(widget.orderId).notifier).send(text);
  }

  /// Pesan cepat: LANGSUNG kirim, tidak menaruh ke kolom ketik — itu inti
  /// gunanya (satu tap saat lagi di jalan/pegang motor). Kolom ketik yang
  /// sedang berisi draft TIDAK diganggu.
  Future<void> _kirimCepat(String teks) async {
    if (ref.read(chatNotifierProvider(widget.orderId)).sending) return;
    await ref.read(chatNotifierProvider(widget.orderId).notifier).send(teks);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chatNotifierProvider(widget.orderId));
    // Auto-scroll saat ada pesan baru.
    if (state.messages.length != _lastMsgCount) {
      _lastMsgCount = state.messages.length;
      _maybeAutoScroll();
    }
    // Snack untuk error transient (network/server).
    ref.listen<ChatState>(chatNotifierProvider(widget.orderId), (prev, next) {
      if (next.error != null && next.error != prev?.error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(next.error!),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
        ref.read(chatNotifierProvider(widget.orderId).notifier).clearError();
      }
    });

    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        backgroundColor: AppColors.navy,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/papan'),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.pelangganNama?.isNotEmpty == true
                  ? widget.pelangganNama!
                  : 'Pelanggan',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: state.realtimeReady
                        ? AppColors.success
                        : AppColors.slate400,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  state.realtimeReady ? 'Online' : 'Offline mode',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Colors.white70,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      body: Container(
        color: AppColors.bgWash,
        child: Column(
          children: [
            Expanded(child: _buildBody(state)),
            _buildInputBar(state),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(ChatState state) {
    if (state.loadingInitial) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.slate800),
      );
    }
    if (state.messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.chat_bubble_outline_rounded,
                size: 48,
                color: AppColors.slate400,
              ),
              const SizedBox(height: 12),
              Text(
                'Mulai chat dengan ${widget.pelangganNama ?? "pelanggan"}.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: AppColors.slate600),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
      itemCount: state.messages.length,
      itemBuilder: (_, i) {
        final m = state.messages[i];
        // PERSPEKTIF MITRA: "saya" = mitra → bubble kanan (navy).
        final isMe = m.sender == ChatSender.mitra;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _MessageBubble(
            message: m,
            isMe: isMe,
            onRetry: m.status == ChatMessageStatus.failed && m.tempId != null
                ? () => ref
                      .read(chatNotifierProvider(widget.orderId).notifier)
                      .retry(m.tempId!)
                : null,
          ),
        );
      },
    );
  }

  Widget _buildInputBar(ChatState state) {
    return Container(
      padding: EdgeInsets.fromLTRB(
        12,
        10,
        12,
        10 + MediaQuery.of(context).viewPadding.bottom,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.slate200, width: 1)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Pesan cepat — bisa digeser mendatar supaya tidak memakan tinggi
          // layar chat walau kalimatnya bertambah nanti.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(bottom: 10),
            child: QuickReplyChips(
              options: QuickChat.mitra,
              enabled: !state.sending,
              onTap: _kirimCepat,
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(maxHeight: 120),
                  decoration: BoxDecoration(
                    color: AppColors.bgWash,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: TextField(
                    controller: _ctrl,
                    focusNode: _focus,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.newline,
                    inputFormatters: [LengthLimitingTextInputFormatter(1000)],
                    decoration: const InputDecoration(
                      hintText: 'Tulis pesan…',
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: state.sending ? null : _send,
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    color: AppColors.gold,
                    shape: BoxShape.circle,
                  ),
                  child: state.sending
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(
                          Icons.send_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final ChatMessage message;
  final bool isMe;
  final VoidCallback? onRetry;

  const _MessageBubble({
    required this.message,
    required this.isMe,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final bg = isMe ? AppColors.navy : AppColors.surface;
    final fg = isMe ? Colors.white : AppColors.slate800;
    final align = isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final radius = BorderRadius.only(
      topLeft: const Radius.circular(16),
      topRight: const Radius.circular(16),
      bottomLeft: Radius.circular(isMe ? 16 : 4),
      bottomRight: Radius.circular(isMe ? 4 : 16),
    );

    final timeStr = _formatTime(message.createdAt);
    final isFailed = message.status == ChatMessageStatus.failed;
    final isPending = message.status == ChatMessageStatus.pending;
    // Ceklist read-receipt:
    //   - Hanya untuk pesan SENDIRI (isMe = mitra).
    //   - Hanya saat status sudah `sent` (pending/failed sudah punya indikator
    //     sendiri: clock / error).
    //   - readAt null = abu (1 check), readAt terisi = biru (2 check).
    final showReceipt = isMe && !isPending && !isFailed;
    final isRead = message.readAt != null;

    return Row(
      mainAxisAlignment: isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Flexible(
          child: Column(
            crossAxisAlignment: align,
            children: [
              Container(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.of(context).size.width * 0.72,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: radius,
                  border: isMe ? null : Border.all(color: AppColors.slate200),
                ),
                child: Text(
                  message.message,
                  style: TextStyle(fontSize: 14, height: 1.35, color: fg),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 3, left: 4, right: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (timeStr.isNotEmpty)
                      Text(
                        timeStr,
                        style: const TextStyle(
                          fontSize: 10,
                          color: AppColors.slate400,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (isPending) ...[
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.schedule,
                        size: 11,
                        color: AppColors.slate400,
                      ),
                    ],
                    if (showReceipt) ...[
                      const SizedBox(width: 4),
                      Icon(
                        isRead ? Icons.done_all : Icons.check,
                        size: 13,
                        color: isRead ? AppColors.info : AppColors.slate400,
                      ),
                    ],
                    if (isFailed) ...[
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: onRetry,
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.error_outline,
                              size: 12,
                              color: AppColors.danger,
                            ),
                            SizedBox(width: 3),
                            Text(
                              'Gagal · Kirim ulang',
                              style: TextStyle(
                                fontSize: 10,
                                color: AppColors.danger,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _formatTime(DateTime? dt) {
    if (dt == null) return '';
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh.$mm';
  }
}
