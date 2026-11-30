import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/screens/audio_editor.dart';

class _ImportStep extends EditorUndoAction {
  _ImportStep(this.name, this.arrangement);

  final String name;
  final List<String> arrangement;
  bool fail = false;

  @override
  String get description => name;

  @override
  Future<void> redo() async {
    if (fail) throw StateError('Simulated native admission failure');
    arrangement.add(name);
  }

  @override
  Future<void> undo() async {
    expect(arrangement.removeLast(), name);
  }
}

void main() {
  test('failed initial capture reverses completed import steps', () async {
    final arrangement = ['Existing audio'];
    final undo = EditorUndoManager();
    await expectLater(
      undo.captureActions(() async {
        await undo.execute(_ImportStep('Imported row', arrangement));
        await undo.execute(_ImportStep('Imported clip', arrangement));
        await undo.execute(_ImportStep('Second row', arrangement)..fail = true);
      }),
      throwsStateError,
    );
    expect(arrangement, ['Existing audio']);
    expect(undo.canUndo, false);
  });

  test(
    'failed import redo rolls back partial changes and can be retried',
    () async {
      final arrangement = ['Existing MIDI'];
      final undo = EditorUndoManager();
      final row = _ImportStep('Imported row', arrangement);
      final clip = _ImportStep('Imported clip', arrangement);
      final captured = await undo.captureActions(() async {
        await undo.execute(row);
        await undo.execute(clip);
      });
      await undo.addWithoutExecute(
        CompoundUndoAction('Import MIDI file', captured, atomicRedo: true),
      );

      expect(arrangement, ['Existing MIDI', 'Imported row', 'Imported clip']);
      await undo.undo();
      expect(arrangement, ['Existing MIDI']);

      clip.fail = true;
      await expectLater(undo.redo(), throwsStateError);
      expect(arrangement, ['Existing MIDI']);
      expect(undo.canRedo, true);
      expect(undo.canUndo, false);

      clip.fail = false;
      await undo.redo();
      expect(arrangement, ['Existing MIDI', 'Imported row', 'Imported clip']);
      expect(undo.canUndo, true);
      expect(undo.canRedo, false);
    },
  );
}
