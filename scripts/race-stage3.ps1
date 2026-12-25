Set-Location (Join-Path $PSScriptRoot '..')
$out="$PWD\evidence\stage3"
$port=(docker port highload-stage2-redis 6379/tcp).Split(':')[-1]
docker run --rm --name highload-race --cpus=3 --mount "type=bind,source=$PWD,target=/project,readonly" -w /project -e "TEST_REDIS_ADDR=host.docker.internal:$port" golang:1.27.5-alpine sh -ec 'apk add --no-cache gcc musl-dev >/tmp/setup.log; go version; CGO_ENABLED=1 go test -p 3 -race -v -count=1 ./...' 2>&1 | Tee-Object "$out\race-full.log"
$rc=$LASTEXITCODE
Get-Content "$out\race-full.log" | Where-Object {$_ -notlike 'go: downloading*'} | Set-Content "$out\race.txt"
exit $rc
