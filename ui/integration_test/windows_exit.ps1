# Run the hidden desktop host as a separate process. A Flutter test in
# that process cannot observe a crash after the engine has stopped Dart.
$ErrorActionPreference = 'Stop'
Push-Location (Join-Path $PSScriptRoot '..')
try {
  flutter build windows --debug --no-pub --target integration_test/windows_exit.dart
  if ($LASTEXITCODE -ne 0) { throw "The exit test did not build" }

  $app = Start-Process .\build\windows\x64\runner\Debug\Isthmus.exe -PassThru
  if (!$app.WaitForExit(30000)) {
    $app.Kill()
    throw "Quit timed out"
  }
  if ($app.ExitCode -ne 0) { throw "Quit returned $($app.ExitCode)" }
} finally {
  Pop-Location
}
