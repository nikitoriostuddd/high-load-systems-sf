param([string]$Log='evidence/stage6/tests.log')
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
Set-Location "$PSScriptRoot/.."
if(Test-Path $Log){throw 'Use a new log path'}
$env:PATH="$env:LOCALAPPDATA\HighloadTools\go\bin;$env:PATH"
$id=docker run -d -p 127.0.0.1::6379 redis:7.4-alpine
try{
 $env:EMPTY_DISPOSABLE_REDIS=docker port $id 6379/tcp
 $env:TEST_REDIS_ADDR=$env:EMPTY_DISPOSABLE_REDIS
 go test -count=1 -v ./... 2>&1 | Tee-Object $Log
 go vet ./...
} finally {
 docker rm -f $id
}
