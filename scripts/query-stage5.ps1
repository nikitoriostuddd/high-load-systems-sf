param([Parameter(Mandatory)][string]$Directory)
$ErrorActionPreference='Stop'
$start=[DateTimeOffset](Get-Content "$Directory/before.json" -Raw | ConvertFrom-Json).time
$end=[DateTimeOffset](Get-Content "$Directory/resolved.json" -Raw | ConvertFrom-Json).time
$from=[long]([Math]::Floor($start.ToUnixTimeSeconds()/5)*5)-60
$to=[long]([Math]::Floor($end.ToUnixTimeSeconds()/5)*5)+10
$grafana='http://127.0.0.1:13000'
$results=foreach($uid in 'go-http','go-stream'){
    $dashboard=(Invoke-RestMethod "$grafana/api/dashboards/uid/$uid").dashboard
    "$grafana/d/$uid/view?from=${from}000&to=${to}000" | Set-Content "$Directory/$uid.url.txt"
    foreach($panel in $dashboard.panels){
        foreach($q in $panel.targets){
            $url="$grafana/api/datasources/proxy/uid/stream-prom/api/v1/query_range?start=$from&end=$to&step=5&query="+[uri]::EscapeDataString($q.expr)
            $series=(Invoke-RestMethod $url).data.result
            $points=@(foreach($row in $series){foreach($v in $row.values){if($v[1] -notmatch 'NaN|Inf'){[double]$v[1]}}})
            if(!$points.Count){throw "No samples: $($q.expr)"}
            [ordered]@{uid=$uid;panel=$panel.title;legend=$q.legendFormat;query=$q.expr;points=$points.Count;max=($points|Measure-Object -Maximum).Maximum;series=$series}
        }
    }
}
$results | ConvertTo-Json -Depth 10 | Set-Content "$Directory/queries.json"
$results | ForEach-Object {[pscustomobject]$_} | Format-Table panel,legend,points,@{n='Max (latency in s)';e={'{0:0.######}' -f $_.max}} -AutoSize | Out-String -Width 180 | Tee-Object "$Directory/summary.txt"
