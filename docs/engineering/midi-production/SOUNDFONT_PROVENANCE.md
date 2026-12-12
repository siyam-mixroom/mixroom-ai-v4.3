# MuseScore General SoundFont in the macOS test build

The macOS reference is MuseScore General **0.2.0**, published as
`MuseScore_General.sf3`. The Open Source Lab mirror returned **39,900,972
bytes**. Its SHA-256 is
`5b85b6c2c61d10b2b91cddd41efcce7b25cd31c8271d511c73afafbef20b6fa3`.
The upstream directory lists that SF3 together with version, license, readme
and sample credits. The development package checks the exact downloaded
files before use. [Upstream release](https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/)

## Rights and notices

The release license identifies the bank as MIT. MuseScore's documentation
also identifies the SF3 download as MIT. The grant includes commercial use,
redistribution, modification and sale. Distribute the copyright and permission
notice with the bank or substantial portions of it. Preserve the bank's
acknowledgments and copyright notices in derivative banks. The bundled
provenance includes the FluidR3 authors, Michael Cowgill, S. Christian Collins,
Ethan Winer and Michael Schorsch. The sample table also identifies public-domain
and CC0 sources used by the bank.
[Published license](https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/MuseScore_General_License.md) ·
[Sample sources](https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/MuseScore_General_Sample_Sources.csv) ·
[MuseScore 3 handbook](https://musescore.org/en/handbook/3/soundfonts-and-sfz-files) ·
[Debian 0.2 package license](https://sources.debian.org/src/musescore-general-soundfont-small/0.2-2/MuseScore_General_License.md/)

The published bank terms impose no separate attribution requirement for
ordinary rendered music. This is an interpretation of the published notice
condition for copies and substantial portions. Keep the notices when supplying
a derivative bank or redistributing substantial raw samples.
[Published license](https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/MuseScore_General_License.md)

Mixroom packages the MIT notice in the vendored TinySoundFont 0.9 header and
the MIT alternative from the vendored stb_vorbis source. The notices apply
to their respective implementations. Preserve both in a future build that
ships these components. [TinySoundFont header](../../../juce_audio_engine/native/third_party/tinysoundfont/tsf.h) ·
[stb_vorbis source](../../../juce_audio_engine/native/third_party/stb/stb_vorbis.c)

## Local installation and verification

Use a disposable checkout and set a distinct `PRODUCT_NAME` and
`PRODUCT_BUNDLE_IDENTIFIER` in `macos/Runner/Configs/AppInfo.xcconfig` to give
the test app its own macOS identity. Build the isolated editor in debug
mode with Xcode, CocoaPods, Flutter 3.47.4 and Python 3. If the local debug
build needs FFmpeg dylibs, set `MIXROOM_DYLIB_FALLBACK_DIR` to the matching
`Contents/Frameworks` directory of a working local Mixroom build. Include the
loopback URL for V4 when a local gateway is running.

```sh
library="$(mktemp -d "${TMPDIR:-/tmp}/mixroom-midi-qa.XXXXXX")"
touch "$library/.mixroom-midi-test"
flutter build macos --debug --target=integration_test/general_midi_test_app.dart \
  --dart-define="MIXROOM_MANUAL_MIDI_LIBRARY=$library" \
  --dart-define=MIXROOM_DEV_GM_BUNDLE=true \
  --dart-define=MIXROOM_TEST_MIDI_PERFORMANCE_SAVE=true \
  --dart-define=MIXROOM_TEST_GM_REALTIME=true \
  --dart-define=AI_AGENT_BASE_URL=ws://127.0.0.1:18104/v1/ai/ws
```

The packaging script creates a separate signed app and copies the pinned bank
and notices into its native resources. Pass the app under
`build/macos/Build/Products/Debug/` as the source. The script publishes the checked bundle to a fresh path with an exclusive rename. It downloads missing
files over HTTPS and keeps a verified copy in the user's cache. Point
`MIXROOM_DEV_GM_DOWNLOAD_CACHE` to a folder with the verified upstream files
for offline packaging.

```sh
tool/package_macos_midi_test_app.sh /path/to/debug-source.app /path/to/isolated-test.app
dart run tool/check_midi_release_assets.dart --local-macos-app /path/to/isolated-test.app
```

The editor opens the bundled file on the first General MIDI request. It
verifies the notice and installs the bank through the existing
content-addressed store. Playback then works offline. Ordinary instrument
projects never prepare the bank. An explicit debug bank path still supports
missing-bank recovery tests.

The repository's approved release list is empty. A future release needs
Mixroom's approval of the exact bank and notice, normal Flutter asset
declarations, and the existing check against the signed release application.
The local debug resources live outside the Flutter asset tree.
