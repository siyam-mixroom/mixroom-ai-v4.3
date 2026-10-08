import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:mixroom/helpers/instrument_picker_categories.dart';

/// One icon vocabulary for the instrument picker, editor and track headers.
IconData instrumentIconForCategory(String category) {
  switch (normalizeInstrumentPickerCategory(category)) {
    case 'Tools':
      return Icons.auto_graph_rounded;
    case 'On Device':
      return Icons.developer_board_rounded;
    case 'Keys':
      return Icons.piano_outlined;
    case 'Guitars':
      return CupertinoIcons.guitars;
    case 'Strings':
      return Icons.multitrack_audio_rounded;
    case 'Woodwinds':
      return Icons.air_rounded;
    case 'Percussion':
      return Icons.music_note_outlined;
    case 'Pads':
      return Icons.waves_rounded;
    case 'Leads':
      return Icons.bolt_rounded;
    case 'Bass':
      return Icons.graphic_eq_rounded;
    case 'Plucks':
      return Icons.tune_rounded;
    case 'Synths':
      return Icons.music_note_rounded;
    case 'Brass':
      return Icons.campaign_outlined;
    case 'Drums':
      return Icons.album_outlined;
    default:
      return Icons.music_note_rounded;
  }
}

/// Fallback for a track whose catalog entry is unavailable. Prefer catalog
/// metadata when present; never infer an instrument from an editable row name.
IconData instrumentIconForValues({
  required String instrumentId,
  required String instrumentName,
}) {
  final id = instrumentId.trim().toLowerCase();
  if (id.startsWith('vst3:') ||
      id.startsWith('au:') ||
      id.startsWith('clap:')) {
    return instrumentIconForCategory('On Device');
  }
  return instrumentIconForCategory(
    instrumentPickerCategoryForValues(
      instrumentId: instrumentId,
      instrumentName: instrumentName,
    ),
  );
}
