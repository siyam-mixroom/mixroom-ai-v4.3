import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
// Platform fake exercises the plugin boundary without depending on native Wi-Fi.
// ignore: depend_on_referenced_packages
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai/ai_chat_connection.dart';

class _Connectivity extends ConnectivityPlatform {
  final events = StreamController<List<ConnectivityResult>>.broadcast(
    sync: true,
  );
  List<ConnectivityResult> routes = [ConnectivityResult.wifi];
  Completer<List<ConnectivityResult>>? check;
  bool fail = false;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async {
    if (fail) throw StateError('unavailable');
    return check?.future ?? routes;
  }

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => events.stream;
}

void main() {
  late ConnectivityPlatform previous;
  late _Connectivity platform;
  late AiChatConnection connection;
  setUp(() {
    previous = ConnectivityPlatform.instance;
    platform = _Connectivity();
    ConnectivityPlatform.instance = platform;
    connection = AiChatConnection(connectivity: Connectivity());
    addTearDown(connection.dispose);
  });
  tearDown(() async {
    await platform.events.close();
    ConnectivityPlatform.instance = previous;
  });

  testWidgets(
    'offline is debounced, restored notice expires, and mixed routes remain usable',
    (tester) async {
      connection.start();
      await tester.pump();
      expect(connection.offline, isFalse);
      platform.events.add([ConnectivityResult.none]);
      await tester.pump(const Duration(milliseconds: 350));
      expect(connection.offline, isTrue);
      platform.events.add([ConnectivityResult.none, ConnectivityResult.mobile]);
      expect(connection.offline, isFalse);
      expect(connection.restored, isTrue);
      await tester.pump(const Duration(seconds: 4));
      expect(connection.restored, isFalse);
    },
  );

  testWidgets('a transient Apple none event does not cancel a request', (
    tester,
  ) async {
    connection.start();
    await tester.pump();
    platform.events.add([ConnectivityResult.none]);
    await tester.pump(const Duration(milliseconds: 100));
    platform.events.add([ConnectivityResult.wifi]);
    await tester.pump(const Duration(seconds: 1));
    expect(connection.offline, isFalse);
    expect(connection.restored, isFalse);
  });

  testWidgets(
    'late checks do not overwrite stream changes; unknown is not offline',
    (tester) async {
      platform.check = Completer();
      connection.start();
      platform.events.add([ConnectivityResult.none]);
      await tester.pump(const Duration(milliseconds: 350));
      platform.check!.complete([ConnectivityResult.wifi]);
      await tester.pump();
      expect(connection.offline, isTrue);
      platform.fail = true;
      await connection.refresh();
      expect(connection.offline, isTrue);
    },
  );

  testWidgets('resume refresh detects changes even without platform events', (
    tester,
  ) async {
    connection.start();
    await tester.pump();
    platform.routes = [ConnectivityResult.none];
    await connection.refresh();
    await tester.pump(const Duration(milliseconds: 350));
    expect(connection.offline, isTrue);
    platform.routes = [ConnectivityResult.ethernet];
    await connection.refresh();
    expect(connection.restored, isTrue);
    await tester.pump(const Duration(seconds: 4));
  });

  test(
    'classifies transport uncertainty separately from proven service responses',
    () {
      expect(
        aiChatRequestFailure('v3_planner_transport_error'),
        AiChatRequestFailure.connection,
      );
      expect(
        aiChatRequestFailure('v3_planner_timeout'),
        AiChatRequestFailure.timeout,
      );
      expect(
        aiChatRequestFailure(
          'v3_planner_response_invalid_json',
          httpStatus: 503,
        ),
        AiChatRequestFailure.service,
      );
      expect(
        aiChatRequestFailure('v3_planner_http_error', httpStatus: 504),
        AiChatRequestFailure.timeout,
      );
      expect(
        aiChatRequestFailure('v3_planner_http_error', httpStatus: 401),
        isNull,
      );
      expect(aiChatRequestFailure('v3_planner_contract_invalid'), isNull);
      expect(
        aiChatRequestFailure('v3_planner_plan_invalid', httpStatus: 502),
        isNull,
      );
      expect(aiChatRequestFailure('request_failed', httpStatus: 429), isNull);
      expect(
        aiChatRequestFailure('request_failed', httpStatus: 503),
        AiChatRequestFailure.service,
      );
    },
  );
}
