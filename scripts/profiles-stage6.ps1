param([string]$Suffix='')
$ErrorActionPreference='Stop'
Set-Location "$PSScriptRoot/../evidence/stage6"
$rows=foreach($name in "before1050$Suffix","after1050$Suffix"){
 $pod=Get-Content "$name/profile-pod.txt"
 $start=([DateTimeOffset](Get-Content "$name/profile.log")[0]).ToUnixTimeSeconds()
 $series=Import-Csv "$name/series.csv"
 $points=$series | Where-Object {$_.pod -eq $pod -and $_.query -like 'stream_events*'}
 $a=$points | Sort-Object {[Math]::Abs([long]$_.unix-$start)} | Select-Object -First 1
 $b=$points | Sort-Object {[Math]::Abs([long]$_.unix-$start-55)} | Select-Object -First 1
 function Get-ProfileTotal($path){
  $v=Get-Content $path -Raw
  if($v -match 'of ([0-9.]+)(MB|kB) total'){
   if($Matches[2] -eq 'MB'){return [double]$Matches[1]*1024}
   return [double]$Matches[1]
  }
  throw $path
 }
 $alloc=Get-ProfileTotal "$name/alloc.txt"
 $heap=Get-ProfileTotal "$name/heap.txt"
 $cpu=Get-Content "$name/cpu.txt" -Raw
 if($cpu -notmatch 'Total samples = ([0-9.]+)s'){throw $name}
 $samples=[double]$Matches[1]
 $events=[long]$b.value-[long]$a.value
 [pscustomobject]@{
  run=$name;pod=$pod;from=$a.unix;to=$b.unix;events55=$events;cpu_s=$samples
  cpu_us_per_event=[math]::Round(1e6*$samples/$events,2)
  heap_KiB=$heap;alloc_MiB=$alloc/1024;events_lifetime=$b.value
  alloc_KiB_per_event=[math]::Round($alloc/[double]$b.value,2)
 }
}
$rows | Export-Csv "profiles$Suffix.csv" -NoTypeInformation
$rows | Format-List | Out-String | Tee-Object "profiles$Suffix.txt"
