import 'dart:convert';
import 'dart:typed_data';

/// Carries the existing V4 JSON frames in bounded API Gateway messages.
class AiAgentApiGatewayTransport {
  static const _partBytes = 16 * 1024;
  static const _maxParts = 64;
  static const _maxEnvelope = 24 * 1024;
  static const _maxSequence = 0x7fffffff;

  var _outbound = 0;
  var _inbound = 0;
  final _pending = <int, _V4TransportMessage>{};
  final _gapClock = Stopwatch();
  final _clientClock = Stopwatch()..start();
  bool get hasGap => _pending.isNotEmpty;
  bool get gapExpired => _gapClock.elapsed >= const Duration(seconds: 8);

  Iterable<String> encode(String message) sync* {
    final bytes = utf8.encode(message);
    if (bytes.isEmpty ||
        bytes.length > _maxParts * _partBytes ||
        _outbound > _maxSequence) {
      throw const FormatException('V4 transport message exceeds its limit.');
    }
    final sequence = _outbound++;
    final count = (bytes.length + _partBytes - 1) ~/ _partBytes;
    for (var part = 0; part < count; part++) {
      final offset = part * _partBytes;
      final stop = (offset + _partBytes).clamp(0, bytes.length);
      yield jsonEncode({
        'type': 'v4.transport',
        'v': 1,
        'seq': sequence,
        'part': part,
        'count': count,
        'data': base64Encode(bytes.sublist(offset, stop)),
      });
    }
  }

  List<String> receive(String raw) {
    if (raw.length > _maxEnvelope || gapExpired) {
      throw const FormatException('V4 transport exceeded its receive window.');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic> ||
        decoded['type'] != 'v4.transport' ||
        decoded['v'] != 1) {
      throw const FormatException('Invalid V4 transport envelope.');
    }
    final seq = decoded['seq'];
    final index = decoded['part'];
    final count = decoded['count'];
    final encoded = decoded['data'];
    final sent = decoded['sent_ms'];
    if (seq is! int ||
        seq < 0 ||
        seq > _maxSequence ||
        count is! int ||
        count < 1 ||
        count > _maxParts ||
        index is! int ||
        index < 0 ||
        index >= count ||
        encoded is! String ||
        (sent != null && (sent is! int || sent < 0))) {
      throw const FormatException('Invalid V4 transport fields.');
    }
    if (seq < _inbound) return const [];
    if (seq >= _inbound + 4) {
      throw const FormatException('V4 transport exceeded its receive window.');
    }
    final data = base64Decode(encoded);
    if (data.isEmpty ||
        data.length > _partBytes ||
        (index < count - 1 && data.length != _partBytes)) {
      throw const FormatException('Invalid V4 transport part.');
    }
    final pending = _pending.putIfAbsent(
      seq,
      () => _V4TransportMessage(count, sent as int?),
    );
    final prior = pending.encoded[index];
    if (pending.count != count ||
        pending.sent != sent ||
        (prior != null && prior != encoded)) {
      throw const FormatException('Conflicting V4 transport parts.');
    }
    pending.encoded[index] = encoded;
    pending.parts[index] = data;
    final complete = <String>[];
    while (true) {
      final current = _pending[_inbound];
      if (current == null || current.parts.length != current.count) break;
      final buffer = BytesBuilder(copy: false);
      for (var i = 0; i < current.count; i++) {
        buffer.add(current.parts[i]!);
      }
      final message = utf8.decode(buffer.takeBytes());
      final frame = jsonDecode(message);
      if (frame is Map<String, dynamic> &&
          frame['type'] == 'command.exec_batch') {
        final ttl = frame['delivery_ttl_ms'];
        final sentAt = current.sent;
        if (ttl is! int || sentAt == null) {
          throw const FormatException('Missing V4 mutation deadline.');
        }
        // The client timer starts before hello is sent. The bridge timer
        // starts after hello arrives, which makes this elapsed bound conservative.
        final transit = (_clientClock.elapsedMilliseconds - sentAt).clamp(
          0,
          0x7fffffff,
        );
        frame['delivery_ttl_ms'] = (ttl - transit).clamp(0, ttl < 0 ? 0 : ttl);
        complete.add(jsonEncode(frame));
      } else {
        complete.add(message);
      }
      _pending.remove(_inbound++);
    }
    if (_pending.isEmpty) {
      _gapClock.stop();
      _gapClock.reset();
    } else if (!_gapClock.isRunning) {
      _gapClock.start();
    }
    return complete;
  }
}

class _V4TransportMessage {
  _V4TransportMessage(this.count, this.sent);
  final int count;
  final int? sent;
  final encoded = <int, String>{};
  final parts = <int, Uint8List>{};
}
