param([string]$Name,[string]$Tag,[int]$Rate=1000,[int]$Seconds=20,[string]$Order='BYPASS HIT HIT BYPASS',[string]$LocalTTL='0')
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
Set-Location "$PSScriptRoot/.."
$d=(New-Item -ItemType Directory "evidence/stage6/$Name").FullName
"pwsh -File scripts/cache-stage6.ps1 $Name $Tag $Rate $Seconds '$Order' $LocalTTL" > "$d/command.txt"
$redis="cache6-$PID"
$ids=@()
try{
 $ids+=docker run -d --name $redis --network none redis:7.4-alpine redis-server --save '' --maxmemory 128mb --maxmemory-policy noeviction
 $net="container:$redis"
 foreach($pair in '8081 10m','8082 0'){
  $port,$ttl=$pair.Split(' ')
  $ids+=docker run -d --network $net -e "HTTP_ADDR=127.0.0.1:$port" -e "CACHE_TTL=$ttl" -e "LOCAL_TTL=$LocalTTL" -e GOMAXPROCS=2 "go-service:$Tag"
 }
 Start-Sleep 2
 $modes=$Order.Split(' ')
 docker run --rm --network $net --mount "type=bind,source=$PWD\bench,target=/bench,readonly" --mount "type=bind,source=$d,target=/out" --entrypoint python locustio/locust:2.37.14 /bench/cache.py $Rate $Seconds @modes 2>&1 | Tee-Object "$d/cache.log"
} finally {
 foreach($id in $ids){docker logs $id 2>&1 > "$d/$id.log"}
 if($ids.Count){docker rm -f @ids}
}
