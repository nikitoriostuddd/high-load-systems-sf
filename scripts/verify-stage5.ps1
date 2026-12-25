$ErrorActionPreference='Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$dir=Join-Path $PWD ("evidence/stage5/run-"+(Get-Date -Format yyyyMMdd-HHmmss))
New-Item -ItemType Directory $dir | Out-Null
"Results: $dir"
$p='http://127.0.0.1:19090/api/v1'
$am='http://127.0.0.1:19093/api/v2/alerts'
function Get-PromData($expr){
    (Invoke-RestMethod "$p/query?query=$([uri]::EscapeDataString($expr))" -TimeoutSec 12).data.result
}
function Save-State($name){
    $rule=(Invoke-RestMethod "$p/rules?type=alert").data.groups.rules | Where-Object name -eq StreamAnomaliesHigh
    $alerts=@(Invoke-RestMethod $am | ForEach-Object { $_ } | Where-Object {$_.labels.alertname -eq 'StreamAnomaliesHigh'})
    $value=(Get-PromData 'floor(sum(increase(stream_anomalies_total{job="go-service",namespace="highload"}[1m])))').value[1]
    $state=[ordered]@{time=(Get-Date -Format o);estimate=$value;rule=$rule;alertmanager=$alerts}
    $state | ConvertTo-Json -Depth 12 | Set-Content "$dir/$name.json"
    "$($state.time) $name estimate=$value rule=$($rule.state) AM=$($alerts.Count)" | Tee-Object "$dir/timeline.txt" -Append | Out-Host
    if($rule.health -ne 'ok'){throw 'Rule unhealthy'}
    if($rule.state -eq 'firing' -and $alerts.Count -and $alerts[0].receivers.name -contains 'local'){return 'active'}
    if($rule.state -eq 'inactive' -and !$alerts.Count){return 'clear'}
    return 'transition'
}
$targets=(Invoke-RestMethod "$p/targets?state=active").data.activeTargets
$targets | Select-Object labels,scrapeUrl,lastScrape,health,lastError | ConvertTo-Json -Depth 6 | Set-Content "$dir/targets.json"
$pods=@($targets | Where-Object {$_.labels.job -eq 'go-service'})
$ready=kubectl --context=minikube -n highload get deploy go-service -o jsonpath='{.status.readyReplicas}'
if($pods.Count -ne [int]$ready -or ($pods.labels.pod | Sort-Object -Unique).Count -ne $pods.Count -or $pods.health -contains 'down' -or @(Get-PromData 'stream_forecasts_total{job="go-service"}').Count -ne $pods.Count){throw 'Check targets and image'}
$counterQuery='{job="go-service",__name__=~"stream_(events|requests|anomalies|cache_reads|forecasts|forecast_rps_sum)_total"}'
Get-PromData $counterQuery | ConvertTo-Json -Depth 6 | Set-Content "$dir/initial-counters.json"
if((Save-State before) -ne 'clear'){throw 'Wait until previous alert clears'}
$client=[Net.Http.HttpClient]::new()
$client.Timeout=[TimeSpan]::FromSeconds(10)
$url='http://127.0.0.1:18080/analyze'
$prefix='mon_'+[guid]::NewGuid().ToString('N')
try {
    foreach($n in 1..10){
        $id="${prefix}_$n"
        $base=400+20*$n
        $event=@{device_id=$id;cpu=30;timestamp=[datetime]::UtcNow.ToString('o');rps=$base}
        foreach($i in 1..51){
            if($i -eq 51){$event.rps+=350}
            $body=[Net.Http.StringContent]::new(($event|ConvertTo-Json -Compress),[Text.Encoding]::UTF8,'application/json')
            $res=$client.PostAsync($url,$body).GetAwaiter().GetResult()
            $raw=$res.EnsureSuccessStatusCode().Content.ReadAsStringAsync().GetAwaiter().GetResult().Trim()
            $data=$raw | ConvertFrom-Json
            $res.Dispose()
            $body.Dispose()
            if($data.baseline_samples -ne $i-1 -or ($i -lt 51 -and $null -ne $data.forecast_rps)){throw "Warmup failed $id $i"}
        }
        if(!$data.anomaly -or $data.forecast_rps -ne $base){throw 'Prediction mismatch'}
        $read=$client.GetAsync("$url`?device_id=$id").GetAwaiter().GetResult()
        if(($read.Headers.GetValues('X-Cache') -join '') -ne 'HIT' -or $read.Content.ReadAsStringAsync().Result.Trim() -ne $raw){throw 'Cache mismatch'}
        $read.Dispose()
        $extra=$client.GetAsync("$url`?device_id=$id").GetAwaiter().GetResult()
        if(($extra.Headers.GetValues('X-Cache') -join '') -ne 'HIT'){throw 'Second read missed'}
        $extra.Dispose()
        "51 POST 200, 2 GET HIT $raw" | Tee-Object "$dir/traffic.txt" -Append
        if($n -eq 5){
            Start-Sleep 12
            if((Save-State five) -ne 'clear'){throw 'Unexpected alert at five'}
        }
        Start-Sleep -Milliseconds 650
    }
} finally {$client.Dispose()}
foreach($i in 1..12){
    Start-Sleep 2
    if((Save-State firing) -eq 'active'){break}
}
if($i -eq 12 -and (Save-State firing) -ne 'active'){throw 'Delivery failed'}
Start-Sleep 7
Get-PromData $counterQuery | ConvertTo-Json -Depth 6 | Set-Content "$dir/counters.json"
foreach($i in 1..30){
    Start-Sleep 4
    if((Save-State checking) -eq 'clear'){break}
}
if((Save-State resolved) -ne 'clear'){throw 'Alert still firing'}
