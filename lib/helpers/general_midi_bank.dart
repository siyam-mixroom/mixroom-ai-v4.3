import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

enum GeneralMidiBankFormat { sf2, sf3 }

const localMacMidiResourceDirectory = 'MixroomLocalGeneralMidi';

class GeneralMidiBankDescriptor {
  const GeneralMidiBankDescriptor({
    required this.id,
    required this.version,
    required this.sha256Digest,
    required this.size,
    required this.format,
    required this.rendererVersion,
    required this.licenseReference,
    required this.attributionReference,
    this.releaseAsset,
    this.releaseNoticeAsset,
    this.releaseNoticeSha256,
  });

  final String id;
  final String version;
  final String sha256Digest;
  final int size;
  final GeneralMidiBankFormat format;
  final int rendererVersion;
  final String licenseReference;
  final String attributionReference;

  /// A release-reviewed, signed-in-app asset path. Reference banks supply none.
  final String? releaseAsset;
  final String? releaseNoticeAsset;
  final String? releaseNoticeSha256;

  void verifyReleaseNotice(List<int> bytes) {
    if (releaseNoticeAsset == null ||
        releaseNoticeSha256 == null ||
        bytes.isEmpty ||
        bytes.length > 256 * 1024 ||
        sha256.convert(bytes).toString() != releaseNoticeSha256 ||
        utf8.decode(bytes).trim().isEmpty) {
      throw const FormatException('The exact General MIDI notice is required.');
    }
  }

  static const referenceDigest =
      '5b85b6c2c61d10b2b91cddd41efcce7b25cd31c8271d511c73afafbef20b6fa3';
  static const reference = GeneralMidiBankDescriptor(
    id: 'musescore-general',
    version: 'reference-5b85b6c2',
    sha256Digest: referenceDigest,
    size: 39900972,
    format: GeneralMidiBankFormat.sf3,
    rendererVersion: 1,
    licenseReference: 'https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/MuseScore_General_License.md',
    attributionReference:
        'https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/',
  );

  /// The same bank identity in the opt-in macOS test bundle, outside Flutter's
  /// release asset tree. Its notice is the exact upstream download.
  static final localMacReference = GeneralMidiBankDescriptor(
    id: reference.id,
    version: reference.version,
    sha256Digest: reference.sha256Digest,
    size: reference.size,
    format: reference.format,
    rendererVersion: reference.rendererVersion,
    licenseReference: reference.licenseReference,
    attributionReference: reference.attributionReference,
    releaseAsset: 'assets/general_midi/MuseScore_General.sf3',
    releaseNoticeAsset: 'assets/general_midi/MuseScore_General_License.md',
    releaseNoticeSha256:
        '5ad8d737e13c7f01f5b9674872a82a92b4ba253603e8ed14b9db12293550b4b9',
  );

  static const localMacUpstreamNotices = <String, String>{
    'VERSION':
        '1f930dd1f133c1f97a94fe3acb8db34372cf4c01ffdb2b3ff4ca72f9494121e9',
    'MuseScore_General_Readme.md':
        'e4ee85d097cda49a7926ea73e59ea8b7bb90d6ad715f82d20c6bfddf5dcfeb4c',
    'MuseScore_General_Sample_Sources.csv':
        'cbec757614fa47d2ba71a2f1276bf010918261d94987cfb678352e9755e9bdd4',
  };

  // Shipping entries require approval of the exact artifact and its notices.
  static const approvedForRelease = <GeneralMidiBankDescriptor>[];
}

/// Program identities and playable key ranges for the pinned local reference bank.
class ComposerGmPatch {
  const ComposerGmPatch(this.program, this.name, this.category, {
    this.lowKey = 0,
    this.highKey = 127,
    this.drums = false,
  });

  final int program;
  final String name;
  final String category;
  final bool drums;
  final int lowKey;
  final int highKey;
  String get id => 'mixroom.gm.${GeneralMidiBankDescriptor.referenceDigest}.${drums ? "kit" : program}';
  Map<String, dynamic> get spec => {'id': id, 'name': 'GM $name', 'category': category};

  static const palette = [
    ComposerGmPatch(0, 'Acoustic Grand Piano', 'keys', lowKey: 12, highKey: 108),
    ComposerGmPatch(4, 'Electric Piano', 'keys', highKey: 108),
    ComposerGmPatch(8, 'Celesta', 'keys', highKey: 108),
    ComposerGmPatch(9, 'Glockenspiel', 'keys'),
    ComposerGmPatch(11, 'Vibraphone', 'keys', highKey: 108),
    ComposerGmPatch(24, 'Nylon Guitar', 'guitar'),
    ComposerGmPatch(32, 'Acoustic Bass', 'bass'),
    ComposerGmPatch(33, 'Fingered Bass', 'bass', highKey: 84),
    ComposerGmPatch(45, 'Pizzicato Strings', 'strings', highKey: 108),
    ComposerGmPatch(48, 'String Ensemble', 'strings'),
    ComposerGmPatch(89, 'Warm Pad', 'pad'),
    ComposerGmPatch(0, 'Standard Drum Kit', 'drum', lowKey: 35, highKey: 81, drums: true),
  ];

  static ComposerGmPatch? resolve(String id) =>
      palette.where((patch) => patch.id == id).firstOrNull;
}

/// Content-addressed local storage. Native processors retain decoded bank leases.
class GeneralMidiBankStore {
  GeneralMidiBankStore(this.directory);

  final Directory directory;
  final _pending = <String, Future<File>>{};
  final _verified = <String, FileStat>{};
  static final _digest = RegExp(r'^[a-f0-9]{64}$');
  static const _maxBytes = 64 * 1024 * 1024;
  static const _requiredLists = {'INFO', 'sdta', 'pdta'};

  Future<File> obtain(
    GeneralMidiBankDescriptor bank, {
    required Stream<List<int>> Function() openSource,
  }) {
    if (!_digest.hasMatch(bank.sha256Digest) ||
        bank.size < 12 ||
        bank.size > _maxBytes ||
        bank.rendererVersion != 1) {
      throw const FormatException('Unsupported General MIDI bank descriptor.');
    }
    final key = '${bank.sha256Digest}.${bank.format.name}';
    return _pending.putIfAbsent(
      key,
      () => _install(bank, key, openSource).whenComplete(() {
        _pending.remove(key);
      }),
    );
  }

  Future<File> _install(
    GeneralMidiBankDescriptor bank,
    String key,
    Stream<List<int>> Function() openSource,
  ) async {
    await directory.create(recursive: true);
    final destination = File(p.join(directory.path, key));
    final verified = _verified[key];
    if (verified != null && await _isRegularFile(destination)) {
      final current = await destination.stat();
      if (current.size == bank.size &&
          current.size == verified.size &&
          current.modified == verified.modified &&
          current.changed == verified.changed) {
        return destination;
      }
    }
    if (await _verify(destination, bank)) {
      _verified[key] = await destination.stat();
      return destination;
    }
    _verified.remove(key);

    final staging = await directory.createTemp('.bank-');
    try {
      final candidate = File(p.join(staging.path, key));
      var size = 0;
      final output = await candidate.open(mode: FileMode.write);
      try {
        await for (final chunk in openSource()) {
          size += chunk.length;
          if (size > bank.size) {
            throw const FormatException(
              'The General MIDI bank exceeds its expected size.',
            );
          }
          await output.writeFrom(chunk);
        }
        await output.flush();
      } finally {
        await output.close();
      }
      if (!await _verify(candidate, bank)) {
        throw const FormatException(
          'The General MIDI bank failed verification.',
        );
      }
      final installed = await candidate.rename(destination.path);
      _verified[key] = await installed.stat();
      return installed;
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<bool> _isRegularFile(File file) async =>
      await FileSystemEntity.type(file.path, followLinks: false) ==
      FileSystemEntityType.file;

  Future<bool> _verify(File file, GeneralMidiBankDescriptor bank) async {
    if (!await _isRegularFile(file) || await file.length() != bank.size) {
      return false;
    }
    if ((await sha256.bind(file.openRead()).single).toString() !=
        bank.sha256Digest) {
      return false;
    }
    final input = await file.open();
    try {
      final header = await input.read(12);
      if (header.length != 12 ||
          ascii.decode(header.sublist(0, 4), allowInvalid: true) != 'RIFF' ||
          ascii.decode(header.sublist(8), allowInvalid: true) != 'sfbk' ||
          ByteData.sublistView(header).getUint32(4, Endian.little) !=
              bank.size - 8) {
        return false;
      }
      var offset = 12;
      final lists = <String>{};
      while (offset + 8 <= bank.size) {
        await input.setPosition(offset);
        final chunk = await input.read(8);
        if (chunk.length != 8) return false;
        final size = ByteData.sublistView(chunk).getUint32(4, Endian.little);
        final end = offset + 8 + size + (size.isOdd ? 1 : 0);
        if (end > bank.size) return false;
        if (size >= 4 &&
            ascii.decode(chunk.sublist(0, 4), allowInvalid: true) == 'LIST') {
          lists.add(ascii.decode(await input.read(4), allowInvalid: true));
        }
        offset = end;
      }
      return offset == bank.size && lists.containsAll(_requiredLists);
    } finally {
      await input.close();
    }
  }
}
