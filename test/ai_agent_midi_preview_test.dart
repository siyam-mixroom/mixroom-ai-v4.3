import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai_agent/ai_agent_midi_preview.dart';

void main() {
  test(
    'preview grant is scoped, expires, and fails on replaced bytes',
    () async {
      final root = await Directory.systemTemp.createTemp('refinement-preview-');
      final wav = await File('${root.path}/fixture.wav')
          .writeAsBytes([1, 2, 3]);
      final sha = sha256.convert([1, 2, 3]).toString();
      final store = AiMidiPreviewStore(
        lifetime: const Duration(milliseconds: 100),
      );
      addTearDown(() async {
        store.close();
        await root.delete(recursive: true);
      });
      final owned = (await store.retain(
        wav,
        root,
        run: 'run1',
        scope: 'project1',
        source: 'source',
        fingerprint: 'candidate',
        sha: sha,
      ))!;
      expect(store.resolve(owned.ref, run: 'run2', scope: 'project1'), isNull);
      expect(store.resolve(owned.ref, run: 'run1', scope: 'project2'), isNull);
      expect(
        store.resolve(owned.ref, run: 'run1', scope: 'project1'),
        same(owned),
      );
      expect(owned.approved, isFalse);
      final reopened = AiMidiPreviewStore();
      expect(reopened.resolve(owned.ref, run: 'run1', scope: 'project1'), isNull);
      reopened.close();
      expect(await owned.matchesArtifact(), isTrue);
      await owned.wave.writeAsBytes([1, 2, 4]);
      expect(await owned.matchesArtifact(), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(store.resolve(owned.ref, run: 'run1', scope: 'project1'), isNull);
    },
  );
}
