import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' hide ZLibEncoder;
import 'package:path/path.dart' as p;

// Runs in the bundle worker. Keep both media and compressed output on disk:
// archive's normal ZIP encoder buffers even a streamed entry during deflate.
String writeProjectBundleArchive(Map<String, String> paths) {
  final stagingPath = paths['staging']!;
  final output = File(paths['output']!);
  final scratch = output.parent.createTempSync('.mixroom-zip-');
  OutputFileStream? zipOutput;
  try {
    final pending = File(p.join(scratch.path, 'bundle.zip'));
    zipOutput = OutputFileStream(pending.path);
    final encoder = ZipEncoder()..startEncode(zipOutput);
    final compressed = File(p.join(scratch.path, 'entry.deflate'));

    void addFile(String name, File source) {
      // Already-compressed audio needs only a streamed ZIP copy. Preserve
      // main's CPU savings without buffering media or ZIP output in memory.
      if ({'.flac', '.mp3', '.m4a', '.aac', '.ogg'}
          .contains(p.extension(source.path).toLowerCase())) {
        final input = InputFileStream(source.path);
        try {
          encoder.add(
            ArchiveFile.stream(name, input)..compression = CompressionType.none,
            autoClose: false,
          );
        } finally {
          input.closeSync();
        }
        return;
      }
      final input = source.openSync();
      try {
        final deflated = OutputFileStream(compressed.path);
        var crc = 0;
        var size = 0;
        try {
          // Match ZipEncoder's default best-speed raw deflate, without its
          // OutputMemoryStream or its whole-file chunk-collection sink.
          final compressor = ZLibEncoder(
            level: 1,
            raw: true,
          ).startChunkedConversion(_ArchiveOutputSink(deflated));
          final buffer = Uint8List(64 * 1024);
          while (true) {
            final count = input.readIntoSync(buffer);
            if (count == 0) break;
            final chunk = Uint8List.sublistView(buffer, 0, count);
            crc = getCrc32(chunk, crc);
            size += count;
            compressor.add(chunk);
          }
          compressor.close();
        } finally {
          deflated.closeSync();
        }
        final content = _DeflatedFileContent(InputFileStream(compressed.path));
        try {
          encoder.add(
            ArchiveFile.file(name, size, content)
              ..crc32 = crc
              ..compression = CompressionType.deflate,
            autoClose: false,
          );
        } finally {
          content.closeSync();
        }
      } finally {
        input.closeSync();
      }
    }

    addFile('project.json', File(p.join(stagingPath, 'project.json')));
    var metadata = File(p.join(stagingPath, 'meta.json'));
    final comments = File(p.join(stagingPath, 'comments.json'));
    if (comments.existsSync()) {
      // Older readers reject unknown root entries. Preserve the existing
      // comments-in-metadata representation and leave music JSON untouched.
      final meta =
          jsonDecode(metadata.readAsStringSync()) as Map<String, dynamic>;
      meta['projectComments'] = jsonDecode(comments.readAsStringSync());
      metadata = File(p.join(scratch.path, 'meta.json'))
        ..writeAsStringSync(jsonEncode(meta));
    }
    addFile('meta.json', metadata);

    final audio = Directory(p.join(stagingPath, 'audio'));
    if (audio.existsSync()) {
      for (final file in audio.listSync(recursive: true, followLinks: false)) {
        if (file is! File) continue;
        addFile(
          p.relative(file.path, from: stagingPath).replaceAll('\\', '/'),
          file,
        );
      }
    }
    final compatibility = Directory(
      p.join(stagingPath, paths['compatibility']!),
    );
    if (compatibility.existsSync()) {
      for (final file in compatibility.listSync(
        recursive: true,
        followLinks: false,
      )) {
        if (file is! File) continue;
        addFile(
          p.relative(file.path, from: stagingPath).replaceAll('\\', '/'),
          file,
        );
      }
    }
    encoder.endEncode();
    zipOutput.closeSync();
    if (pending.lengthSync() <= 0) {
      throw StateError('Export resulted in empty file');
    }
    // Preserve the previous writer's flush:true durability before publishing.
    final handle = pending.openSync(mode: FileMode.append);
    try {
      handle.flushSync();
    } finally {
      handle.closeSync();
    }
    pending.renameSync(output.path);
    return output.path;
  } finally {
    try {
      zipOutput?.closeSync();
    } finally {
      scratch.deleteSync(recursive: true);
    }
  }
}

class _ArchiveOutputSink implements Sink<List<int>> {
  _ArchiveOutputSink(this.output);
  final OutputFileStream output;

  @override
  void add(List<int> data) => output.writeBytes(data);
  @override
  void close() => output.flush();
}

// Tell ZipEncoder to copy already-deflated disk content without recompressing.
class _DeflatedFileContent extends FileContentStream {
  _DeflatedFileContent(super.stream);
  @override
  bool get isCompressed => true;
}
