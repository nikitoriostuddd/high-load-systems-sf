$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
Set-Location "$PSScriptRoot/.."
node scripts/audit-stage6.cjs | Tee-Object evidence/stage6/audit.log
Set-Location evidence/stage6
& {
 'POST /analyze   |   Locust   |   successful responses, ms'
 Import-Csv post.csv | Select-Object run,success,errors,rps,p50,p95,p99,ready_ok,ready_total | Format-Table -AutoSize
 'GET /analyze    |   Locust   |   pooled samples, ms'
 Import-Csv cache.csv | Format-Table -AutoSize
 'Go pprof        |   1050 POST/s   |   55 s CPU profile, heap after GC'
 Import-Csv profiles.csv | Select-Object run,events55,cpu_s,cpu_us_per_event,heap_KiB,alloc_KiB_per_event | Format-Table -AutoSize
} | Out-String -Width 125 | Tee-Object comparison.txt
