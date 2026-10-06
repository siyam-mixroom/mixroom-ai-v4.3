import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/screens/audio_editor.dart';

void main() {
  test('a different destination instrument replaces the clip sound', () {
    final result = midiClipInstrumentForDestinationRow(
      isMidi: true,
      rowChanged: true,
      destinationIsInstrumentLane: true,
      clipInstrumentId: 'piano',
      clipInstrumentName: 'Piano',
      clipInstrumentParams: const <String, double>{'tone': 0.2},
      clipHostedInstrumentStateBase64: '',
      clipLabel: 'Piano',
      rowInstrumentId: 'drums',
      rowInstrumentName: 'Drums',
      rowInstrumentParams: const <String, double>{'kit': 1},
      rowHostedInstrumentStateBase64: 'drum-preset',
    );

    expect(result, isNotNull);
    expect(result!.instrumentId, 'drums');
    expect(result.instrumentName, 'Drums');
    expect(result.instrumentParams, <String, double>{'kit': 1});
    expect(result.hostedInstrumentStateBase64, 'drum-preset');
    expect(result.nextLabel, 'Drums');
  });

  test('the same instrument and plugin state does not switch', () {
    final result = midiClipInstrumentForDestinationRow(
      isMidi: true,
      rowChanged: true,
      destinationIsInstrumentLane: true,
      clipInstrumentId: 'vital',
      clipInstrumentName: 'Vital',
      clipInstrumentParams: const <String, double>{'cutoff': 0.4},
      clipHostedInstrumentStateBase64: 'preset-a',
      clipLabel: 'Vital',
      rowInstrumentId: ' vital ',
      rowInstrumentName: 'Vital',
      rowInstrumentParams: const <String, double>{'cutoff': 0.4},
      rowHostedInstrumentStateBase64: 'preset-a',
    );

    expect(result, isNull);
  });

  test('a custom clip name stays when the instrument changes', () {
    final result = midiClipInstrumentForDestinationRow(
      isMidi: true,
      rowChanged: true,
      destinationIsInstrumentLane: true,
      clipInstrumentId: 'piano',
      clipInstrumentName: 'Piano',
      clipInstrumentParams: const <String, double>{},
      clipHostedInstrumentStateBase64: '',
      clipLabel: 'Verse Chords',
      rowInstrumentId: 'drums',
      rowInstrumentName: 'Drums',
      rowInstrumentParams: const <String, double>{},
      rowHostedInstrumentStateBase64: '',
    );

    expect(result, isNotNull);
    expect(result!.instrumentId, 'drums');
    expect(result.nextLabel, isNull);
  });

  test('an empty or default label follows the new instrument', () {
    final emptyLabel = midiClipInstrumentForDestinationRow(
      isMidi: true,
      rowChanged: true,
      destinationIsInstrumentLane: true,
      clipInstrumentId: 'piano',
      clipInstrumentName: 'Piano',
      clipInstrumentParams: const <String, double>{},
      clipHostedInstrumentStateBase64: '',
      clipLabel: '  ',
      rowInstrumentId: 'drums',
      rowInstrumentName: 'Drums',
      rowInstrumentParams: const <String, double>{},
      rowHostedInstrumentStateBase64: '',
    );
    final defaultLabel = midiClipInstrumentForDestinationRow(
      isMidi: true,
      rowChanged: true,
      destinationIsInstrumentLane: true,
      clipInstrumentId: 'piano',
      clipInstrumentName: 'Piano',
      clipInstrumentParams: const <String, double>{},
      clipHostedInstrumentStateBase64: '',
      clipLabel: 'Piano',
      rowInstrumentId: 'synth',
      rowInstrumentName: 'Synth',
      rowInstrumentParams: const <String, double>{},
      rowHostedInstrumentStateBase64: '',
    );

    expect(emptyLabel?.nextLabel, 'Drums');
    expect(defaultLabel?.nextLabel, 'Synth');
  });

  test('same plugin with a different preset still switches', () {
    final result = midiClipInstrumentForDestinationRow(
      isMidi: true,
      rowChanged: true,
      destinationIsInstrumentLane: true,
      clipInstrumentId: 'vital',
      clipInstrumentName: 'Vital',
      clipInstrumentParams: const <String, double>{},
      clipHostedInstrumentStateBase64: 'preset-a',
      clipLabel: 'Lead',
      rowInstrumentId: 'vital',
      rowInstrumentName: 'Vital',
      rowInstrumentParams: const <String, double>{},
      rowHostedInstrumentStateBase64: 'preset-b',
    );

    expect(result?.hostedInstrumentStateBase64, 'preset-b');
    expect(result?.nextLabel, isNull);
  });

  test(
    'same name with different settings still switches and keeps the label',
    () {
      final result = midiClipInstrumentForDestinationRow(
        isMidi: true,
        rowChanged: true,
        destinationIsInstrumentLane: true,
        clipInstrumentId: 'piano',
        clipInstrumentName: 'Piano',
        clipInstrumentParams: const <String, double>{'brightness': 0.2},
        clipHostedInstrumentStateBase64: '',
        clipLabel: 'Piano',
        rowInstrumentId: 'piano',
        rowInstrumentName: 'Piano',
        rowInstrumentParams: const <String, double>{'brightness': 0.8},
        rowHostedInstrumentStateBase64: '',
      );

      expect(result?.instrumentParams['brightness'], 0.8);
      expect(result?.nextLabel, isNull);
    },
  );

  test('a moved clip can take its old instrument name back', () {
    final result = midiClipInstrumentForDestinationRow(
      isMidi: true,
      rowChanged: true,
      destinationIsInstrumentLane: true,
      clipInstrumentId: 'drums',
      clipInstrumentName: 'Drums',
      clipInstrumentParams: const <String, double>{},
      clipHostedInstrumentStateBase64: '',
      clipLabel: 'Drums',
      rowInstrumentId: 'piano',
      rowInstrumentName: 'Piano',
      rowInstrumentParams: const <String, double>{},
      rowHostedInstrumentStateBase64: '',
    );

    expect(result?.instrumentId, 'piano');
    expect(result?.nextLabel, 'Piano');
  });

  test('audio clips, same row, and empty lanes do not switch', () {
    expect(
      midiClipInstrumentForDestinationRow(
        isMidi: false,
        rowChanged: true,
        destinationIsInstrumentLane: true,
        clipInstrumentId: 'piano',
        clipInstrumentName: 'Piano',
        clipInstrumentParams: const <String, double>{},
        clipHostedInstrumentStateBase64: '',
        clipLabel: 'Piano',
        rowInstrumentId: 'drums',
        rowInstrumentName: 'Drums',
        rowInstrumentParams: const <String, double>{},
        rowHostedInstrumentStateBase64: '',
      ),
      isNull,
    );
    expect(
      midiClipInstrumentForDestinationRow(
        isMidi: true,
        rowChanged: false,
        destinationIsInstrumentLane: true,
        clipInstrumentId: 'piano',
        clipInstrumentName: 'Piano',
        clipInstrumentParams: const <String, double>{},
        clipHostedInstrumentStateBase64: '',
        clipLabel: 'Piano',
        rowInstrumentId: 'drums',
        rowInstrumentName: 'Drums',
        rowInstrumentParams: const <String, double>{},
        rowHostedInstrumentStateBase64: '',
      ),
      isNull,
    );
    expect(
      midiClipInstrumentForDestinationRow(
        isMidi: true,
        rowChanged: true,
        destinationIsInstrumentLane: false,
        clipInstrumentId: 'piano',
        clipInstrumentName: 'Piano',
        clipInstrumentParams: const <String, double>{},
        clipHostedInstrumentStateBase64: '',
        clipLabel: 'Piano',
        rowInstrumentId: 'drums',
        rowInstrumentName: 'Drums',
        rowInstrumentParams: const <String, double>{},
        rowHostedInstrumentStateBase64: '',
      ),
      isNull,
    );
    expect(
      midiClipInstrumentForDestinationRow(
        isMidi: true,
        rowChanged: true,
        destinationIsInstrumentLane: true,
        clipInstrumentId: 'piano',
        clipInstrumentName: 'Piano',
        clipInstrumentParams: const <String, double>{},
        clipHostedInstrumentStateBase64: '',
        clipLabel: 'Piano',
        rowInstrumentId: '  ',
        rowInstrumentName: 'Drums',
        rowInstrumentParams: const <String, double>{},
        rowHostedInstrumentStateBase64: '',
      ),
      isNull,
    );
  });
}
