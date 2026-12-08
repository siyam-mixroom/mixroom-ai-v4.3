param(
  [Parameter(Mandatory = $true)][string]$Application
)

$ErrorActionPreference = 'Stop'
$executable = (Resolve-Path -LiteralPath $Application).Path
$scratch = Join-Path ([System.IO.Path]::GetTempPath()) ("midi-codec-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
  $env:MIXROOM_MIDI_CODEC_PROOF = Join-Path $scratch 'proof.txt'
  $stdout = Join-Path $scratch 'stdout.txt'
  $stderr = Join-Path $scratch 'stderr.txt'
  # The runner uses a real Flutter Windows view and the production JUCE DLL.
  # Software composition avoids depending on GPU acceleration in hosted CI.
  $env:FLUTTER_ENGINE_SWITCHES = '2'
  $env:FLUTTER_ENGINE_SWITCH_1 = 'enable-software-rendering=true'
  $env:FLUTTER_ENGINE_SWITCH_2 = 'enable-impeller=false'
  $process = Start-Process -FilePath $executable -WorkingDirectory (Split-Path $executable) `
    -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
  if (!$process.WaitForExit(120000)) {
    Stop-Process -Id $process.Id -ErrorAction SilentlyContinue
    Get-Content -LiteralPath $stdout, $stderr
    $stage = "$env:MIXROOM_MIDI_CODEC_PROOF.stage"
    if (Test-Path -LiteralPath $stage) {
      Write-Host ('Last Dart stage: ' + (Get-Content -LiteralPath $stage -Raw))
    }
    throw 'The native Flutter MIDI executable timed out before writing its proof.'
  }
  $process.WaitForExit()
  $process.Refresh()
  Get-Content -LiteralPath $stdout, $stderr
  $exitCode = $process.ExitCode
  if ($null -eq $exitCode -or $exitCode -ne 0) {
    $code = if ($null -eq $exitCode) { 'unavailable' } else { '0x{0:X8}' -f [int]$exitCode }
    $exeName = [System.IO.Path]::GetFileName($executable)
    Get-WinEvent -FilterHashtable @{LogName='Application'; Id=1000; StartTime=(Get-Date).AddMinutes(-3)} `
      -ErrorAction SilentlyContinue | Where-Object { $_.Message -like "*$exeName*" } |
      Select-Object -First 1 -ExpandProperty Message
    throw "The native Flutter MIDI executable exited with Windows status $code."
  }
  if (!(Test-Path -LiteralPath $env:MIXROOM_MIDI_CODEC_PROOF)) {
    throw 'The native Flutter MIDI executable exited without running the MIDI checks.'
  }
  if ((Get-Content -LiteralPath $env:MIXROOM_MIDI_CODEC_PROOF -Raw) -ne 'native-midi-ordinary-and-timed:windows') {
    throw 'The native Flutter MIDI executable reported an invalid proof.'
  }
  Write-Host 'PASS: Windows Flutter/JUCE ordinary and timed MIDI bridge.'
} finally {
  Remove-Item -LiteralPath $scratch -Recurse -Force
}
