param(
  [Parameter(Mandatory = $true)][string]$Application,
  [ValidateSet('codec', 'graph')][string]$Mode = 'codec',
  [string]$BankFile
)

$ErrorActionPreference = 'Stop'
$executable = (Resolve-Path -LiteralPath $Application).Path
$scratch = Join-Path ([System.IO.Path]::GetTempPath()) ("midi-codec-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
  $proof = Join-Path $scratch 'proof.txt'
  $proofVariable = if ($Mode -eq 'graph') { 'MIXROOM_MIDI_GRAPH_PROOF' } else { 'MIXROOM_MIDI_CODEC_PROOF' }
  $expected = if ($Mode -eq 'graph') { 'native-midi-graph:windows' } else { 'native-midi-ordinary-and-timed:windows' }
  # The runner uses a real Flutter Windows view and the production JUCE DLL.
  # Software composition avoids depending on GPU acceleration in hosted CI.
  $env:FLUTTER_ENGINE_SWITCHES = '2'
  $env:FLUTTER_ENGINE_SWITCH_1 = 'enable-software-rendering=true'
  $env:FLUTTER_ENGINE_SWITCH_2 = 'enable-impeller=false'
  $start = [System.Diagnostics.ProcessStartInfo]::new($executable)
  $start.WorkingDirectory = Split-Path $executable
  $start.UseShellExecute = $false
  $start.EnvironmentVariables[$proofVariable] = $proof
  if ($Mode -eq 'graph') {
    $start.EnvironmentVariables['MIXROOM_MIDI_GRAPH_BANK_FILE'] = (Resolve-Path -LiteralPath $BankFile).Path
  }
  $start.RedirectStandardOutput = $true
  $start.RedirectStandardError = $true
  $process = [System.Diagnostics.Process]::Start($start)
  $stdout = $process.StandardOutput.ReadToEndAsync()
  $stderr = $process.StandardError.ReadToEndAsync()
  if (!$process.WaitForExit(120000)) {
    $process.Kill()
    $process.WaitForExit()
    Write-Host $stdout.Result
    Write-Host $stderr.Result
    $stage = "$proof.stage"
    if (Test-Path -LiteralPath $stage) {
      Write-Host ('Last Dart stage: ' + (Get-Content -LiteralPath $stage -Raw))
    }
    throw 'The native Flutter MIDI executable timed out before writing its proof.'
  }
  Write-Host $stdout.Result
  Write-Host $stderr.Result
  $exitCode = $process.ExitCode
  if ($null -eq $exitCode -or $exitCode -ne 0) {
    $stage = "$proof.stage"
    if (Test-Path -LiteralPath $stage) {
      Write-Host ('Last Dart stage: ' + (Get-Content -LiteralPath $stage -Raw))
    }
    $code = if ($null -eq $exitCode) { 'unavailable' } else { '0x{0:X8}' -f [int]$exitCode }
    $exeName = [System.IO.Path]::GetFileName($executable)
    Get-WinEvent -FilterHashtable @{LogName='Application'; Id=1000; StartTime=(Get-Date).AddMinutes(-3)} `
      -ErrorAction SilentlyContinue | Where-Object { $_.Message -like "*$exeName*" } |
      Select-Object -First 1 -ExpandProperty Message
    throw "The native Flutter MIDI executable exited with Windows status $code."
  }
  if (!(Test-Path -LiteralPath $proof)) {
    throw 'The native Flutter MIDI executable exited without running the MIDI checks.'
  }
  if ((Get-Content -LiteralPath $proof -Raw) -ne $expected) {
    throw 'The native Flutter MIDI executable reported an invalid proof.'
  }
  Write-Host "PASS: $expected"
} finally {
  if ($null -ne $process) { $process.Dispose() }
  Remove-Item -LiteralPath $scratch -Recurse -Force
}
