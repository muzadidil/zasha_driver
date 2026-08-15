import 'package:zasha_core/zasha_core.dart';
import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/polling_config.dart';
import '../../../core/realtime/chat_pusher_service.dart';
import '../data/chat_repository.dart';
import '../domain/chat_message.dart';

/// Fallback pesan error generik (mitra app belum punya helper
/// user_friendly_error seperti app pelanggan).
String _friendlyError(Object e) {
  if (e is ApiException) return e.message;
  return e.toString().replaceAll('Exception: ', '');
}

@immutable
class ChatState {
  final List<ChatMessage> messages;
  final bool loadingInitial;
  final bool sending;
  final String? error;
  final bool realtimeReady;

  const ChatState({
    this.messages = const [],
    this.loadingInitial = false,
    this.sending = false,
    this.error,
    this.realtimeReady = false,
  });

  ChatState copyWith({
    List<ChatMessage>? messages,
    bool? loadingInitial,
    bool? sending,
    String? error,
    bool clearError = false,
    bool? realtimeReady,
  }) {
    return ChatState(
      messages: messages ?? this.messages,
      loadingInitial: loadingInitial ?? this.loadingInitial,
      sending: sending ?? this.sending,
      error: clearError ? null : (error ?? this.error),
      realtimeReady: realtimeReady ?? this.realtimeReady,
    );
  }
}

/// AudioPlayer reusable — satu instance untuk seluruh sesi chat mitra.
/// Fire-and-forget: tidak perlu await, error diabaikan silent.
final _audioPlayer = AudioPlayer();

void _playNotif() {
  _audioPlayer
      .stop()
      .then((_) => _audioPlayer.play(AssetSource('sounds/notif.mp3')))
      .catchError((_) {});
}

/// Notifier per orderId. Konsumsi:
/// - History HTTP saat construct
/// - Pusher subscription (toleran fail — kalau gak available, chat tetap
///   jalan via HTTP, cuma tidak real-time)
/// - POST send dengan optimistic insert + tempId
///
/// PERSPEKTIF MITRA: optimistic message di-tag `ChatSender.mitra` ("saya"
/// = mitra di app ini). Backend tetap set sender_type final dari guard.
class ChatNotifier extends StateNotifier<ChatState> {
  ChatNotifier(this._ref, this.orderId) : super(const ChatState()) {
    _bootstrap();
  }

  final Ref _ref;
  final int orderId;

  StreamSubscription<ChatRealtimeEvent>? _rtSub;
  int _tempCounter = 0;

  Future<void> _bootstrap() async {
    state = state.copyWith(loadingInitial: true, clearError: true);
    try {
      final page = await _ref
          .read(chatRepositoryProvider)
          .loadHistory(orderId);
      state = state.copyWith(
        messages: page.messages,
        loadingInitial: false,
      );
    } on ApiException catch (e) {
      state = state.copyWith(loadingInitial: false, error: e.message);
    } catch (e) {
      state = state.copyWith(
        loadingInitial: false,
        error: _friendlyError(e),
      );
    }
    // Realtime subscribe — fail silent, chat tetap jalan via HTTP.
    try {
      final stream = await ChatPusherService.instance.subscribeChat(orderId);
      _rtSub = stream.listen(_onBroadcast);
      state = state.copyWith(
        realtimeReady: ChatPusherService.instance.realtimeAvailable,
      );
    } catch (_) {
      // ignore — non-fatal
    }
    // Polling fallback — Pusher Cloud bisa gagal connect (network/quota/
    // config) dan fail-nya silent. Tanpa fallback, pesan masuk & ceklist
    // read TIDAK PERNAH update sampai chat dibuka ulang. Pusher tetap
    // jalur utama (instan); polling jaring pengaman (interval dari
    // PollingConfig — admin atur via Filament).
    _pollTimer = Timer.periodic(
      PollingConfig.interval,
      (_) => _pollHistory(),
    );
    // Mark-read incoming messages — fail silent (chat tetap jalan tanpa
    // ceklist). Backend juga broadcast `chat.read` ke channel sehingga sisi
    // lawan (pelanggan) langsung dapat update ceklist biru. Listener
    // `chat.read` di mitra dipasang juga untuk self-sync (mis. open chat di
    // device lain).
    _markReadOnOpen();
  }

  Timer? _pollTimer;
  bool _pollBusy = false;

  /// Refetch riwayat + merge diam-diam. Server = source of truth untuk
  /// pesan confirmed (id>0, termasuk readAt utk ceklist); pesan lokal
  /// optimistic (id==0, pending/failed) dipertahankan di ekor list.
  Future<void> _pollHistory() async {
    if (!PollingConfig.chatEnabled) return;
    if (_pollBusy || state.loadingInitial || state.sending) return;
    _pollBusy = true;
    try {
      final page =
          await _ref.read(chatRepositoryProvider).loadHistory(orderId);
      if (!mounted) return;
      _mergeServerMessages(page.messages);
    } catch (_) {
      // silent — poll berikutnya coba lagi.
    } finally {
      _pollBusy = false;
    }
  }

  void _mergeServerMessages(List<ChatMessage> server) {
    final local = state.messages;
    final localIds = local.where((m) => m.id > 0).map((m) => m.id).toSet();
    final pendingLocal =
        local.where((m) => m.id == 0).toList(growable: false);

    // Pesan BARU dari lawan (pelanggan) yang belum ada di state?
    final hasNewFromLawan = server.any(
      (m) =>
          m.id > 0 &&
          !localIds.contains(m.id) &&
          m.sender != ChatSender.mitra,
    );

    // Deteksi perubahan murah: jumlah pesan confirmed beda, pesan baru,
    // atau readAt berubah (ceklist abu → biru).
    var changed =
        hasNewFromLawan || server.length != localIds.length;
    if (!changed) {
      final serverById = {for (final m in server) m.id: m};
      for (final m in local) {
        if (m.id <= 0) continue;
        final s = serverById[m.id];
        if (s == null || (s.readAt != null) != (m.readAt != null)) {
          changed = true;
          break;
        }
      }
    }
    if (!changed) return;

    state = state.copyWith(messages: [...server, ...pendingLocal]);

    if (hasNewFromLawan) {
      _playNotif();
      _markReadOnOpen();
    }
  }

  Future<void> _markReadOnOpen() async {
    try {
      final ids = await _ref
          .read(chatRepositoryProvider)
          .markRead(orderId);
      if (ids.isEmpty) return;
      // Optimistic self-update — backend belum tentu broadcast ke channel
      // mitra sendiri (sumber pembaca = mitra), jadi apply lokal.
      _applyReadIds(ids);
    } catch (_) {
      // ignore — ceklist tetap abu/null, tidak fatal.
    }
  }

  void _onBroadcast(ChatRealtimeEvent event) {
    switch (event) {
      case ChatMessageSentEvent(:final payload):
        _onMessageSent(payload);
      case ChatReadReceiptEvent(:final ids):
        _applyReadIds(ids);
    }
  }

  void _onMessageSent(Map<String, dynamic> payload) {
    ChatMessage incoming;
    try {
      incoming = ChatMessage.fromJson(payload);
    } catch (_) {
      return;
    }
    if (incoming.id == 0) return;
    // Dedup berlapis biar pesan TIDAK pernah dobel (akar bug bubble
    // berulang):
    //  1. id match → pesan sudah ada (echo broadcast / re-broadcast) →
    //     replace in-place, TANPA append.
    //  2. tempId match → optimistic kita sendiri yang masih pending (id 0)
    //     belum ke-replace oleh response POST → ganti jadi versi server.
    //  3. baru → append.
    // `isNew` dipakai gate mark-read di bawah: kalau pesan ternyata dobel
    // (sudah ada), JANGAN trigger markRead lagi — itu yang bikin loop
    // (markRead → broadcast → diterima → markRead → ...).
    final list = [...state.messages];
    final idIdx = list.indexWhere((m) => m.id == incoming.id);
    final bool isNew;
    if (idIdx >= 0) {
      list[idIdx] = incoming;
      isNew = false;
    } else {
      final tmpIdx = list.indexWhere(
        (m) => m.tempId != null && m.id == 0 && m.message == incoming.message,
      );
      if (tmpIdx >= 0) {
        list[tmpIdx] = incoming;
        isNew = false;
      } else {
        list.add(incoming);
        isNew = true;
      }
    }
    state = state.copyWith(messages: list);

    // Auto-mark-read HANYA kalau pesan BARU + DARI LAWAN (pelanggan) saat
    // chat aktif. Tanpa ini, ceklist sisi pelanggan stuck 1 (abu) sampai
    // mitra tutup+buka chat.
    //
    // Gate `isNew` KRUSIAL: tanpa ini, echo/re-broadcast pesan lawan yang
    // sama memicu markRead berulang → broadcast chat.read → ... → loop.
    // Skip juga pesan SENDIRI (echo broadcast dari POST kita).
    if (isNew && incoming.sender != ChatSender.mitra) {
      _playNotif();
      _markReadOnOpen();
    }
  }

  /// Set `readAt = now()` untuk semua pesan dgn id ∈ ids. Pesan yang sudah
  /// punya readAt non-null di-skip (idempotent). Identity pakai id, bukan
  /// tempId — read-receipt cuma berlaku untuk pesan yang sudah confirmed di
  /// server.
  void _applyReadIds(List<int> ids) {
    if (ids.isEmpty) return;
    final idSet = ids.toSet();
    final now = DateTime.now();
    var mutated = false;
    final list = <ChatMessage>[];
    for (final m in state.messages) {
      if (idSet.contains(m.id) && m.readAt == null) {
        list.add(m.copyWith(readAt: now));
        mutated = true;
      } else {
        list.add(m);
      }
    }
    if (mutated) {
      state = state.copyWith(messages: list);
    }
  }

  Future<void> send(String text) async {
    final body = text.trim();
    if (body.isEmpty || state.sending) return;
    final tempId =
        'tmp-${++_tempCounter}-${DateTime.now().microsecondsSinceEpoch}';
    final optimistic = ChatMessage(
      id: 0,
      orderId: orderId,
      sender: ChatSender.mitra,
      senderId: 0,
      message: body,
      createdAt: DateTime.now(),
      status: ChatMessageStatus.pending,
      tempId: tempId,
    );
    state = state.copyWith(
      messages: [...state.messages, optimistic],
      sending: true,
      clearError: true,
    );
    try {
      final sent = await _ref
          .read(chatRepositoryProvider)
          .sendMessage(orderId, body);
      // Replace optimistic (tempId match) dgn server response. Kalau
      // broadcast udah arrive duluan dgn id sama, sent.id == incoming.id
      // — replace berdasarkan tempId akan idempoten.
      final list = [...state.messages];
      final idx = list.indexWhere((m) => m.tempId == tempId);
      if (idx >= 0) {
        list[idx] = sent.copyWith(status: ChatMessageStatus.sent);
      } else if (!list.any((m) => m.id == sent.id)) {
        list.add(sent);
      }
      state = state.copyWith(messages: list, sending: false);
    } on ApiException catch (e) {
      _markFailed(tempId);
      state = state.copyWith(sending: false, error: e.message);
    } catch (e) {
      _markFailed(tempId);
      state = state.copyWith(sending: false, error: _friendlyError(e));
    }
  }

  void _markFailed(String tempId) {
    final list = [...state.messages];
    final idx = list.indexWhere((m) => m.tempId == tempId);
    if (idx >= 0) {
      list[idx] = list[idx].copyWith(status: ChatMessageStatus.failed);
      state = state.copyWith(messages: list);
    }
  }

  /// Re-send pesan yang status=failed.
  Future<void> retry(String tempId) async {
    final msg = state.messages.firstWhere(
      (m) => m.tempId == tempId,
      orElse: () => const ChatMessage(
        id: -1, orderId: 0, sender: ChatSender.unknown,
        senderId: 0, message: '',
      ),
    );
    if (msg.id == -1) return;
    // Hapus yang failed, send ulang (akan bikin tempId baru).
    final list = state.messages.where((m) => m.tempId != tempId).toList();
    state = state.copyWith(messages: list, clearError: true);
    await send(msg.message);
  }

  void clearError() {
    if (state.error != null) {
      state = state.copyWith(clearError: true);
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _rtSub?.cancel();
    ChatPusherService.instance.unsubscribeChat(orderId);
    super.dispose();
  }
}

/// Family per orderId. autoDispose supaya pas user keluar chat → unsubscribe
/// channel + free resource. Buka ulang chat untuk order sama → state baru
/// (refetch history dari HTTP — broadcast event yang ke-skip selama gak
/// listen tetap kena via reconciliation HTTP).
final chatNotifierProvider = StateNotifierProvider.autoDispose
    .family<ChatNotifier, ChatState, int>((ref, orderId) {
  return ChatNotifier(ref, orderId);
});
