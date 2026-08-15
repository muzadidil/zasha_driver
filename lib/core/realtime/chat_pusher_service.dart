import 'dart:async';
import 'dart:convert';

import 'package:dart_pusher_channels/dart_pusher_channels.dart';
import 'package:flutter/foundation.dart';

import '../api/endpoints.dart';
import '../config/app_config.dart';
import 'zasha_auth_delegate.dart';

/// Singleton service untuk subscribe channel CHAT — koneksi WebSocket
/// KEDUA, terpisah dari PusherService (Reverb).
///
/// **Backend:** Pusher Cloud (host `ws-{cluster}.pusher.com`). Sengaja
/// dipisah dari Reverb supaya:
/// - Failure isolation: Reverb down ≠ chat down (dan sebaliknya).
/// - Auth signature: backend pakai broadcaster `pusher` config untuk chat
///   (PUSHER_APP_SECRET) vs `reverb` config untuk order (REVERB_APP_SECRET).
///   Endpoint auth juga terpisah (`/chat/broadcasting/auth`).
///
/// Channel: `private-chat.order.{id}` — `id` = integer order PK.
/// Event: `chat.message.sent` (single event per channel).
///
/// **Toleransi error:** kalau key belum di-config (compile-time) atau
/// init gagal (auth/connect), `subscribeChat` return stream kosong yang
/// langsung close. Caller fall back ke HTTP-only (history GET + send POST)
/// dan chat tetap fungsional cuma tanpa real-time.
class ChatPusherService {
  ChatPusherService._();
  static final ChatPusherService instance = ChatPusherService._();

  PusherChannelsClient? _client;
  StreamSubscription<PusherChannelsClientLifeCycleState>? _lifecycleSub;
  StreamSubscription<void>? _reconnectSub;

  Completer<bool>? _initCompleter;
  bool _initSucceeded = false;
  bool _isConnected = false;

  final Map<int, _ChatChannelEntry> _channels = {};

  // Event names yang di-bind dari channel `private-chat.order.{id}`.
  // Backend broadcast dua event di channel ini:
  //   - `chat.message.sent` → pesan baru (payload full ChatMessage shape)
  //   - `chat.read`         → batch mark-read (payload {order_id, ids, reader_type})
  static const String _evMessageSent = 'chat.message.sent';
  static const String _evRead = 'chat.read';

  bool get isConnected => _isConnected;
  bool get realtimeAvailable => _initSucceeded && _isConnected;

  /// Public init handle. Idempotent.
  Future<bool> init() => _ensureInit();

  Future<bool> _ensureInit() async {
    if (_initCompleter != null) return _initCompleter!.future;
    final completer = Completer<bool>();
    _initCompleter = completer;

    if (!AppConfig.chatPusherConfigured) {
      if (kDebugMode) {
        debugPrint(
          '[ChatPusherService] PUSHER_CHAT_KEY belum di-set. Skip init '
          '(chat tetap jalan via HTTP, tidak real-time).',
        );
      }
      completer.complete(false);
      return false;
    }

    try {
      final options = PusherChannelsOptions.fromHost(
        scheme: AppConfig.chatPusherScheme,
        host: AppConfig.chatPusherHost,
        port: AppConfig.chatPusherPort,
        key: AppConfig.chatPusherKey,
      );

      final client = PusherChannelsClient.websocket(
        options: options,
        connectionErrorHandler: (exception, trace, refresh) {
          if (kDebugMode) {
            debugPrint('[ChatPusherService] connection error: $exception');
          }
          // SDK auto-reconnects; jangan force refresh.
        },
      );
      _client = client;

      _lifecycleSub = client.lifecycleStream.listen(_onLifecycleState);

      _reconnectSub = client.onConnectionEstablished.listen((_) {
        for (final entry in _channels.values) {
          try {
            entry.channel.subscribeIfNotUnsubscribed();
          } catch (e) {
            if (kDebugMode) {
              debugPrint(
                  '[ChatPusherService] re-subscribe failed: $e');
            }
          }
        }
      });

      await client.connect();
      _initSucceeded = true;
      completer.complete(true);
      return true;
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('[ChatPusherService] init gagal: $e\n$st');
      }
      await _lifecycleSub?.cancel();
      _lifecycleSub = null;
      await _reconnectSub?.cancel();
      _reconnectSub = null;
      _client = null;
      _initCompleter = null;
      completer.complete(false);
      return false;
    }
  }

  /// Subscribe ke `private-chat.order.{orderId}`. Return broadcast stream
  /// `ChatRealtimeEvent` (sealed) — caller pattern-match untuk pisahkan
  /// pesan baru vs batch read-receipt.
  ///
  /// Caller WAJIB `.cancel()` subscription-nya di dispose + panggil
  /// `unsubscribeChat(orderId)` untuk decrement ref count.
  Future<Stream<ChatRealtimeEvent>> subscribeChat(int orderId) async {
    final ok = await _ensureInit();
    if (!ok || _client == null) {
      return const Stream<ChatRealtimeEvent>.empty();
    }

    final channelName = _channelName(orderId);
    var entry = _channels[orderId];
    if (entry != null) {
      entry.refCount++;
      return entry.controller.stream;
    }

    final controller = StreamController<ChatRealtimeEvent>.broadcast();
    final eventSubs = <StreamSubscription<ChannelReadEvent>>[];

    try {
      final ch = _client!.privateChannel(
        channelName,
        authorizationDelegate: const ZashaPrivateAuthDelegate(
          endpointPath: Endpoints.chatBroadcastingAuth,
          label: 'ChatPusherService',
        ),
      );

      eventSubs.add(
        ch.bind(_evMessageSent).listen((e) {
          final payload = _payload(e);
          if (!controller.isClosed) {
            controller.add(ChatMessageSentEvent(payload: payload));
          }
        }),
      );
      eventSubs.add(
        ch.bind(_evRead).listen((e) {
          final payload = _payload(e);
          if (controller.isClosed) return;
          try {
            final orderIdRaw = (payload['order_id'] as num?)?.toInt() ?? 0;
            final idsRaw = payload['ids'] as List? ?? const [];
            final ids = idsRaw
                .map((v) => (v as num).toInt())
                .toList(growable: false);
            final readerType = (payload['reader_type'] ?? '') as String;
            controller.add(ChatReadReceiptEvent(
              orderId: orderIdRaw,
              ids: ids,
              readerType: readerType,
            ));
          } catch (err) {
            if (kDebugMode) {
              debugPrint(
                  '[ChatPusherService] parse $_evRead gagal: $err');
            }
          }
        }),
      );

      entry = _ChatChannelEntry(
        controller: controller,
        channel: ch,
        eventSubs: eventSubs,
        refCount: 1,
      );
      _channels[orderId] = entry;

      ch.subscribe();
      return entry.controller.stream;
    } catch (e) {
      if (kDebugMode) {
        debugPrint(
            '[ChatPusherService] subscribe $channelName gagal: $e');
      }
      for (final s in eventSubs) {
        await s.cancel();
      }
      await controller.close();
      _channels.remove(orderId);
      return const Stream<ChatRealtimeEvent>.empty();
    }
  }

  /// Decrement ref count untuk orderId. Saat 0 → cancel + unsubscribe + close.
  Future<void> unsubscribeChat(int orderId) async {
    final entry = _channels[orderId];
    if (entry == null) return;
    entry.refCount--;
    if (entry.refCount <= 0) {
      for (final s in entry.eventSubs) {
        await s.cancel();
      }
      try {
        entry.channel.unsubscribe();
      } catch (_) {}
      await entry.controller.close();
      _channels.remove(orderId);
    }
  }

  /// Full shutdown — biasanya tidak dipanggil (singleton hidup selama app).
  Future<void> dispose() async {
    for (final entry in _channels.values) {
      for (final s in entry.eventSubs) {
        await s.cancel();
      }
      try {
        entry.channel.unsubscribe();
      } catch (_) {}
      await entry.controller.close();
    }
    _channels.clear();

    await _lifecycleSub?.cancel();
    _lifecycleSub = null;
    await _reconnectSub?.cancel();
    _reconnectSub = null;

    try {
      await _client?.disconnect();
    } catch (_) {}
    _client = null;
    _isConnected = false;
    _initSucceeded = false;
    _initCompleter = null;
  }

  String _channelName(int orderId) => 'private-chat.order.$orderId';

  void _onLifecycleState(PusherChannelsClientLifeCycleState state) {
    _isConnected =
        state == PusherChannelsClientLifeCycleState.establishedConnection;
    if (kDebugMode) {
      debugPrint(
          '[ChatPusherService] lifecycle: $state (connected=$_isConnected)');
    }
  }

  Map<String, dynamic> _payload(ChannelReadEvent e) {
    final m = e.tryGetDataAsMap();
    if (m != null) return m;
    final raw = e.data;
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return const {};
  }
}

class _ChatChannelEntry {
  final StreamController<ChatRealtimeEvent> controller;
  final PrivateChannel channel;
  final List<StreamSubscription<ChannelReadEvent>> eventSubs;
  int refCount;

  _ChatChannelEntry({
    required this.controller,
    required this.channel,
    required this.eventSubs,
    required this.refCount,
  });
}

// ════════════════════════════════════════════════════════════════════════
// EVENT TYPES — sealed hierarchy untuk discriminated stream.
// ════════════════════════════════════════════════════════════════════════

sealed class ChatRealtimeEvent {
  const ChatRealtimeEvent();
}

/// Pesan baru di channel. `payload` = raw map dari Pusher; caller (notifier)
/// pakai `ChatMessage.fromJson(payload)` untuk parse.
class ChatMessageSentEvent extends ChatRealtimeEvent {
  final Map<String, dynamic> payload;
  const ChatMessageSentEvent({required this.payload});
}

/// Batch read-receipt — lawan (atau mitra dari device lain) baru open chat
/// & mark pesan unread. `ids` = ID pesan yang baru di-set read_at di server.
/// `readerType` = 'pelanggan' | 'mitra' (sumber pembaca).
class ChatReadReceiptEvent extends ChatRealtimeEvent {
  final int orderId;
  final List<int> ids;
  final String readerType;
  const ChatReadReceiptEvent({
    required this.orderId,
    required this.ids,
    required this.readerType,
  });
}
