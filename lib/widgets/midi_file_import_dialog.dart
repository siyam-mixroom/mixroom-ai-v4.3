import 'package:flutter/material.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';

typedef MidiImportOptions = ({
  List<int> partIndices,
  int? destinationRowId,
  double startBeat,
  bool adoptTempo,
  bool keepFileTiming,
  bool prepareAiReference,
  bool useGeneralMidiPlayback,
  Map<int, String> instrumentOverrides,
});

Future<MidiImportOptions?> showMidiImportOptions(
  BuildContext context, {
  required String name,
  required MidiFilePreview preview,
  required double startBeat,
  required List<String> instruments,
  required Map<int, String> destinations,
  required int? preferredRowId,
  required bool canAdoptTempo,
  bool canPrepareAiReference = false,
  bool allowGeneralMidiPlayback = false,
  String? generalMidiUnavailableReason,
  Future<({String id, String name})?> Function()? chooseInstrument,
  Future<String> Function(bool fileTiming)? auditionOriginal,
}) {
  final parts = preview.parts;
  final selected = {for (var index = 0; index < parts.length; index++) index};
  int? destination =
      !allowGeneralMidiPlayback &&
          parts.length == 1 &&
          destinations.containsKey(preferredRowId)
      ? preferredRowId
      : null;
  var position = startBeat;
  var useSourceTempo = false;
  var keepFileTiming = false;
  var useGeneralMidiPlayback = allowGeneralMidiPlayback;
  final supportsFileTiming = preview.performance?.conflictingMetadata == false;
  final overrides = <int, ({String id, String name})>{};
  var auditionRunning = false;
  var auditionMessage = '';
  return showEditorGlassDialog<MidiImportOptions>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        String local(String text) => L10n.translate(context, text);
        final usedMixEvents = destination == null
            ? selected.fold<int>(
                0,
                (count, index) =>
                    count + (parts[index].initialMix?.events ?? 0),
              )
            : 0;
        final valid =
            position.isFinite &&
            position >= 0 &&
            selected.isNotEmpty &&
            (destination == null || selected.length == 1);
        final canUseGeneralMidi =
            allowGeneralMidiPlayback &&
            destination == null &&
            selected.length == parts.length &&
            overrides.isEmpty;
        final playsFileSounds = canUseGeneralMidi && useGeneralMidiPlayback;
        void accept({required bool prepareAiReference}) =>
            Navigator.pop(dialogContext, (
              partIndices: selected.toList()..sort(),
              destinationRowId: destination,
              startBeat: position,
              adoptTempo: useSourceTempo,
              keepFileTiming: keepFileTiming,
              prepareAiReference: prepareAiReference,
              useGeneralMidiPlayback: !prepareAiReference && playsFileSounds,
              instrumentOverrides: {
                for (final index in selected)
                  if (overrides[index] case final choice?) index: choice.id,
              },
            ));
        Future<void> playAudition(bool fileTiming) async {
          final play = auditionOriginal;
          if (play == null || auditionRunning) return;
          setState(() {
            auditionRunning = true;
            auditionMessage = local('Preparing MIDI audition');
          });
          final result = await play(fileTiming);
          if (!context.mounted) return;
          setState(() {
            auditionRunning = false;
            auditionMessage = local(result);
          });
        }

        return buildMidiFileDialog(
          title: local('Import MIDI file'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: Theme.of(context).textTheme.titleMedium),
              Text(
                L10n.translateWithParams(
                  context,
                  '{tracks} musical tracks · {duration} s · {tempo} BPM · {meter}',
                  {
                    'tracks': preview.musicalTrackCount.toString(),
                    'duration': preview.durationSeconds.toStringAsFixed(1),
                    'tempo': preview.bpm.toStringAsFixed(2),
                    'meter': '${preview.numerator}/${preview.denominator}',
                  },
                ),
              ),
              const SizedBox(height: 8),
              Text(
                local(
                  'Mixroom preserves note timing in beats and keeps the project time signature.',
                ),
              ),
              if (preview.hasMapChanges && !keepFileTiming)
                Text(
                  local(
                    'Tempo and time-signature changes in this file will be skipped.',
                  ),
                ),
              if (preview.incompleteNotes > 0)
                Text(local('Unpaired and zero-length notes will be skipped.')),
              if (auditionOriginal != null) ...[
                Wrap(
                  children: [
                    TextButton(
                      onPressed: auditionRunning
                          ? null
                          : () => playAudition(true),
                      child: Text(local('Audition original MIDI')),
                    ),
                    TextButton(
                      onPressed: auditionRunning
                          ? null
                          : () => playAudition(false),
                      child: Text(local('Audition at project tempo')),
                    ),
                  ],
                ),
                if (auditionMessage.isNotEmpty) Text(auditionMessage),
              ],
              if (!playsFileSounds && usedMixEvents > 0)
                Text(
                  local(
                    'Starting volume and pan will be applied where supported.',
                  ),
                ),
              if (!playsFileSounds && preview.ignoredEvents > usedMixEvents)
                Text(
                  local(
                    'Unsupported controller and performance events will be skipped.',
                  ),
                ),
              const SizedBox(height: 8),
              for (final (index, part) in parts.indexed)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(part.name),
                      subtitle: Text(
                        L10n.translateWithParams(
                          context,
                          'Channel {channel} · {instrument}',
                          {
                            'channel': part.channel.toString(),
                            'instrument': playsFileSounds
                                ? local(part.requestedSound)
                                : destination == null
                                ? (overrides[index]?.name ?? instruments[index])
                                : destinations[destination]!,
                          },
                        ),
                      ),
                      value: selected.contains(index),
                      onChanged: (value) => setState(() {
                        if (value == true) {
                          selected.add(index);
                        } else {
                          selected.remove(index);
                        }
                        if (selected.length != 1) destination = null;
                      }),
                    ),
                    if (destination == null && selected.contains(index))
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (!playsFileSounds)
                            Text(
                              L10n.translateWithParams(
                                context,
                                'MIDI sound: {sound}',
                                {'sound': local(part.requestedSound)},
                              ),
                            ),
                          if (chooseInstrument != null)
                            TextButton(
                              onPressed: () async {
                                final choice = await chooseInstrument();
                                if (choice == null || !context.mounted) return;
                                setState(() => overrides[index] = choice);
                              },
                              child: Text(local('Change sound')),
                            ),
                        ],
                      ),
                  ],
                ),
              if (destinations.isNotEmpty && selected.length == 1)
                DropdownButton<int>(
                  value: destination ?? -1,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                      value: -1,
                      child: Text(local('Create new tracks')),
                    ),
                    for (final entry in destinations.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(
                          entry.value,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) => setState(() {
                    destination = value == -1 ? null : value;
                  }),
                )
              else
                Text(local('Create new tracks')),
              TextFormField(
                initialValue: startBeat.toString(),
                decoration: InputDecoration(
                  labelText: local('Position in beats (0 = project start)'),
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (value) => setState(() {
                  position =
                      double.tryParse(value.replaceAll(',', '.')) ?? double.nan;
                }),
              ),
              if (canUseGeneralMidi)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: useGeneralMidiPlayback,
                  title: Text(local('Use General MIDI instruments')),
                  onChanged: (value) =>
                      setState(() => useGeneralMidiPlayback = value == true),
                ),
              if (generalMidiUnavailableReason != null)
                Text(local(generalMidiUnavailableReason)),
              if (supportsFileTiming)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: keepFileTiming,
                  title: Text(local('Keep file note timing')),
                  subtitle: Text(
                    local(
                      'Place the notes at their original times and keep the project tempo.',
                    ),
                  ),
                  onChanged: (value) => setState(() {
                    keepFileTiming = value == true;
                    if (keepFileTiming) useSourceTempo = false;
                  }),
                ),
              if (canAdoptTempo && !keepFileTiming)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: useSourceTempo,
                  title: Text(local('Use file tempo for the whole project')),
                  onChanged: (value) =>
                      setState(() => useSourceTempo = value == true),
                )
              else if (!keepFileTiming)
                Text(local('Keep the current project tempo')),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(local('Cancel')),
            ),
            if (canPrepareAiReference)
              TextButton(
                onPressed: valid && selected.length == 1
                    ? () => accept(prepareAiReference: true)
                    : null,
                child: Text(local('Import as AI reference')),
              ),
            EditorPopupButton(
              primary: true,
              onPressed: valid ? () => accept(prepareAiReference: false) : null,
              child: Text(local('Import')),
            ),
          ],
        );
      },
    ),
  );
}

Widget buildMidiFileDialog({
  required String title,
  required Widget content,
  required List<Widget> actions,
}) => AlertDialog(
  title: Text(title),
  content: SizedBox(width: 460, child: content),
  actions: actions,
  scrollable: true,
);
