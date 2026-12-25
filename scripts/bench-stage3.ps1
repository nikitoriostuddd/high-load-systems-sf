param([string]$Target = 'http://host.docker.internal:8080')
$ErrorActionPreference='Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$out = "$PWD\evidence\stage3"
New-Item -ItemType Directory -Force $out | Out-Null
if(Test-Path "$out\summary.json"){throw "Archive the previous stage3 results before rerunning."}
$env:Path="$HOME\AppData\Local\HighloadTools\go\bin;$env:Path"
$env:QUALITY_CSV="$out\synthetic.csv"
go test -count=1 -run '^TestSynthetic$' -v . 2>&1 | Tee-Object "$out\quality.txt"
if($LASTEXITCODE){throw 'Quality test failed'}
docker run --rm --name highload-bench-500 --mount "type=bind,source=$PWD\bench,target=/bench,readonly" --mount "type=bind,source=$out,target=/out" -e "TARGET=$Target" --entrypoint python locustio/locust:2.37.14 /bench/load.py 500 300 2>&1 | Tee-Object "$out\locust.log"
if($LASTEXITCODE){throw 'Load test failed'}
docker run --rm --mount "type=bind,source=$PWD\bench,target=/project/bench,readonly" --mount "type=bind,source=$out,target=/project/evidence/stage3,readonly" --entrypoint python locustio/locust:2.37.14 /project/bench/audit.py 2>&1 | Tee-Object "$out\audit.txt"
exit $LASTEXITCODE
