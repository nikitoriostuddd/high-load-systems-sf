param([switch]$Test, [switch]$NoCache)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$env:Path = "$HOME\AppData\Local\HighloadTools\go\bin;$env:Path"
$name = 'highload-stage2-redis'
docker info --format '{{.ServerVersion}}'
if ($LASTEXITCODE) { throw 'Start Docker Desktop first.' }
$exists = docker ps -a --filter "name=^/$name$" --format '{{.Names}}'
if ($LASTEXITCODE) { throw 'Cannot list containers.' }
if ($exists -eq $name) {
    docker start $name | Out-Null
} else {
    docker run -d --name $name -p 127.0.0.1::6379 redis:7.4-alpine
}
if ($LASTEXITCODE) { throw 'Redis start failed.' }
$address = docker port $name 6379/tcp
if ($address -notmatch '^127\.0\.0\.1:[0-9]+$') { throw 'Expected a loopback Redis port.' }
$env:REDIS_ADDR = $address
$env:HTTP_ADDR = '127.0.0.1:8080'
$env:CACHE_TTL = if ($NoCache) { '0' } else { '1m' }
for ($i=0; $i -lt 30; $i++) {
    $pong = docker exec $name redis-cli ping
    if ($pong -eq 'PONG') { break }
    Start-Sleep -Seconds 1
}
if ($pong -ne 'PONG') { throw 'Redis is not ready.' }
if ($Test) {
    $env:TEST_REDIS_ADDR = $address
    go test -count=1 -v ./...
} else {
    go run .
}
exit $LASTEXITCODE
