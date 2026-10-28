# Windows website distribution

The website button uses `https://www.mixroom.ai/downloads/windows/Mixroom-Setup.exe`.
The website redirects it to the read-only downloads Worker and the
`windows/Mixroom-Setup.exe` object in the dedicated `mixroom-downloads-prod`
R2 bucket. The stable file is cached for at most five minutes. It is separate
from private project storage.

After testing the Windows installer, publish it from a machine with the same
AWS profile and R2 credentials used by the macOS release procedure:

```sh
AWS_PROFILE=andrew-admin bash tool/publish_windows_installer.sh /path/to/Mixroom-Setup.exe
```

For an updater-enabled release, pass `--version 1.4.2` using the version
actually built into the installer. The publisher uploads the installer first,
then adds the Windows version to the existing version policy and invalidates
its CloudFront cache. It refuses to lower the published Windows version. Do not
run simultaneous Windows and macOS releases: both scripts edit the shared
policy and could overwrite each other's changes.

The publisher also preserves an immutable copy under
`windows/releases/<sha256>/Mixroom-Setup.exe`. It does not build or sign the
installer. Verify the publisher identity, signature, version, installation,
and upgrade behavior before publishing. The CircleCI tester installer used for
the initial website download is unsigned and Windows may show a SmartScreen
warning.

New Windows builds include an optional update prompt driven by the existing
version policy. It opens the stable installer download in the browser and
does not automatically close the app or install the update. The existing
downloaded build predates this change and needs a manual upgrade first. This
path has unit tests but has not been exercised on a Windows device.

Automatic in-app Windows installation is not implemented. The native desktop
updater is enabled only for macOS. Before enabling it on
Windows, upgrade the bundled WinSparkle 0.8.1 to a version with EdDSA support,
provision and back up an update-signing key, embed the public key in the app,
and publish a signed Windows feed and installer. The current plugin's shutdown
callback only emits an event, and the Dart listener does not close the app;
the Windows flow must coordinate project saving and an orderly shutdown before
installation. Test upgrade, signature rejection, unsaved-project handling and
rollback behavior on Windows before enabling it. Existing builds without the
updater need a manual installation of the first updater-enabled release.
