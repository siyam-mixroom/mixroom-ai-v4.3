import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/daw_pet_controller.dart';

class _Speech implements DawPetSpeech {
  @override
  bool supported = true;
  final texts = <String>[];
  final pending = <Completer<bool>>[];
  int stops = 0;

  @override
  Future<bool> speak(String text, String language) {
    texts.add(text);
    final completion = Completer<bool>();
    pending.add(completion);
    return completion.future;
  }

  @override
  Future<void> stop() async => stops++;
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  test(
    'delivered replies speak once; a new request ignores old speech',
    () async {
      final speech = _Speech();
      final pet = DawPetController(speech: speech);
      addTearDown(pet.dispose);
      pet.configure(enabled: true, readRepliesAloud: true);
      pet.begin(1, 'Mix the drums');
      expect(pet.phase, DawPetPhase.thinking);
      pet.working(1);
      expect(pet.phase, DawPetPhase.working);
      pet.complete(1, text: '**Drums** are ready.', language: 'en');
      pet.end(1);
      await _flush();
      expect(pet.phase, DawPetPhase.done);
      expect(pet.speaking, isTrue);
      expect(speech.texts, ['Drums are ready.']);

      pet.begin(2, 'Add bass');
      speech.pending.first.complete(true);
      await _flush();
      expect(pet.phase, DawPetPhase.thinking);
      expect(pet.speaking, isFalse);
      pet.complete(1, text: 'Stale reply', language: 'en');
      expect(pet.reply, isEmpty);
      pet.cancel(2);
      pet.complete(2, text: 'Late reply', language: 'en');
      pet.end(2);
      expect(pet.phase, DawPetPhase.stopped);
      expect(speech.texts, hasLength(1));
    },
  );

  test('failed execution and unfinished flows never become successful', () {
    final pet = DawPetController(speech: _Speech());
    addTearDown(pet.dispose);
    pet.begin(1, 'Change tempo');
    pet.fail(1);
    pet.dismiss();
    pet.complete(1, text: 'Could not apply.', language: 'en');
    expect(pet.phase, DawPetPhase.failed);
    pet.begin(2, 'Try again');
    pet.end(2);
    expect(pet.phase, DawPetPhase.failed);
    pet.begin(4, 'Disconnected request');
    pet.fail(4);
    pet.cancel(4);
    expect(pet.phase, DawPetPhase.failed);
    pet.begin(3, 'Which track?');
    pet.complete(3, text: 'Choose a track.', language: 'en', needsInput: true);
    expect(pet.phase, DawPetPhase.needsInput);
  });

  test(
    'speech is opt-in, can be replayed and stops when the pet is hidden',
    () async {
      final speech = _Speech();
      final pet = DawPetController(speech: speech);
      addTearDown(pet.dispose);
      pet.begin(1, 'Hello');
      pet.complete(1, text: 'Hello back!', language: 'en');
      await _flush();
      expect(speech.texts, isEmpty);
      final read = pet.readReply();
      await _flush();
      expect(pet.speaking, isTrue);
      pet.configure(enabled: false, readRepliesAloud: false);
      expect(pet.speaking, isFalse);
      speech.pending.single.complete(false);
      await read;
      expect(pet.speechUnavailable, isFalse);
      expect(speech.stops, greaterThan(0));
    },
  );

  test('recording, background and unsupported hosts suppress speech', () async {
    var recording = true;
    final speech = _Speech();
    final pet = DawPetController(
      speech: speech,
      speechAllowed: () => !recording,
    );
    addTearDown(pet.dispose);
    pet.configure(enabled: true, readRepliesAloud: true);
    pet.begin(1, 'Hello');
    pet.complete(1, text: 'Reply', language: 'en');
    await _flush();
    expect(speech.texts, isEmpty);
    recording = false;
    pet.setSpeechSuppressed(true);
    await pet.readReply();
    expect(speech.texts, isEmpty);
    pet.setSpeechSuppressed(false);
    speech.supported = false;
    await pet.readReply();
    expect(speech.texts, isEmpty);
    expect(pet.phase, DawPetPhase.done);
  });

  test(
    'unavailable voice and disposal cannot corrupt a delivered reply',
    () async {
      final speech = _Speech();
      final pet = DawPetController(speech: speech);
      pet.configure(enabled: true, readRepliesAloud: true);
      pet.begin(1, 'Hello');
      pet.complete(1, text: 'Reply', language: 'en');
      await _flush();
      speech.pending.single.complete(false);
      await _flush();
      expect(pet.phase, DawPetPhase.done);
      expect(pet.speechUnavailable, isTrue);
      final replay = pet.readReply();
      await _flush();
      pet.dispose();
      speech.pending.last.complete(true);
      await replay;
    },
  );

  test('project settings round-trip without replaying old messages', () {
    final pet = DawPetController(speech: _Speech());
    addTearDown(pet.dispose);
    pet.restoreSettings(null);
    expect(pet.enabled, isTrue);
    expect(pet.readRepliesAloud, isFalse);
    pet.configure(enabled: false, readRepliesAloud: true);
    final saved = pet.settings;
    pet.restoreSettings(saved);
    expect(pet.enabled, isFalse);
    expect(pet.readRepliesAloud, isTrue);
    expect(pet.phase, DawPetPhase.idle);
    pet.restoreSettings({'enabled': true, 'readRepliesAloud': 'true'});
    expect(pet.readRepliesAloud, isFalse);
  });

  test('speech keeps prose and removes code and link destinations', () {
    expect(
      dawPetSpeechText(
        '# Done\n**Volume** is set. [Open](https://example.com)\n'
        '```json\n{"gain": 1}\n```\n`Bass` is ready.',
      ),
      'Done Volume is set. Open Bass is ready.',
    );
  });
}
