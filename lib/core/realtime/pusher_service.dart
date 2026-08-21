import 'package:zasha_core/zasha_core.dart';
import 'dart:async';
import 'dart:convert';
import 'package:dart_pusher_channels/dart_pusher_channels.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Singleton service realtime mitra via **dart_pusher_channels**.
///
/// Konek ke **Pusher Cloud** (key 7272dab4c500f8bc1cfa, cluster ap1).
/// Nama channel & event identik dengan sebelumnya — tidak ada perubahan
/// di backend atau subscriber. Sebelumnya: Reverb self-hosted ws.zasha.online.
///
/// Lifecycle (PUBLIC API — dipakai PusherController, JANGAN diubah):
///  - [connect] — init + connect socket (idempotent, sekali per session)
///  - [subscribeMitraNotif] — sub `private-zasha.{id}.notifications`
///  - [unsubscribe] — un-sub channel saat ini
///  - [disconnect] — close socket (logout / dispose)
///
/// Failure-safe: kalau apa pun error (offline, auth fail, server down) → log
/// debug doang. App tetap jalan. JANGAN throw —
/// caller (PusherController) expect ini quiet-fail.
class PusherService {
  PusherService._();
  static final PusherService instance = PusherService._();

  // ── Config (Pusher Cloud) ───────────────────────────────────────────────
  static const String _appKey = '7272dab4c500f8bc1cfa';
  static const String _host = 'ws-ap1.pusher.com';
  static const int _port = 443;
  static const String _scheme = 'wss';

  PusherChannelsClient? _client;
  StreamSubscription<void>? _reconnectSub;
  StreamSubscription<PusherChannelsClientLifeCycleState>? _lifecycleSub; // 🔍 DIAG
  Completer<bool>? _initCompleter;

  String? _subscribedChannel;
  PrivateChannel? _channel;
  StreamSubscription<ChannelReadEvent>? _eventSub;
  void Function(String orderUuid)? _onOrderSepakat;
  void Function(String orderUuid, int? hargaSepakat)? _onOngkirSepakat;
  void Function(String orderUuid)? _onTawaranDitolak;
  void Function(String orderUuid)? _onOrderKadaluarsa;
  void Function(String orderUuid)? _onOngkirDitolak;
  void Function(String orderUuid)? _onOrderDibatalkanNotif;
  VoidCallback? _onJastipOrderBaru;

  // Map channelName → (channel, subs) untuk semua channel kategori board.
  // Setiap channel punya 3 subs: OrderBaru, OrderDibatalkan, HargaDinaikkan.
  // Dikelola oleh [subscribeKategoriBoard] / [unsubscribeKategoriChannels].
  final Map<
      String,
      ({
        PrivateChannel channel,
        List<StreamSubscription<ChannelReadEvent>> subs,
      })> _kategoriChannels = {};

  /// Init + connect. Idempotent — aman dipanggil berkali-kali.
  Future<void> connect() async {
    await _ensureInit();
  }

  /// Init client sekali. Idempotent: call concurrent dapet Future yang sama.
  /// Saat gagal (catch), reset completer supaya subscribe berikutnya bisa
  /// coba init ulang (failure transient: cold-start race / server blip).
  Future<bool> _ensureInit() async {
    if (_initCompleter != null) return _initCompleter!.future;
    final completer = Completer<bool>();
    _initCompleter = completer;

    try {
      final options = PusherChannelsOptions.fromHost(
        scheme: _scheme,
        host: _host,
        port: _port,
        key: _appKey,
      );

      final client = PusherChannelsClient.websocket(
        options: options,
        connectionErrorHandler: (exception, trace, refresh) {
          // SDK auto-reconnect saat socket drop (exponential backoff internal).
          // JANGAN panggil refresh() di sini — bisa loop kalau backend 5xx.
          debugPrint('Pusher connection error: $exception');
        },
      );
      _client = client;

      // 🔍 DIAG: log setiap perubahan state koneksi Reverb.
      _lifecycleSub = client.lifecycleStream.listen((state) {
        debugPrint('[REVERB] 🔌 lifecycle → $state');
        if (state == PusherChannelsClientLifeCycleState.establishedConnection) {
          debugPrint('[REVERB] 🟢 REVERB connected (ws.$_host:$_port)');
        } else if (state ==
            PusherChannelsClientLifeCycleState.disconnected) {
          debugPrint('[REVERB] 🔴 REVERB disconnected');
        } else if (state ==
            PusherChannelsClientLifeCycleState.reconnecting) {
          debugPrint('[REVERB] 🟡 REVERB reconnecting…');
        }
      });

      // Auto re-subscribe semua channel cache saat socket re-established
      // (subscribeIfNotUnsubscribed → re-auth POST + pusher:subscribe lagi).
      // IMPORTANT: re-subscribe SERIALLY dengan jeda untuk hindari rate-limit
      // dari /broadcasting/auth request yang burst bersamaan.
      _reconnectSub = client.onConnectionEstablished.listen((_) {
        _resubscribeAllSerially();
      });

      await client.connect();
      completer.complete(true);
      return true;
    } catch (e) {
      // SILENT — board tetap tertutup polling fallback 30 detik di
      // papan_screen.dart (case-27). _initCompleter di-null-kan di bawah
      // supaya connect() berikutnya bisa mencoba ulang dari nol.
      debugPrint('Pusher init failed: $e');
      await _reconnectSub?.cancel();
      _reconnectSub = null;
      _client = null;
      _initCompleter = null; // allow retry
      completer.complete(false);
      return false;
    }
  }

  /// Subscribe ke channel notifikasi mitra. Auto-unsub channel lama kalau
  /// mitraId beda (mis. logout-login akun lain).
  ///
  /// [onOrderSepakat] dipanggil dengan UUID order saat event 'OrderSepakat'
  /// masuk. [onTawaranDitolak] saat pelanggan tolak tawaran mitra.
  /// [onOrderKadaluarsa] saat order timeout sebelum ada yang ambil.
  /// Caller bertanggung jawab invalidate provider yang relevan.
  Future<void> subscribeMitraNotif({
    required int mitraId,
    required void Function(String orderUuid) onOrderSepakat,
    void Function(String orderUuid, int? hargaSepakat)? onOngkirSepakat,
    void Function(String orderUuid)? onTawaranDitolak,
    void Function(String orderUuid)? onOrderKadaluarsa,
    void Function(String orderUuid)? onOngkirDitolak,
    void Function(String orderUuid)? onOrderDibatalkan,
    VoidCallback? onJastipOrderBaru,
  }) async {
    final channel = 'private-zasha.$mitraId.notifications';
    _onOrderSepakat         = onOrderSepakat;
    _onOngkirSepakat        = onOngkirSepakat;
    _onTawaranDitolak       = onTawaranDitolak;
    _onOrderKadaluarsa      = onOrderKadaluarsa;
    _onOngkirDitolak        = onOngkirDitolak;
    _onOrderDibatalkanNotif = onOrderDibatalkan;
    _onJastipOrderBaru      = onJastipOrderBaru;
    if (_subscribedChannel == channel && _channel != null) return;

    // Un-sub channel lama dulu (mitra ganti)
    await unsubscribe();

    final ok = await _ensureInit();
    if (!ok || _client == null) {
      debugPrint('Pusher belum siap, skip subscribe $channel (polling fallback).');
      return;
    }

    debugPrint('[REVERB] 🟡 SUBSCRIBE attempt: $channel'); // 🔍 DIAG
    try {
      final ch = _client!.privateChannel(
        channel,
        authorizationDelegate: _MitraPrivateAuthDelegate(),
      );
      // Bind SEBELUM subscribe — siap kalau frame pertama datang langsung
      // setelah pusher:subscription_succeeded.
      _eventSub = ch.bind('OrderSepakat').listen(_onSepakatEvent);
      // Jastip: pelanggan terima tawaran ongkir → backend broadcast
      // 'OngkirSepakat' (event TERPISAH dari OrderSepakat). Sebelumnya
      // tidak pernah di-bind → mitra tidak dapat update realtime.
      ch.bind('OngkirSepakat').listen(_onOngkirSepakatEvent);
      ch.bind('TawaranDitolak').listen(_onTawaranDitolakEvent);
      ch.bind('OrderKadaluarsa').listen(_onOrderKadaluarsaEvent);
      ch.bind('OngkirDitolak').listen(_onOngkirDitolakEvent);
      // Order yang sudah sepakat dengan mitra ini, dibatalkan PELANGGAN.
      // Channel notif mitra — beda dari OrderDibatalkan di channel
      // kategori.{id} (board, semua mitra). Nutup gap polling tracking/
      // detail/aktif (channel order.{uuid} di-guard pelanggan-only,
      // mitra tidak bisa subscribe itu).
      ch.bind('OrderDibatalkan').listen(_onOrderDibatalkanNotifEvent);
      ch.bind('JastipOrderBaru').listen(_onJastipOrderBaruEvent);

      // 🔍 DIAG: subscription berhasil/gagal
      ch.bind(Channel.subscriptionSucceededEventName).listen((_) {
        debugPrint('[REVERB] 🟢 SUBSCRIBED OK: $channel');
      });
      ch.bind(Channel.subscriptionErrorEventName).listen((event) {
        final data = event.tryGetDataAsMap();
        debugPrint('[REVERB] 🔴 SUBSCRIBE ERROR: $channel → data=$data');
      });

      ch.subscribe();
      _channel = ch;
      _subscribedChannel = channel;
      debugPrint('[REVERB] ch.subscribe() called for $channel'); // 🔍 DIAG
    } catch (e) {
      debugPrint('[REVERB] 🔴 subscribe threw: $channel → $e'); // 🔍 DIAG
    }
  }

  /// Handler event 'OrderSepakat'. Laravel `broadcastAs()` return nama pendek
  /// 'OrderSepakat' → `bind('OrderSepakat')` sudah filter. Parse payload aman.
  void _onSepakatEvent(ChannelReadEvent event) {
    try {
      final data = _payload(event);
      debugPrint('[REVERB] 📩 EVENT MASUK: OrderSepakat data=$data'); // 🔍 DIAG
      final uuid = data['order_uuid'] as String?;
      if (uuid == null || uuid.isEmpty) return;

      // NOTE: payload mungkin punya field `pin` — SENGAJA DIABAIKAN. Mitra
      // wajib ketik PIN manual (security: PIN dari mulut pelanggan, bukan
      // dari broadcast).
      _onOrderSepakat?.call(uuid);
    } catch (e) {
      debugPrint('Pusher routeEvent failed: $e');
    }
  }

  /// Handler event 'OngkirSepakat' (jastip) — pelanggan menerima tawaran
  /// ongkir mitra toko. Payload: order_uuid + harga_sepakat (lihat
  /// OngkirSepakat::broadcastWith backend) — harga_sepakat WAJIB diteruskan
  /// supaya card "Harga sepakat" di app mitra update instan tanpa nunggu
  /// polling fallback.
  void _onOngkirSepakatEvent(ChannelReadEvent event) {
    try {
      final data = _payload(event);
      debugPrint('[REVERB] 📩 EVENT MASUK: OngkirSepakat data=$data'); // 🔍 DIAG
      final uuid = data['order_uuid'] as String?;
      if (uuid == null || uuid.isEmpty) return;
      final hargaSepakat = (data['harga_sepakat'] as num?)?.toInt();
      _onOngkirSepakat?.call(uuid, hargaSepakat);
    } catch (e) {
      debugPrint('Pusher OngkirSepakat parse failed: $e');
    }
  }

  void _onTawaranDitolakEvent(ChannelReadEvent event) {
    try {
      final data = _payload(event);
      debugPrint('[REVERB] 📩 EVENT MASUK: TawaranDitolak data=$data'); // 🔍 DIAG
      final uuid = data['order_uuid'] as String?;
      if (uuid == null || uuid.isEmpty) return;
      _onTawaranDitolak?.call(uuid);
    } catch (e) {
      debugPrint('Pusher TawaranDitolak parse failed: $e');
    }
  }

  void _onOrderKadaluarsaEvent(ChannelReadEvent event) {
    try {
      final data = _payload(event);
      debugPrint('[REVERB] 📩 EVENT MASUK: OrderKadaluarsa data=$data'); // 🔍 DIAG
      final uuid = data['order_uuid'] as String?;
      if (uuid == null || uuid.isEmpty) return;
      _onOrderKadaluarsa?.call(uuid);
    } catch (e) {
      debugPrint('Pusher OrderKadaluarsa parse failed: $e');
    }
  }

  void _onOngkirDitolakEvent(ChannelReadEvent event) {
    try {
      final data = _payload(event);
      debugPrint('[REVERB] 📩 EVENT MASUK: OngkirDitolak data=$data');
      final uuid = data['order_uuid'] as String?;
      if (uuid == null || uuid.isEmpty) return;
      _onOngkirDitolak?.call(uuid);
    } catch (e) {
      debugPrint('Pusher OngkirDitolak parse failed: $e');
    }
  }

  void _onOrderDibatalkanNotifEvent(ChannelReadEvent event) {
    try {
      final data = _payload(event);
      debugPrint('[REVERB] 📩 EVENT MASUK: OrderDibatalkan (notif mitra) data=$data');
      final uuid = data['order_uuid'] as String?;
      if (uuid == null || uuid.isEmpty) return;
      _onOrderDibatalkanNotif?.call(uuid);
    } catch (e) {
      debugPrint('Pusher OrderDibatalkan (notif mitra) parse failed: $e');
    }
  }

  void _onJastipOrderBaruEvent(ChannelReadEvent event) {
    try {
      debugPrint('[REVERB] 📩 EVENT MASUK: JastipOrderBaru');
      _onJastipOrderBaru?.call();
    } catch (e) {
      debugPrint('Pusher JastipOrderBaru parse failed: $e');
    }
  }

  /// Ambil payload Map dari ChannelReadEvent. `tryGetDataAsMap()` parse JSON
  /// string → Map. Fallback manual jsonDecode untuk corner case.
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

  /// Un-sub channel saat ini (tanpa disconnect socket).
  Future<void> unsubscribe() async {
    await _eventSub?.cancel();
    _eventSub = null;
    final ch = _channel;
    if (ch != null) {
      try {
        ch.unsubscribe();
      } catch (_) {}
    }
    _channel = null;
    _subscribedChannel = null;
  }

  /// Subscribe ke `private-kategori.{id}` untuk setiap id di [kategoriIds].
  /// Empat event di-bind per channel:
  ///  - 'OrderBaru'       → [onNewOrder] (no payload)
  ///  - 'OrderDibatalkan' → [onOrderDibatalkan](uuid) — hapus kartu board
  ///  - 'OrderDiambil'    → [onOrderDiambil](uuid) — tandai kartu "diambil
  ///     mitra lain" in-place (TIDAK dihapus, beda dari OrderDibatalkan)
  ///  - 'HargaDinaikkan'  → [onHargaDinaikkan](uuid, harga) — update harga kartu
  ///
  /// Idempotent: un-sub channel lama dulu sebelum subscribe baru.
  /// Auth: [_MitraPrivateAuthDelegate] (Bearer sanctum_zasha).
  Future<void> subscribeKategoriBoard({
    required List<int> kategoriIds,
    required void Function() onNewOrder,
    required void Function(String uuid) onOrderDibatalkan,
    required void Function(String uuid) onOrderDiambil,
    required void Function(String uuid, int hargaAjuan) onHargaDinaikkan,
  }) async {
    await unsubscribeKategoriChannels();

    final ok = await _ensureInit();
    if (!ok || _client == null) {
      debugPrint('Pusher belum siap, skip subscribeKategoriBoard.');
      return;
    }

    for (final id in kategoriIds) {
      final channelName = 'private-kategori.$id';
      try {
        final ch = _client!.privateChannel(
          channelName,
          authorizationDelegate: _MitraPrivateAuthDelegate(),
        );
        // Bind SEBELUM subscribe — siap kalau frame pertama datang langsung
        // setelah pusher:subscription_succeeded.
        final sub1 = ch.bind('OrderBaru').listen((_) => onNewOrder());

        final sub2 = ch.bind('OrderDibatalkan').listen((event) {
          try {
            final data = _payload(event);
            final uuid = data['order_uuid'] as String?;
            if (uuid != null && uuid.isNotEmpty) onOrderDibatalkan(uuid);
          } catch (e) {
            debugPrint('Pusher OrderDibatalkan parse failed: $e');
          }
        });

        final sub4 = ch.bind('OrderDiambil').listen((event) {
          try {
            final data = _payload(event);
            final uuid = data['order_uuid'] as String?;
            if (uuid != null && uuid.isNotEmpty) onOrderDiambil(uuid);
          } catch (e) {
            debugPrint('Pusher OrderDiambil parse failed: $e');
          }
        });

        final sub3 = ch.bind('HargaDinaikkan').listen((event) {
          try {
            final data = _payload(event);
            final uuid = data['order_uuid'] as String?;
            final harga = (data['harga_ajuan'] as num?)?.toInt();
            if (uuid != null && uuid.isNotEmpty && harga != null) {
              onHargaDinaikkan(uuid, harga);
            }
          } catch (e) {
            debugPrint('Pusher HargaDinaikkan parse failed: $e');
          }
        });

        _kategoriChannels[channelName] = (
          channel: ch,
          subs: [sub1, sub2, sub3, sub4],
        );
        ch.subscribe();
        debugPrint('Pusher subscribed: $channelName');
      } catch (e) {
        debugPrint('Pusher subscribe $channelName failed: $e');
      }
    }
  }

  /// Un-sub semua channel kategori board. Dipanggil sebelum re-subscribe
  /// (kategori bisa berubah) dan dari [disconnect].
  Future<void> unsubscribeKategoriChannels() async {
    for (final entry in _kategoriChannels.entries) {
      for (final sub in entry.value.subs) {
        await sub.cancel();
      }
      try {
        entry.value.channel.unsubscribe();
      } catch (_) {}
    }
    _kategoriChannels.clear();
  }

  /// Un-sub + disconnect socket. Dipanggil saat logout / app dispose. Reset
  /// init state supaya [connect] berikutnya bikin client baru (reconnect
  /// bersih setelah logout-login).
  Future<void> disconnect() async {
    await unsubscribe();
    await unsubscribeKategoriChannels();
    await _reconnectSub?.cancel();
    _reconnectSub = null;
    await _lifecycleSub?.cancel(); // 🔍 DIAG
    _lifecycleSub = null;
    try {
      await _client?.disconnect();
    } catch (_) {}
    _client = null;
    _initCompleter = null;
  }

  /// Re-subscribe semua cached channel SERIALLY saat socket reconnect.
  /// Iterasi channel dengan jeda 200ms antar channel + delay tambahan 400ms
  /// tiap kelipatan 5 channel (batch boundary) untuk hindari rate-limit dari
  /// /broadcasting/auth request yang burst bersamaan. Per-channel error tetap
  /// di-handle tanpa block iterasi berikutnya.
  Future<void> _resubscribeAllSerially() async {
    // Re-subscribe notif channel dulu
    final ch = _channel;
    if (ch != null) {
      try {
        ch.subscribeIfNotUnsubscribed();
      } catch (e) {
        debugPrint('Pusher re-subscribe notif failed: $e');
      }
    }

    // Re-subscribe kategori channels dengan serial + delay
    var channelIndex = 0;
    for (final entry in _kategoriChannels.entries) {
      try {
        entry.value.channel.subscribeIfNotUnsubscribed();
      } catch (e) {
        debugPrint('Pusher re-subscribe ${entry.key} failed: $e');
      }

      channelIndex++;
      // Jeda 200ms antar channel
      await Future.delayed(const Duration(milliseconds: 200));

      // Jeda tambahan 400ms tiap kelipatan 5 (batch boundary)
      if (channelIndex % 5 == 0) {
        await Future.delayed(const Duration(milliseconds: 400));
      }
    }
  }
}

/// Authorizer private channel Reverb. POST ke `/broadcasting/auth` (Bearer
/// token mitra auto-inject via ApiClient interceptor / FlutterSecureStorage),
/// body form-encoded `{socket_id, channel_name}` — shape Pusher auth canonical,
/// SAMA PERSIS dengan implementasi lama. Backend `Broadcast::auth()` balikin
/// `{"auth":"key:signature"}` → dibungkus jadi PrivateChannelAuthorizationData.
class _MitraPrivateAuthDelegate
    implements
        EndpointAuthorizableChannelAuthorizationDelegate<
            PrivateChannelAuthorizationData> {
  /// Endpoint auth — SAMA dengan service lama. ApiClient.baseUrl sudah `/api`,
  /// jadi full path = `/api/broadcasting/auth` (match route backend).
  static const String _authPath = '/broadcasting/auth';

  @override
  EndpointAuthFailedCallback? get onAuthFailed => (exception, trace) {
        debugPrint('Pusher private-channel auth failed: $exception');
      };

  @override
  Future<PrivateChannelAuthorizationData> authorizationData(
    String socketId,
    String channelName,
  ) async {
    debugPrint('[REVERB] 🔑 AUTH REQUEST: channel=$channelName socketId=$socketId'); // 🔍 DIAG
    // Factory Dio (Bearer interceptor built-in via FlutterSecureStorage.read).
    final dio = ApiClient.createDio();

    // 🔍 DIAG: dump header + body SEBELUM request — pastikan token kebawa
    // Interceptor onRequest jalan async, jadi baca token sekarang buat log.
    final diagToken = await const FlutterSecureStorage().read(key: 'auth_token');
    final diagAuthHeader = diagToken != null ? 'Bearer ${diagToken.substring(0, diagToken.length.clamp(0, 16))}…' : '⚠️ NULL/KOSONG';
    debugPrint('[REVERB] 🔍 Dio baseUrl      : ${dio.options.baseUrl}');
    debugPrint('[REVERB] 🔍 full URL         : ${dio.options.baseUrl}$_authPath');
    debugPrint('[REVERB] 🔍 Authorization    : $diagAuthHeader');
    debugPrint('[REVERB] 🔍 Accept           : ${dio.options.headers['Accept']}');
    debugPrint('[REVERB] 🔍 X-Requested-With : ${dio.options.headers['X-Requested-With']}');
    debugPrint('[REVERB] 🔍 body             : socket_id=$socketId  channel_name=$channelName');
    debugPrint('[REVERB] 🔍 contentType      : ${Headers.formUrlEncodedContentType}');
    debugPrint('[REVERB] 🔍 Dio interceptors : ${dio.interceptors.length} (bukan 0 = ada token interceptor)');

    try {
      final res = await dio.post(
        _authPath,
        data: {
          'socket_id': socketId,
          'channel_name': channelName,
        },
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      debugPrint('[REVERB] 🔑 AUTH RESPONSE ${res.statusCode}: ${res.data}'); // 🔍 DIAG

      final body = res.data;
      Map<String, dynamic>? decoded;
      if (body is Map) {
        decoded = Map<String, dynamic>.from(body);
      } else if (body is String) {
        try {
          final parsed = jsonDecode(body);
          if (parsed is Map) decoded = Map<String, dynamic>.from(parsed);
        } catch (_) {}
      }

      final auth = decoded?['auth'];
      if (auth is! String || auth.isEmpty) {
        debugPrint('[REVERB] 🔴 AUTH INVALID: decoded=$decoded'); // 🔍 DIAG
        throw StateError('Invalid auth response shape for $channelName');
      }
      debugPrint('[REVERB] 🟢 AUTH OK: ${auth.substring(0, auth.length.clamp(0, 24))}…'); // 🔍 DIAG
      return PrivateChannelAuthorizationData(authKey: auth);
    } catch (e) {
      // 🔍 DIAG: breakdown jenis error supaya jelas timeout vs redirect vs 4xx
      if (e is DioException) {
        debugPrint('[REVERB] 🔴 AUTH DioException type : ${e.type}');
        debugPrint('[REVERB] 🔴 AUTH DioException msg  : ${e.message}');
        debugPrint('[REVERB] 🔴 AUTH response status   : ${e.response?.statusCode}');
        debugPrint('[REVERB] 🔴 AUTH response headers  : ${e.response?.headers.map}');
        final bodySnippet = e.response?.data?.toString();
        debugPrint('[REVERB] 🔴 AUTH response body     : ${bodySnippet?.substring(0, bodySnippet.length.clamp(0, 200))}');
      } else {
        debugPrint('[REVERB] 🔴 AUTH EXCEPTION (${e.runtimeType}): $e');
      }
      rethrow;
    }
  }
}
