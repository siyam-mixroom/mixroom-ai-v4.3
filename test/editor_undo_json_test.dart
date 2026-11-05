import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/screens/audio_editor.dart';

class _Action extends EditorUndoAction {
  _Action(this.value);

  final double value;
  bool applied = false;

  @override
  String get description => 'test action';

  @override
  Map<String, dynamic> toPersistedUndoCommand() => <String, dynamic>{
    'snapshot': <String, dynamic>{'value': value},
  };

  @override
  Future<void> redo() async => applied = true;

  @override
  Future<void> undo() async => applied = false;
}

void main() {
  test('unencodable command retains in-memory undo and stops persisted tail', () async {
    final manager = EditorUndoManager();
    final previous = _Action(1);
    final invalid = _Action(double.negativeInfinity);
    final next = _Action(2);

    await manager.execute(previous);
    await manager.execute(invalid);
    expect(invalid.applied, isTrue);
    expect(manager.undoSnapshotRecords.last.command, isNull);
    expect(manager.persistableUndoRecords, isEmpty);

    await manager.execute(next);
    expect(manager.persistableUndoRecords, hasLength(1));
    await manager.undo();
    await manager.undo();
    expect(invalid.applied, isFalse);
    await manager.redo();
    expect(invalid.applied, isTrue);
  });

  test('adding an already executed unencodable action preserves undo', () async {
    final manager = EditorUndoManager();
    final action = _Action(double.nan);
    await action.redo();
    await manager.addWithoutExecute(action);
    expect(manager.undoSnapshotRecords.single.command, isNull);
    await manager.undo();
    expect(action.applied, isFalse);
  });
}
