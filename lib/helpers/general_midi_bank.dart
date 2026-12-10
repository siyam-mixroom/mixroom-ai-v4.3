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
  String get family => drums ? 'Drum Kits' : families[program ~/ 8];
  Map<String, dynamic> get spec => {
    'id': id, 'name': 'GM $name', 'category': category,
    'pickerCategory': category, 'gmFamily': family,
  };

  static const families = [
    'Piano',
    'Chromatic Percussion',
    'Organ',
    'Guitar',
    'Bass',
    'Strings',
    'Ensemble',
    'Brass',
    'Reed',
    'Pipe',
    'Synth Lead',
    'Synth Pad',
    'Synth Effects',
    'Ethnic',
    'Percussive',
    'Sound Effects',
  ];

  // GM1 program order. Key ranges come from the regions in the pinned SF3.
  static const palette = [
    ComposerGmPatch(0, 'Acoustic Grand Piano', 'keys', lowKey: 12, highKey: 108),
    ComposerGmPatch(1, 'Bright Acoustic Piano', 'keys', lowKey: 12, highKey: 108),
    ComposerGmPatch(2, 'Electric Grand Piano', 'keys', highKey: 108),
    ComposerGmPatch(3, 'Honky-tonk Piano', 'keys', lowKey: 12, highKey: 108),
    ComposerGmPatch(4, 'Electric Piano', 'keys', highKey: 108),
    ComposerGmPatch(5, 'Electric Piano 2', 'keys'),
    ComposerGmPatch(6, 'Harpsichord', 'keys'),
    ComposerGmPatch(7, 'Clavinet', 'keys', highKey: 108),
    ComposerGmPatch(8, 'Celesta', 'keys', highKey: 108),
    ComposerGmPatch(9, 'Glockenspiel', 'keys'),
    ComposerGmPatch(10, 'Music Box', 'percussion', highKey: 125),
    ComposerGmPatch(11, 'Vibraphone', 'keys', highKey: 108),
    ComposerGmPatch(12, 'Marimba', 'percussion', highKey: 108),
    ComposerGmPatch(13, 'Xylophone', 'percussion'),
    ComposerGmPatch(14, 'Tubular Bells', 'percussion', highKey: 108),
    ComposerGmPatch(15, 'Dulcimer', 'percussion', highKey: 108),
    ComposerGmPatch(16, 'Drawbar Organ', 'keys'),
    ComposerGmPatch(17, 'Percussive Organ', 'keys', highKey: 108),
    ComposerGmPatch(18, 'Rock Organ', 'keys', highKey: 108),
    ComposerGmPatch(19, 'Church Organ', 'keys', highKey: 96),
    ComposerGmPatch(20, 'Reed Organ', 'keys', highKey: 108),
    ComposerGmPatch(21, 'Accordion', 'keys', highKey: 108),
    ComposerGmPatch(22, 'Harmonica', 'keys', highKey: 108),
    ComposerGmPatch(23, 'Tango Accordion', 'keys', highKey: 108),
    ComposerGmPatch(24, 'Nylon Guitar', 'guitar'),
    ComposerGmPatch(25, 'Steel String Guitar', 'guitar'),
    ComposerGmPatch(26, 'Jazz Electric Guitar', 'guitar', highKey: 96),
    ComposerGmPatch(27, 'Clean Electric Guitar', 'guitar'),
    ComposerGmPatch(28, 'Muted Electric Guitar', 'guitar'),
    ComposerGmPatch(29, 'Overdriven Guitar', 'guitar', highKey: 108),
    ComposerGmPatch(30, 'Distortion Guitar', 'guitar', highKey: 108),
    ComposerGmPatch(31, 'Guitar Harmonics', 'guitar', highKey: 85),
    ComposerGmPatch(32, 'Acoustic Bass', 'bass'),
    ComposerGmPatch(33, 'Fingered Bass', 'bass', highKey: 84),
    ComposerGmPatch(34, 'Picked Bass', 'bass', highKey: 84),
    ComposerGmPatch(35, 'Fretless Bass', 'bass', highKey: 84),
    ComposerGmPatch(36, 'Slap Bass 1', 'bass', highKey: 84),
    ComposerGmPatch(37, 'Slap Bass 2', 'bass', highKey: 84),
    ComposerGmPatch(38, 'Synth Bass 1', 'bass'),
    ComposerGmPatch(39, 'Synth Bass 2', 'bass'),
    ComposerGmPatch(40, 'Violin', 'strings', highKey: 108),
    ComposerGmPatch(41, 'Viola', 'strings', highKey: 96),
    ComposerGmPatch(42, 'Cello', 'strings'),
    ComposerGmPatch(43, 'Contrabass', 'strings', highKey: 81),
    ComposerGmPatch(44, 'Tremolo Strings', 'strings'),
    ComposerGmPatch(45, 'Pizzicato Strings', 'strings', highKey: 108),
    ComposerGmPatch(46, 'Orchestral Harp', 'strings', highKey: 108),
    ComposerGmPatch(47, 'Timpani', 'percussion'),
    ComposerGmPatch(48, 'String Ensemble', 'strings'),
    ComposerGmPatch(49, 'String Ensemble 2', 'strings'),
    ComposerGmPatch(50, 'Synth Strings 1', 'strings'),
    ComposerGmPatch(51, 'Synth Strings 2', 'strings'),
    ComposerGmPatch(52, 'Choir Aahs', 'strings', highKey: 96),
    ComposerGmPatch(53, 'Voice Oohs', 'strings', highKey: 96),
    ComposerGmPatch(54, 'Synth Voice', 'strings'),
    ComposerGmPatch(55, 'Orchestra Hit', 'strings', highKey: 96),
    ComposerGmPatch(56, 'Trumpet', 'brass', highKey: 108),
    ComposerGmPatch(57, 'Trombone', 'brass', highKey: 96),
    ComposerGmPatch(58, 'Tuba', 'brass', highKey: 72),
    ComposerGmPatch(59, 'Muted Trumpet', 'brass', highKey: 96),
    ComposerGmPatch(60, 'French Horn', 'brass', highKey: 96),
    ComposerGmPatch(61, 'Brass Section', 'brass', highKey: 96),
    ComposerGmPatch(62, 'Synth Brass 1', 'brass'),
    ComposerGmPatch(63, 'Synth Brass 2', 'brass'),
    ComposerGmPatch(64, 'Soprano Sax', 'woodwinds'),
    ComposerGmPatch(65, 'Alto Sax', 'woodwinds', highKey: 87),
    ComposerGmPatch(66, 'Tenor Sax', 'woodwinds'),
    ComposerGmPatch(67, 'Baritone Sax', 'woodwinds'),
    ComposerGmPatch(68, 'Oboe', 'woodwinds', highKey: 96),
    ComposerGmPatch(69, 'English Horn', 'woodwinds'),
    ComposerGmPatch(70, 'Bassoon', 'woodwinds', highKey: 84),
    ComposerGmPatch(71, 'Clarinet', 'woodwinds'),
    ComposerGmPatch(72, 'Piccolo', 'woodwinds', highKey: 120),
    ComposerGmPatch(73, 'Flute', 'woodwinds'),
    ComposerGmPatch(74, 'Recorder', 'woodwinds'),
    ComposerGmPatch(75, 'Pan Flute', 'woodwinds'),
    ComposerGmPatch(76, 'Blown Bottle', 'woodwinds'),
    ComposerGmPatch(77, 'Shakuhachi', 'woodwinds'),
    ComposerGmPatch(78, 'Whistle', 'woodwinds'),
    ComposerGmPatch(79, 'Ocarina', 'woodwinds', highKey: 108),
    ComposerGmPatch(80, 'Square Lead', 'lead'),
    ComposerGmPatch(81, 'Sawtooth Lead', 'lead'),
    ComposerGmPatch(82, 'Calliope Lead', 'lead', highKey: 108),
    ComposerGmPatch(83, 'Chiff Lead', 'lead'),
    ComposerGmPatch(84, 'Charang Lead', 'lead'),
    ComposerGmPatch(85, 'Voice Lead', 'lead'),
    ComposerGmPatch(86, 'Fifths Lead', 'lead'),
    ComposerGmPatch(87, 'Bass and Lead', 'lead'),
    ComposerGmPatch(88, 'New Age Pad', 'pad'),
    ComposerGmPatch(89, 'Warm Pad', 'pad'),
    ComposerGmPatch(90, 'Polysynth Pad', 'pad'),
    ComposerGmPatch(91, 'Choir Pad', 'pad'),
    ComposerGmPatch(92, 'Bowed Pad', 'pad'),
    ComposerGmPatch(93, 'Metallic Pad', 'pad'),
    ComposerGmPatch(94, 'Halo Pad', 'pad'),
    ComposerGmPatch(95, 'Sweep Pad', 'pad', highKey: 108),
    ComposerGmPatch(96, 'Rain', 'synth'),
    ComposerGmPatch(97, 'Soundtrack', 'synth'),
    ComposerGmPatch(98, 'Crystal', 'synth'),
    ComposerGmPatch(99, 'Atmosphere', 'synth'),
    ComposerGmPatch(100, 'Brightness', 'synth'),
    ComposerGmPatch(101, 'Goblins', 'synth'),
    ComposerGmPatch(102, 'Echoes', 'synth', highKey: 96),
    ComposerGmPatch(103, 'Sci-Fi', 'synth'),
    ComposerGmPatch(104, 'Sitar', 'pluck', highKey: 108),
    ComposerGmPatch(105, 'Banjo', 'pluck'),
    ComposerGmPatch(106, 'Shamisen', 'pluck'),
    ComposerGmPatch(107, 'Koto', 'pluck'),
    ComposerGmPatch(108, 'Kalimba', 'percussion'),
    ComposerGmPatch(109, 'Bagpipe', 'woodwinds'),
    ComposerGmPatch(110, 'Fiddle', 'strings', highKey: 108),
    ComposerGmPatch(111, 'Shanai', 'woodwinds'),
    ComposerGmPatch(112, 'Tinkle Bell', 'percussion', highKey: 108),
    ComposerGmPatch(113, 'Agogo', 'percussion', highKey: 108),
    ComposerGmPatch(114, 'Steel Drums', 'percussion'),
    ComposerGmPatch(115, 'Woodblock', 'percussion'),
    ComposerGmPatch(116, 'Taiko Drum', 'percussion'),
    ComposerGmPatch(117, 'Melodic Tom', 'percussion'),
    ComposerGmPatch(118, 'Synth Drum', 'percussion'),
    ComposerGmPatch(119, 'Reverse Cymbal', 'percussion'),
    ComposerGmPatch(120, 'Guitar Fret Noise', 'other'),
    ComposerGmPatch(121, 'Breath Noise', 'other'),
    ComposerGmPatch(122, 'Seashore', 'other'),
    ComposerGmPatch(123, 'Bird Tweet', 'other'),
    ComposerGmPatch(124, 'Telephone Ring', 'other'),
    ComposerGmPatch(125, 'Helicopter', 'other'),
    ComposerGmPatch(126, 'Applause', 'other'),
    ComposerGmPatch(127, 'Gunshot', 'other'),
    ComposerGmPatch(0, 'Standard Drum Kit', 'drum', lowKey: 35, highKey: 81, drums: true),
  ];

  static ComposerGmPatch forChannel(int channel, int? program) =>
      channel == 10 ? palette.last : palette[program ?? 0];

  static final _byId = {for (final patch in palette) patch.id: patch};
  static ComposerGmPatch? resolve(String id) => _byId[id];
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
