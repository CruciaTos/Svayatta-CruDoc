# Speaks every corpus line with the Windows voices into 16 kHz mono WAVs.
# Usage: powershell -File make_audio.ps1 <lines.tsv> <outDir>
# lines.tsv: id<TAB>text, one per line (written by run_eval.py).
param([string]$Lines, [string]$Out)
New-Item -ItemType Directory -Force $Out | Out-Null
$cat = New-Object -ComObject SAPI.SpObjectTokenCategory
$cat.SetId('HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Speech_OneCore\Voices', $false)
$tokens = $cat.EnumerateTokens()
# Indian English first; one US voice for contrast.
$want = @{ 'heera' = 'Heera'; 'ravi' = 'Ravi'; 'zira' = 'Zira' }
$voice = New-Object -ComObject SAPI.SpVoice
$fmt = New-Object -ComObject SAPI.SpAudioFormat
$fmt.Type = 18  # 16 kHz 16-bit mono
foreach ($k in $want.Keys) {
  $tok = $null
  for ($i = 0; $i -lt $tokens.Count; $i++) {
    if ($tokens.Item($i).GetDescription() -like "*$($want[$k])*") { $tok = $tokens.Item($i) }
  }
  if ($null -eq $tok) { continue }
  $voice.Voice = $tok
  foreach ($rate in @(0, 3)) {
    $voice.Rate = $rate
    foreach ($row in Get-Content $Lines -Encoding UTF8) {
      $id, $text = $row -split "`t", 2
      $fs = New-Object -ComObject SAPI.SpFileStream
      $fs.Format = $fmt
      $fs.Open("$Out\${id}__${k}_r$rate.wav", 3, $false)
      $voice.AudioOutputStream = $fs
      [void]$voice.Speak($text)
      $fs.Close()
    }
  }
}
