import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/android_media_access_request.dart';

void main() {
  test('concurrent callers share a request and can retry after denial', () async {
    final access = AndroidMediaAccessRequest();
    final prompt = Completer<bool>();
    var calls = 0;
    Future<bool> request() {
      calls++;
      return prompt.future;
    }

    final first = access.run(request);
    final second = access.run(request);
    expect(calls, 1);
    prompt.complete(false);
    expect(await Future.wait([first, second]), [false, false]);
    expect(await access.run(() async => true), isTrue);
  });

  test('a failed request clears the pending request', () async {
    final access = AndroidMediaAccessRequest();
    final prompt = Completer<bool>();
    final first = access.run(() => prompt.future);
    final second = access.run(() => prompt.future);
    final firstError = expectLater(first, throwsStateError);
    final secondError = expectLater(second, throwsStateError);
    prompt.completeError(StateError('permission request failed'));
    await Future.wait([firstError, secondError]);
    expect(await access.run(() async => true), isTrue);
  });
}
