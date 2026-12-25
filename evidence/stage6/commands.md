# Воспроизведение этапа 6

PowerShell 7 из корня проекта. Требуется готовое окружение этапа 5, включая его локальный образ для исходного замера, Docker Desktop, Redis с Secret, metrics-server, контроллер Ingress и оба дашборда. Проверить контекст minikube. Команды обновляют только Deployment приложения. HPA и Helm-релизы сохраняются. Повторы пишут данные в новые каталоги. Для сравнения запускать последовательно без параллельной нагрузки на ПК.

```powershell
$env:PATH="$env:LOCALAPPDATA\HighloadTools;$env:LOCALAPPDATA\HighloadTools\go\bin;$env:PATH"
$id=Get-Date -Format yyyyMMdd-HHmmss
$d='evidence/stage6'
kubectl config current-context
pwsh -File scripts/forward-stage5.ps1
kubectl -n highload get deploy,hpa,pods
kubectl -n highload top pods
pwsh -File scripts/test-stage6.ps1 "$d/tests-$id.log"
```

Для исторического исходного замера начать с образа stage5 и двух готовых реплик. После уже выполненного этапа 6 можно пропустить этот блок и начать с диагностической сборки. Не применять заново service.yaml с тегом stage4.

```powershell
pwsh -File scripts/load-stage6.ps1 "base500-$id" 500 300
```

Для сравнения CPU и памяти использовать один маршрут, пять подов, одинаковые 30 с прогрева, 80 с измерений и 55 с профиля. HPA должен сам набрать пять реплик. Если масштаб разный, отметить это и повторить при стабильном числе подов. Для повторного наблюдения роста с двух подов дождаться автоматического снижения после предыдущей нагрузки. Установившийся режим может потребовать нескольких минут.

```powershell
pwsh -File scripts/image-stage6.ps1 stage6base evidence/stage6/source-before -Profile
pwsh -File scripts/load-stage6.ps1 "win1000-$id" 1000 75
pwsh -File scripts/load-stage6.ps1 "before1050-$id" 1050 80 -Internal -Profile
pwsh -File scripts/cache-stage6.ps1 "cache-before-$id" stage6base 1000 15
kubectl -n highload get hpa -w
# Завершить наблюдение Ctrl+C после возвращения к двум репликам.
pwsh -File scripts/image-stage6.ps1 -Profile
try {
    pwsh -File scripts/load-stage6.ps1 "final500-$id" 500 300 -Internal
    pwsh -File scripts/load-stage6.ps1 "after1050-$id" 1050 80 -Internal -Profile
} finally {
    pwsh -File scripts/image-stage6.ps1 -DeployOnly
}
pwsh -File scripts/cache-stage6.ps1 "cache-local-$id" stage6 1000 15 -LocalTTL 50ms
pwsh -File scripts/cache-stage6.ps1 "cache-redis-$id" stage6 1000 15
pwsh -File scripts/check-stage6.ps1 "$d/final-$id.txt"
node scripts/audit-stage6.cjs
pwsh -File scripts/distribution-stage6.ps1
pwsh -File scripts/profiles-stage6.ps1 -Suffix "-$id"
pwsh -File scripts/results-stage6.ps1
```

В каталоге каждого POST есть command.txt, конфигурация без содержимого Secret, временной ряд HPA, kubectl top, Redis INFO, события, запросы и ответы Prometheus. Для повторной выгрузки до истечения трёх суток выполнить `pwsh -File scripts/query-stage5.ps1 $dir` и `pwsh -File scripts/series-stage6.ps1 $dir`, где $dir указывает на каталог прогона. Повторная выгрузка заменяет только производные файлы в выбранном каталоге. Скрипт аудита пересчитывает общие post.csv и cache.csv из сырых данных.

Для снимков нужны локальные Chrome, Node и Playwright. В отдельном терминале во время нагрузки после масштабирования или по сохранённому диапазону выполнить команды ниже. Указать свободные номера. Для графиков резервируются два последовательных номера. Скрипт не заменяет существующие PNG.

```powershell
$env:NODE_PATH="$HOME/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules"
node scripts/screens-stage6.cjs $dir 50 grafana
node scripts/screens-stage6.cjs $dir 52 locust locust.log
node scripts/screens-stage6.cjs evidence/stage6 53 cache cache.csv
```

Отдельные снимки журналов и таблиц сделаны в Chrome из текстовых файлов с помощью textContent. Это представление сохранённого вывода, без веб-интерфейса Locust. Снимки Grafana получены с живого сервера по абсолютному диапазону времени. Время на графиках московское, сырые метки UTC.
