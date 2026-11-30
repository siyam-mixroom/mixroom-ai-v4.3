import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai_agent/ai_agent_midi_render_state.dart';

void main() {
  test(
    'canonical capture ignores map insertion order and retains audio values',
    () {
      final state = {
        'clip': {'gain': 1.0, 'fade': .1},
        'window': [0.0, 4.0],
      };
      expect(
        aiRenderFingerprint(state),
        aiRenderFingerprint({
          'window': [0.0, 4.0],
          'clip': {'fade': .1, 'gain': 1.0},
        }),
      );
      expect(
        aiRenderFingerprint(state),
        isNot(
          aiRenderFingerprint({
            ...state,
            'clip': {'gain': 2.0, 'fade': .1},
          }),
        ),
      );
    },
  );

  test('same-length replacement with preserved modification time changes the identity', () async {
    final root = await Directory.systemTemp.createTemp('midi-render-assets');
    addTearDown(() => root.delete(recursive: true));
    final asset = File('${root.path}/test.wav');
    await asset.writeAsBytes([1, 2, 3, 4]);
    final mtime = await asset.lastModified();
    final original = await aiRenderAssetVersions([asset.path, asset.path]);
    await asset.writeAsBytes([4, 3, 2, 1], flush: true);
    await asset.setLastModified(mtime);
    expect(await aiRenderAssetVersions([asset.path]), isNot(original));
  });
}
