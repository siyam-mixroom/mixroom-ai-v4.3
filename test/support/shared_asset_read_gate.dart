import 'dart:async';
import 'dart:io';

// Hold one real fingerprint stream at EOF. Bytes and all other I/O stay real.
final class SharedAssetReadGate extends IOOverrides {
  SharedAssetReadGate(this.asset) : directory = asset.parent.path;
  final File asset;
  final String directory;
  final entered = Completer<void>();
  final released = Completer<void>();
  bool selected = false;
  void release() {
    if (!released.isCompleted) released.complete();
  }

  @override
  Directory createDirectory(String path) {
    final real = super.createDirectory(path);
    return path == directory ? _AssetDirectory(real, this) : real;
  }
}

class _AssetDirectory implements Directory {
  _AssetDirectory(this.real, this.gate);
  final Directory real;
  final SharedAssetReadGate gate;
  @override
  String get path => real.path;
  @override
  Future<bool> exists() => real.exists();
  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) async* {
    await for (final entry in real.list(
      recursive: recursive,
      followLinks: followLinks,
    )) {
      yield entry is File && entry.path == gate.asset.path
          ? _AssetFile(entry, gate)
          : entry;
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AssetFile implements File {
  _AssetFile(this.real, this.gate);
  final File real;
  final SharedAssetReadGate gate;
  @override
  String get path => real.path;
  @override
  Stream<List<int>> openRead([int? start, int? end]) async* {
    yield* real.openRead(start, end);
    if (!gate.selected) {
      gate.selected = true;
      gate.entered.complete();
      await gate.released.future;
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
