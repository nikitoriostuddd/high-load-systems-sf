# Этап 1. Локальное окружение

Команды выполняются из корня проекта в PowerShell 7. В уже открытом терминале обновить PATH для текущего процесса можно так.

```powershell
$tools = Join-Path $env:LOCALAPPDATA 'HighloadTools'
$env:Path = "$tools;$tools\go\bin;$env:Path"
```

## Установка на этом компьютере

WinGet завис при обновлении каталога. Установка продолжена из официальных дистрибутивов Windows amd64. Перед установкой сверены SHA-256. Инструменты расположены в %LOCALAPPDATA%\HighloadTools и добавлены в PATH пользователя.

- [Go](https://go.dev/dl/) — архив go1.27.5.windows-amd64.zip, распакован в подкаталог go.
- [Minikube](https://storage.googleapis.com/minikube/releases/v1.39.0/minikube-windows-amd64.exe) — исполняемый файл minikube.exe.
- [Helm](https://get.helm.sh/helm-v3.19.4-windows-amd64.zip) — файл helm.exe из каталога windows-amd64.
- Locust работает в Docker. Отдельная установка Python в Windows не требуется.

## Наблюдения при первом запуске

1. Windows tar.exe пропустил два файла тестов Go с символом Þ в именах. Файлы восстановлены из проверенного ZIP через .NET. Проверены наличие и размеры файлов по 15 674 записям архива. Тест `go test hash/crc32` прошёл.
2. При инициализации Kubernetes наблюдались задержки дисковых операций, тайм-ауты etcd и временная недоступность системных ролей. Контроллер перезапустился автоматически. Менять права RBAC не потребовалось.
3. До запуска сетевого модуля часть pod ожидала назначения. Первые вызовы `kubectl top nodes` возвращали `Metrics API not available` во время загрузки образа metrics-server и до появления первой выборки.
4. Первоначальный поиск по регулярному выражению Helm не нашёл чартов. Фильтрация полного вывода `helm search repo` по первому столбцу подтвердила наличие всех трёх чартов.

## Команды первого запуска

```powershell
docker desktop start
docker info
docker run --rm hello-world
docker pull locustio/locust:2.37.14
helm repo add bitnami https://charts.bitnami.com/bitnami
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo add grafana https://grafana.github.io/helm-charts
minikube start --driver=docker --cpus=2 --memory=4096 --addons=metrics-server
```

## Повторная проверка

После перезагрузки запустить Docker Desktop и выполнить `minikube start -p minikube`, если кластер остановлен. Дождаться первой выборки metrics-server и проверить окружение.

```powershell
pwsh -NoProfile -File .\scripts\check-stage1.ps1
```

Скрипт перезаписывает checks.txt. Для остановки с сохранением профиля использовать `minikube stop -p minikube`.

## Журналы

- docker.txt и locust.txt — проверка Docker и загрузка образа генератора.
- minikube-start.txt — вывод создания кластера.
- charts.txt — доступные версии чартов в индексах Helm.
- dependencies.txt — доступ к модулям Go.
- checks.txt — версия и тест Go, состояние компонентов Kubernetes, использование CPU и памяти.
