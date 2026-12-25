param([string]$Only='*')
$ErrorActionPreference='Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$dir=Join-Path $PWD 'evidence/screenshots'
New-Item -ItemType Directory -Force $dir | Out-Null
$chrome='C:\Program Files\Google\Chrome\Application\chrome.exe'
$profile=Join-Path $env:TEMP ("go-log-viewer-"+[guid]::NewGuid().ToString('N'))
function Save-LogView($slug,$title,$source,$first,$last){
    if($slug -notlike $Only){return}
    $lines=Get-Content -Encoding utf8 -LiteralPath "evidence/$source"
    $end=[Math]::Min($last,$lines.Count)
    $log=$lines[($first-1)..($end-1)] -join "`n"
    $body=[System.Net.WebUtility]::HtmlEncode($log.TrimEnd())
    $html=@"
<!doctype html><meta charset="utf-8"><title>$title</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#101b2d;color:#eef6fa;padding:32px 42px;font:20px 'Segoe UI',sans-serif}
header{color:#69decb;font-weight:600;letter-spacing:1px}h1{font-size:32px;margin:6px 0 20px}
pre{margin:0;white-space:pre-wrap;overflow-wrap:anywhere;tab-size:4;font:20px/1.42 Consolas,monospace;border-top:1px solid #53667c;padding-top:18px}
</style><header>evidence/$source &nbsp; · &nbsp; строки $first–$end</header><h1>$title</h1><pre>$body</pre>
"@
    $view=Join-Path $dir "$slug.html"
    Set-Content -Encoding utf8 -LiteralPath $view -Value $html
    $height=190
    foreach($line in ($log.TrimEnd() -split "`n")){$height+=29*[Math]::Max(1.0,[math]::Ceiling(($line -replace "`t",'    ').Length/112.0))}
    $url=[uri]::new($view).AbsoluteUri
    $result=Join-Path $dir "$slug.png"
    & $chrome --headless=new --disable-gpu --no-first-run --no-default-browser-check --disable-background-networking "--user-data-dir=$profile" "--window-size=1360,$height" "--screenshot=$result" $url 2>&1 | Out-Null
    if(!(Test-Path $result)){throw "No browser capture for $view"}
    Get-Item $result | Select-Object Name,Length
}
Save-LogView '01-tools' 'Версии инструментов и репозитории Helm' 'stage1/checks.txt' 1 18
Save-LogView '02-minikube' 'Состояние Minikube и контекст Kubernetes' 'stage1/checks.txt' 19 35
Save-LogView '03-pods' 'Системные компоненты Kubernetes' 'stage1/checks.txt' 39 51
Save-LogView '04-metrics' 'Потребление CPU и памяти в Minikube' 'stage1/checks.txt' 52 65
Save-LogView '05-tests' 'Тесты HTTP API и общего окна Redis' 'stage2/tests.txt' 1 100
Save-LogView '06-http' 'Прогрев окна, скачок RPS и ответ из кэша' 'stage2/http.txt' 1 100
Save-LogView '07-quality' 'Прогноз и обнаружение аномалий' 'stage3/quality.txt' 1 100
Save-LogView '08-locust' 'Пятиминутный прогон Locust' 'stage3/locust.log' 1 11
Save-LogView '09-result' 'Пропускная способность, задержки и доступность' 'stage3/summary.json' 1 100
Save-LogView '10-audit' 'Независимая проверка данных и задержки по минутам' 'stage3/audit.txt' 1 100
$race = 'evidence/stage3/race.txt'
if(Test-Path $race){
    $start=(Select-String -Path $race -Pattern '^go version go' | Select-Object -First 1).LineNumber
    if($start){Save-LogView '11-race' 'Проверка гонок в Linux с Redis' 'stage3/race.txt' $start 100}
}
if(Test-Path 'evidence/stage4/hpa.txt'){
    Save-LogView '12-image' 'Сборка Linux-образа и загрузка в Minikube' 'stage4/container.txt' 1 60
    Save-LogView '13-redis' 'Redis в Kubernetes и постоянное хранилище' 'stage4/redis.txt' 1 60
    Save-LogView '14-workloads' 'Реплики Go, Redis и внутренние сервисы' 'stage4/workloads.txt' 1 60
    Save-LogView '15-ingress' 'Маршруты NGINX Ingress' 'stage4/routing.txt' 1 60
    Save-LogView '16-http' 'Проверка API и общего кэша через NGINX' 'stage4/http.txt' 1 60
    Save-LogView '17-hpa' 'Автомасштабирование по CPU и метрики подов' 'stage4/hpa.txt' 1 15
    if(Test-Path 'evidence/stage4/scale/summary.json'){
        Save-LogView '18-scaling' 'Решения HPA и готовые реплики Go' 'stage4/scale/timeline.txt' 1 60
        Save-LogView '19-load' 'Проверка HPA через NGINX Ingress' 'stage4/scale/summary.json' 1 60
        Save-LogView '20-replicas' 'Пять готовых реплик и события масштабирования' 'stage4/scale/ready.txt' 1 60
        if(Test-Path 'evidence/stage4/scale/recovery.txt'){
            Save-LogView '21-recovery' 'Возврат к двум репликам после нагрузки' 'stage4/scale/recovery.txt' 1 60
        }
    }
}
