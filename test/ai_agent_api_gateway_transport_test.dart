import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai_agent/ai_agent_api_gateway_transport.dart';

void main() {
  test('reassembles out-of-order UTF-8 and drops duplicate chunks', () {
    final outbound = AiAgentApiGatewayTransport();
    final inbound = AiAgentApiGatewayTransport();
    final message = jsonEncode({'text': '🎹' * 30000});
    final parts = outbound.encode(message).toList();
    expect(parts.length, greaterThan(1));
    expect(parts.every((part) => utf8.encode(part).length < 32768), isTrue);
    expect(inbound.receive(outbound.encode('{"type":"pong"}').single), isEmpty);
    expect(inbound.receive(parts.last), isEmpty);
    expect(inbound.receive(parts.last), isEmpty);
    for (final part in parts.skip(1).take(parts.length - 2)) {
      expect(inbound.receive(part), isEmpty);
    }
    expect(inbound.receive(parts.first), [message, '{"type":"pong"}']);
    expect(inbound.receive(parts.first), isEmpty);
    expect(inbound.hasGap, isFalse);
  });

  test('blocks mutation frames without a bridge clock stamp', () {
    final transport = AiAgentApiGatewayTransport();
    final raw = transport
        .encode('{"type":"command.exec_batch","delivery_ttl_ms":5000}')
        .single;
    expect(() => transport.receive(raw), throwsFormatException);
  });

  test('clamps expired mutation delivery to zero', () {
    final transport = AiAgentApiGatewayTransport();
    final envelope = jsonDecode(
      transport
          .encode('{"type":"command.exec_batch","delivery_ttl_ms":0}')
          .single,
    ) as Map<String, dynamic>;
    envelope['sent_ms'] = 0;
    final mutation = jsonDecode(
      transport.receive(jsonEncode(envelope)).single,
    ) as Map<String, dynamic>;
    expect(mutation['delivery_ttl_ms'], 0);
  });
}
