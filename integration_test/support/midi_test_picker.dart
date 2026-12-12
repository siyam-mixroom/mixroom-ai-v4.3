import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';
import 'package:path/path.dart' as p;

class MidiTestPicker extends FilePicker {
  String? input;
  String? output;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    if (!listEquals(allowedExtensions, midiFileExtensions)) {
      throw StateError('The import picker must use the MIDI extensions.');
    }
    final path = input;
    if (path == null) return null;
    return FilePickerResult([
      PlatformFile(
        name: p.basename(path),
        path: path,
        size: await File(path).length(),
      ),
    ]);
  }

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    if (!listEquals(allowedExtensions, midiFileExtensions)) {
      throw StateError('The export picker must use the MIDI extensions.');
    }
    return output;
  }
}
