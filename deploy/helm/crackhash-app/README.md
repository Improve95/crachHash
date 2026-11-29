# CrackHash: переход с kubectl apply на Helm

Этот чарт развёртывает один компонент CrackHash. Он устанавливается дважды:

| Release | Values | Namespace | Deployment / Service | NodePort |
|---|---|---|---|---|
| `manager-release` | `values-manager.yaml` | `imp-manager` | `manager` | `30080` |
| `worker-release` | `values-worker.yaml` | `imp-worker` | `worker` | `30081` |

Chart — пакет шаблонов Kubernetes. Values — параметры для их заполнения.
Release — конкретная установка чарта с историей обновлений. Поэтому имя релиза
`manager-release` отличается от имени Deployment `manager`.

## Структура

```text
crackhash-app/
├── Chart.yaml                 # Метаданные и версия чарта
├── values.yaml                # Общие значения по умолчанию
├── values-manager.yaml        # Параметры manager
├── values-worker.yaml         # Параметры worker
└── templates/
    ├── _helpers.tpl           # Общие метки и selector
    ├── deployment.yaml
    ├── service.yaml
    └── configmap.yaml
```

Всегда выбирайте один профиль приложения через `-f`. Общий `values.yaml` не
содержит имени и образа для самостоятельной установки. Профили устанавливайте
отдельными релизами: не передавайте оба файла одному вызову Helm.

Имена ресурсов взяты из `name` в профиле. Они намеренно совпадают с существующими
ресурсами и DNS-именами приложений. В одном namespace можно установить один такой
компонент с данным именем; для другой установки нужны другой namespace или имена
и настройки доступа.

## Что уже настроено

- В каждой установке создаются Deployment, Service и один ConfigMap.
- Selector сохранён: `app: manager` / `worker` и `env: test`.
- `containerPort` управляет портом контейнера и `SERVER_PORT` в ConfigMap.
- Service использует именованный `targetPort: http`.
- Обычные параметры находятся в `config.env`, файлы — в `config.files`.
- Файл manager подключается в `/app/config/clusterConfig.yaml` без `subPath`.
- `checksum/config` в шаблоне Pod запускает rollout при изменении ConfigMap.
- `existingSecret: manager-secrets` подключает существующий Secret через envFrom.
- Чарт не создаёт, не принимает во владение и не хранит значения этого Secret.
- Namespace выбирается через `-n`; в шаблонах Namespace не создаётся.
- Сохраняются текущие nodeSelector, ресурсы, health-check и NodePort.

ConfigMap можно добавить новые переменные через `config.env`. Не добавляйте туда
`SERVER_PORT`: он формируется из `containerPort`. Метки `app` и `env` зарезервированы
для selector; дополнительные метки задавайте в `podLabels`.

Helm не собирает образы. При `image.pullPolicy: Never` нужный образ необходимо
заранее импортировать в containerd всех нод, подходящих под nodeSelector.
Адреса MongoDB в профиле manager перенесены из текущего ConfigMap: отдельно
проверьте их доступность из Kubernetes, особенно если MongoDB работает в Compose.

## Локальная проверка

Все команды ниже выполняются из корня репозитория `crachHash` на Linux-машине
с Helm и настроенным kubectl. Для варианта перехода с `--take-ownership` нужен
Helm 3.17+ или Helm 4, поддерживающий этот флаг.

```bash
CHART=deploy/helm/crackhash-app

helm version --short
helm lint "$CHART" -f "$CHART/values-manager.yaml"
helm lint "$CHART" -f "$CHART/values-worker.yaml"

helm template manager-release "$CHART" -n imp-manager \
  -f "$CHART/values-manager.yaml" > manager-rendered.yaml

helm template worker-release "$CHART" -n imp-worker \
  -f "$CHART/values-worker.yaml" > worker-rendered.yaml
```

`lint` проверяет чарт, `template` выводит сформированные манифесты. Эти команды
не меняют кластер. Версии образов в профилях должны совпадать с подготовленными
образами и желаемой версией приложения.

## Передача существующих ресурсов под управление Helm

Первое применение требует проверки фактического состояния кластера.

```bash
helm list -a -n imp-manager
helm list -a -n imp-worker

kubectl -n imp-manager get deployment manager -o jsonpath='{.spec.selector.matchLabels}{"\n"}'
kubectl -n imp-worker get deployment worker -o jsonpath='{.spec.selector.matchLabels}{"\n"}'

kubectl -n imp-manager get deployment/manager service/manager configmap/manager-configmap -o yaml \
  > manager-before-helm.yaml
kubectl -n imp-worker get deployment/worker service/worker configmap/worker-configmap -o yaml \
  > worker-before-helm.yaml

kubectl -n imp-manager get secret manager-secrets
```

В текущих профилях selector manager равен `app=manager,env=test`, worker —
`app=worker,env=test`. Если в кластере сохранился `exercise=sprint1` или другой
selector, не запускайте переход с этими шаблонами: сначала адаптируйте selector
чарта к существующему. `--take-ownership` не разрешает изменение immutable-полей.

Проверьте metadata ресурсов в сохранённом YAML: если они уже принадлежат другому
Helm-релизу, не перехватывайте их автоматически. Используйте существующий релиз
или отдельно согласуйте его миграцию. Примеры ниже предназначены для ресурсов,
которые прежде создавались напрямую через kubectl, либо уже принадлежат указанному
целевому релизу.

Secret `manager-secrets` должен существовать именно в `imp-manager` и содержать
`MONGO_DB_USER` и `MONGO_DB_PASSWORD`. Его применяют отдельно. Не переносите значения
секретов в values. В новых namespace сначала создайте namespace и Secret.

Перед переходом отредактируйте профили так, чтобы они отражали желаемые параметры
работающих приложений. Первая установка может обновить Pod’ы из-за новых меток
и аннотации конфигурации.

Проверка существующим API без сохранения изменений:

```bash
kubectl apply --dry-run=server -f manager-rendered.yaml
kubectl apply --dry-run=server -f worker-rendered.yaml
```

Приём существующих ресурсов под управление Helm:

```bash
helm upgrade --install manager-release "$CHART" \
  -n imp-manager --create-namespace \
  -f "$CHART/values-manager.yaml" \
  --take-ownership --wait --timeout 5m

helm upgrade --install worker-release "$CHART" \
  -n imp-worker --create-namespace \
  -f "$CHART/values-worker.yaml" \
  --take-ownership --wait --timeout 5m
```

Флаг `--take-ownership` нужен для первого перехода ресурсов, у которых ещё нет
нужной Helm metadata. Он не гарантирует отсутствие rollout или изменений
приложения: Helm применяет описание из чарта. Удалять существующие Deployment,
Service и ConfigMap перед этим не требуется. Имена Service остаются прежними.

После перехода изменяйте эти ресурсы через values и `helm upgrade`. Старые
`deploy/cicd/apply.sh` и `kubectl apply` для них больше не используйте, иначе
состояние кластера разойдётся с описанием Helm-релиза. Скрипты сборки и импорта
образов остаются отдельным шагом.

## Последующие обновления

Измените values и примените тот же релиз без `--take-ownership`:

```bash
helm upgrade manager-release "$CHART" -n imp-manager \
  -f "$CHART/values-manager.yaml" --wait --timeout 5m
```

Пример обновления образа с переопределением версии:

```bash
helm upgrade manager-release "$CHART" -n imp-manager \
  -f "$CHART/values-manager.yaml" \
  --set-string image.tag=0.4.2 --wait --timeout 5m
```

Сначала соберите и импортируйте этот образ на worker-ноду. Затем сохраните новую
версию и в профиле, иначе следующий upgrade с прежним файлом вернёт старый тег.
В worker используйте его профиль и namespace.

Для обновления файла конфигурации измените
`config.files.clusterConfig.yaml` в профиле manager и выполните `helm upgrade`.
Контрольная сумма изменится, и новые Pod’ы прочитают файл при старте.

Изменение внешнего Secret не меняет checksum чарта и не обновляет env уже
работающих контейнеров. После изменения Secret выполните:

```bash
kubectl -n imp-manager rollout restart deployment/manager
kubectl -n imp-manager rollout status deployment/manager
```

## История, откат и проверка

```bash
helm history manager-release -n imp-manager
helm rollback manager-release 1 -n imp-manager --wait --timeout 5m

helm list -n imp-manager
helm list -n imp-worker
kubectl -n imp-manager get deployments,pods,services
kubectl -n imp-worker get deployments,pods,services

curl -i http://192.168.56.11:30080/manager/health
curl -i http://192.168.56.11:30081/worker/health
```

Откат выполняется к сохранённой ревизии релиза. Состояние до первого перехода
с kubectl не появляется в истории автоматически. Откат не восстанавливает внешний
Secret или данные MongoDB. Старый образ должен оставаться доступен на подходящих
нодах либо в registry.

Версия чарта (`Chart.yaml: version`), тег образа (`image.tag`) и номер ревизии
Helm — разные значения.

После приёма ресурсов в релиз `helm uninstall` удалит управляемые Deployment,
Service и ConfigMap, включая ранее созданные через kubectl. Внешний Secret и
namespace этим чартом не управляются и сохранятся.
