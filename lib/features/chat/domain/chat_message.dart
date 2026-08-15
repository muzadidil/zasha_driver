/// Status pengiriman pesan (client-side state).
/// - `sent`: server sudah konfirmasi (history GET atau response POST sukses).
/// - `pending`: optimistic insert, POST sedang jalan.
/// - `failed`: POST gagal — UI tampil retry button.
enum ChatMessageStatus { sent, pending, failed }

/// Pengirim. Sumber: backend kirim `sender_type` = 'pelanggan' | 'mitra'.
enum ChatSender { pelanggan, mitra, unknown }

ChatSender _parseSender(dynamic raw) {
  if (raw == 'pelanggan') return ChatSender.pelanggan;
  if (raw == 'mitra') return ChatSender.mitra;
  return ChatSender.unknown;
}

/// Model pesan chat per-order.
///
/// Sumber data:
/// 1. GET /v1/chat/{order}/history → list lengkap (status='sent').
/// 2. POST /v1/chat/{order}/send → response {data: {...}} (status='sent').
/// 3. Broadcast `chat.message.sent` di channel `private-chat.order.{id}`
///    → payload sama dgn POST response PLUS `sender_nama`.
///
/// CATATAN APP MITRA: "saya" = mitra. Bubble alignment di UI pakai
/// `sender == ChatSender.mitra` untuk sisi kanan (kebalikan app pelanggan).
/// Backend set `sender_type='mitra'` otomatis dari guard sanctum_zasha saat
/// mitra kirim — model ini cuma parse apa adanya.
class ChatMessage {
  final int id;
  final int orderId;
  final ChatSender sender;
  final int senderId;
  final String? senderNama;
  final String message;
  final DateTime? readAt;
  final DateTime? createdAt;
  final ChatMessageStatus status;

  /// Client-only local key untuk dedup optimistic-vs-broadcast race. Pas
  /// kirim pesan, set tempId; pas broadcast/response arrive dgn id valid,
  /// replace berdasarkan tempId match.
  final String? tempId;

  const ChatMessage({
    required this.id,
    required this.orderId,
    required this.sender,
    required this.senderId,
    this.senderNama,
    required this.message,
    this.readAt,
    this.createdAt,
    this.status = ChatMessageStatus.sent,
    this.tempId,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      id: (json['id'] as num?)?.toInt() ?? 0,
      orderId: (json['order_id'] as num?)?.toInt() ?? 0,
      sender: _parseSender(json['sender_type']),
      senderId: (json['sender_id'] as num?)?.toInt() ?? 0,
      senderNama: json['sender_nama'] as String?,
      message: (json['message'] ?? '') as String,
      readAt: _parseDate(json['read_at']),
      createdAt: _parseDate(json['created_at']),
      status: ChatMessageStatus.sent,
    );
  }

  ChatMessage copyWith({
    int? id,
    String? senderNama,
    DateTime? readAt,
    ChatMessageStatus? status,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      orderId: orderId,
      sender: sender,
      senderId: senderId,
      senderNama: senderNama ?? this.senderNama,
      message: message,
      readAt: readAt ?? this.readAt,
      createdAt: createdAt,
      status: status ?? this.status,
      tempId: tempId,
    );
  }

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    return DateTime.tryParse(v.toString());
  }
}
