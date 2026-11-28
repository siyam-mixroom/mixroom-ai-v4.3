import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

/// Local delivery journal. A started edit without a receipt has an unknown
/// outcome after a crash. The session can reconcile it without executing again.
class AiAgentJournal {
  AiAgentJournal(Directory supportDirectory)
    : _directory = Directory(
        '${supportDirectory.path}${Platform.pathSeparator}ai-agent',
      );

  final Directory _directory;
  static const _retention = Duration(days: 2);
  static final _operations = <String, Future<void>>{};

  String _key(String value) => sha256.convert(utf8.encode(value)).toString();

  File _file(String name) =>
      File('${_directory.path}${Platform.pathSeparator}$name');

  Future<String> installationId() async {
    await _directory.create(recursive: true);
    final file = _file('installation.json');
    return _serialize(file, () async {
      final lock = await _file('installation.lock').open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.exclusive);
        final existing = await _read(file);
        if (existing?['id'] is String) return existing!['id'] as String;
        final id = const Uuid().v4();
        await _write(file, {'id': id});
        return id;
      } finally {
        await lock.close();
      }
    });
  }

  Future<Map<String, dynamic>?> readTurn(String scope) =>
      _read(_file('turn-${_key(scope)}.json'));

  Future<void> saveTurn(String scope, Map<String, dynamic> value) =>
      _write(_file('turn-${_key(scope)}.json'), value);

  Future<void> clearTurn(String scope) async {
    final file = _file('turn-${_key(scope)}.json');
    if (await file.exists()) await file.delete();
  }

  /// The lock keeps simultaneous editor windows from executing the same edit.
  Future<Map<String, dynamic>?> execute(
    String scope,
    String batchId,
    Future<Map<String, dynamic>> Function() apply,
  ) {
    final name = 'batch-${_key(jsonEncode([scope, batchId]))}';
    final file = _file('$name.json');
    return _serialize(file, () => _executeLocked(name, file, apply));
  }

  // Unix file locks can be shared by handles in the same process. Serialize
  // those handles before taking the OS-level lock.
  Future<T> _serialize<T>(File file, Future<T> Function() work) async {
    final previous = _operations[file.path] ?? Future<void>.value();
    final operation = previous.then((_) => work());
    final finished = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    _operations[file.path] = finished;
    try {
      return await operation;
    } finally {
      if (identical(_operations[file.path], finished)) {
        _operations.remove(file.path);
      }
    }
  }

  Future<Map<String, dynamic>?> _executeLocked(
    String name,
    File file,
    Future<Map<String, dynamic>> Function() apply,
  ) async {
    final lock = await _file('$name.lock').open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.exclusive);
      final previous = await _read(file);
      if (previous != null) {
        final receipt = previous['receipt'];
        return receipt is Map
            ? <String, dynamic>{
                ...Map<String, dynamic>.from(receipt),
                'duplicate': true,
              }
            : null;
      }
      await _write(file, {'started': true});
      final receipt = await apply();
      await _write(file, {'receipt': receipt});
      return receipt;
    } finally {
      await lock.close();
    }
  }

  Future<void> prune() async {
    if (!await _directory.exists()) return;
    final cutoff = DateTime.now().subtract(_retention);
    await for (final entry in _directory.list()) {
      if (entry is! File || !entry.path.endsWith('.json')) continue;
      final name = entry.uri.pathSegments.last;
      if (!name.startsWith('batch-') && !name.startsWith('turn-')) continue;
      if ((await entry.lastModified()).isBefore(cutoff)) {
        await entry.delete();
      }
    }
  }

  Future<Map<String, dynamic>?> _read(File file) async {
    if (!await file.exists()) return null;
    final value = jsonDecode(await file.readAsString());
    return Map<String, dynamic>.from(value as Map);
  }

  Future<void> _write(File file, Map<String, dynamic> data) async {
    final temp = File('${file.path}.${const Uuid().v4()}.tmp');
    await temp.writeAsString(jsonEncode(data), flush: true);
    await temp.rename(file.path);
  }
}
