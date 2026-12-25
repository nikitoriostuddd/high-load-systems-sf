$ErrorActionPreference='Stop'
Set-Location "$PSScriptRoot/../evidence/stage6"
$rows=foreach($dir in Get-ChildItem -Directory){
 if(!(Test-Path "$dir/series.csv")){continue}
 $start=([DateTimeOffset](Get-Content "$dir/before.json" -Raw | ConvertFrom-Json).time).ToUnixTimeSeconds()
 $pods=Import-Csv "$dir/series.csv" | Where-Object query -like 'stream_events*' | Group-Object pod
 foreach($pod in $pods){
  $baseline=$pod.Group | Where-Object {[long]$_.unix -le $start} | Select-Object -Last 1
  $n=[long]$pod.Group[-1].value-[long]$baseline.value
  if($n -gt 0){[pscustomobject]@{run=$dir.Name;pod=$pod.Name;baseline=[long]$baseline.value;last=[long]$pod.Group[-1].value;delta=$n}}
 }
}
$rows | Export-Csv distribution.csv -NoTypeInformation
$rows | Group-Object run | ForEach-Object {"$($_.Name): $(($_.Group | Measure-Object delta -Sum).Sum)"}
