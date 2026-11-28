/// The final result of an acknowledged or locally rejected assistant request.
class AiAgentCompletion {
  const AiAgentCompletion({
    required this.deliveryId,
    required this.messageId,
    required this.text,
    required this.createdAt,
    this.errorCode,
  });

  final String deliveryId;
  final String messageId;
  final String text;
  final DateTime createdAt;
  final String? errorCode;

  factory AiAgentCompletion.fromJson(Map<String, dynamic> json) =>
      AiAgentCompletion(
        deliveryId: json['delivery_id'] as String,
        messageId: json['message_id'] as String,
        text: json['text'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          json['created_at_ms'] as int,
          isUtc: true,
        ),
        errorCode: json['error_code'] as String?,
      );

  Map<String, dynamic> toJson() => {
    'delivery_id': deliveryId,
    'message_id': messageId,
    'text': text,
    'created_at_ms': createdAt.millisecondsSinceEpoch,
    if (errorCode != null) 'error_code': errorCode,
  };
}
