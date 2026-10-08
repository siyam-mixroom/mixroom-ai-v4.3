import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/instrument_icons.dart';

void main() {
  test('all instrument families reuse the picker icon vocabulary', () {
    final expected = <String, IconData>{
      'Tools': Icons.auto_graph_rounded,
      'On Device': Icons.developer_board_rounded,
      'Keys': Icons.piano_outlined,
      'Guitars': CupertinoIcons.guitars,
      'Strings': Icons.multitrack_audio_rounded,
      'Woodwinds': Icons.air_rounded,
      'Percussion': Icons.music_note_outlined,
      'Pads': Icons.waves_rounded,
      'Leads': Icons.bolt_rounded,
      'Bass': Icons.graphic_eq_rounded,
      'Plucks': Icons.tune_rounded,
      'Synths': Icons.music_note_rounded,
      'Brass': Icons.campaign_outlined,
      'Drums': Icons.album_outlined,
      'Other': Icons.music_note_rounded,
    };
    for (final entry in expected.entries) {
      expect(instrumentIconForCategory(entry.key), entry.value);
    }
    expect(instrumentIconForCategory('guitar'), CupertinoIcons.guitars);
    expect(instrumentIconForCategory('unknown'), Icons.music_note_rounded);
  });

  test('missing catalog entries resolve from live instrument values', () {
    expect(
      instrumentIconForValues(instrumentId: '808_drums', instrumentName: ''),
      Icons.album_outlined,
    );
    expect(
      instrumentIconForValues(instrumentId: 'bass', instrumentName: 'Sub Bass'),
      Icons.graphic_eq_rounded,
    );
    expect(
      instrumentIconForValues(instrumentId: 'piano', instrumentName: 'Piano'),
      Icons.piano_outlined,
    );
    expect(
      instrumentIconForValues(instrumentId: '', instrumentName: ''),
      Icons.music_note_rounded,
    );
    for (final prefix in ['vst3:', 'au:', 'clap:']) {
      expect(
        instrumentIconForValues(
          instrumentId: '${prefix}Synth',
          instrumentName: 'Synth',
        ),
        Icons.developer_board_rounded,
      );
    }
  });
}
