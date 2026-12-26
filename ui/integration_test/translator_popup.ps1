# Run the translator's popup as a separate process on Windows or macOS. A
# Flutter test in that process cannot see how it ends.
$ErrorActionPreference = 'Stop'
Push-Location (Join-Path $PSScriptRoot '..')
try {
  $platform = if ($IsMacOS) { 'macos' } else { 'windows' }
  flutter build $platform --debug --no-pub --target integration_test/translator_popup.dart
  if ($LASTEXITCODE -ne 0) { throw "The popup check did not build" }

  $program = if ($IsMacOS) {
    (Get-Item build/macos/Build/Products/Debug/*.app/Contents/MacOS/Isthmus)[0].FullName
  } else {
    (Get-Item build/windows/x64/runner/Debug/Isthmus.exe).FullName
  }
  foreach ($window in 'hidden', 'drawing') {
    $env:ISTHMUS_POPUP_CHECK = $window
    $app = Start-Process $program -PassThru
    if (!$app.WaitForExit(60000)) {
      $app.Kill()
      throw "The popup check timed out, main window $window"
    }
    # 2: no answer in time, 3: a shortcut was taken, 4: the popup did not open.
    if ($app.ExitCode -ne 0) {
      throw "The popup check returned $($app.ExitCode), main window $window"
    }
  }
} finally {
  Pop-Location
}
