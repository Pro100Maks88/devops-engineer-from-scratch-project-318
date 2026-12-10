# Доска объявлений (Observability)

[![hexlet-check](https://github.com/Pro100Maks88/devops-engineer-from-scratch-project-318/actions/workflows/hexlet-check.yml/badge.svg)](https://github.com/Pro100Maks88/devops-engineer-from-scratch-project-318/actions/workflows/hexlet-check.yml)

Автоматизация раскатывания контейнеризированного приложения на сервер в облаке.

Учебный проект Хекслета: https://ru.hexlet.io/programs/devops-engineer-from-scratch
Как это должно работать: https://asciinema.org/a/v4evn7XjCdou7Yh71IG0ljb0W

## Стек

- **Java / Spring Boot** — приложение «доска объявлений» (REST API)
- **Docker** — контейнеризация приложения
- **Ansible** — автоматизация настройки и деплоя
- **Nginx** — обратный прокси (весь трафик приложения), Basic-аутентификация, JSON-логи
- **Make** — интерфейс для запуска задач
- **Yandex Cloud** — инфраструктура (ВМ, Managed PostgreSQL, Object Storage)
- **Prometheus** — сервер наблюдаемости: сбор метрик с приложения, Node Exporter и Nginx Exporter
- **Grafana** — дашборды (HTTP-трафик, JVM, системные ресурсы, Nginx) и алертинг с email-уведомлениями
- **Loki** — централизованное хранилище логов (приложение и Nginx)
- **Promtail** — агент сбора логов: чтение логов Nginx и контейнеров Docker, парсинг JSON, проставление лейблов

## Инфраструктура

| Компонент | Адрес / Данные |
| :--- | :--- |
| Сервер (ВМ Yandex Cloud) | `130.193.58.173` |
| Приложение (API, Swagger UI, через Nginx) | `http://130.193.58.173` (порт 8080 контейнера — только loopback) |
| Health-check (через Nginx, Basic Auth) | `http://130.193.58.173/actuator/health` |
| Метрики Prometheus (через Nginx) | `http://130.193.58.173/actuator/prometheus` — только из подсети мониторинга, снаружи 403 |
| PostgreSQL | `rc1d-fnumjpmf6ujptcks.mdb.yandexcloud.net:6432`, база `bulletin` |
| Object Storage | бакет `bulletin-storage` |
| ВМ мониторинга (Yandex Cloud) | `51.250.39.118` |
| Prometheus UI | `http://51.250.39.118:9090` |
| Grafana | `http://51.250.39.118:3000` |
| Loki API | `10.130.0.19:3100` (приватная подсеть, наружу не открыт) |

## Развёртывание с нуля

Пошаговая инструкция для проверки стенда с чистого листа.

### 1. Подготовка инфраструктуры (Yandex Cloud)

1. Создайте две ВМ с Ubuntu 22.04 в **одной подсети** (Prometheus скрейпит
   экспортеры и приложение по приватным адресам `10.130.0.x`):
   - `observability` — ВМ приложения (публичный IP `130.193.58.173`);
   - `observability2` — ВМ мониторинга (публичный IP `51.250.39.118`).
   Откройте входящие порты: `22` (SSH), `80` — на ВМ приложения;
   `22`, `3000`, `9090` — на ВМ мониторинга. Порт `8080` наружу не открывается:
   контейнер приложения привязан к `127.0.0.1`, трафик идёт только через Nginx.
2. Создайте Managed PostgreSQL (база `bulletin`) и бакет Object Storage
   (`bulletin-storage`), выпишите их реквизиты — они понадобятся для `.env`.

### 2. SSH-ключи

```bash
ssh-keygen -t ed25519 -C "devops-project"
```

Публичный ключ добавьте в метаданные обеих ВМ, путь к приватному пропишите
в `ansible/inventory.ini`:

```ini
130.193.58.173 ansible_user=golovinmd ansible_ssh_private_key_file=<путь-к-ключу>
51.250.39.118 ansible_user=maxim ansible_ssh_private_key_file=<путь-к-ключу>
```

### 3. Fork и клон репозитория

Сделайте форк репозитория и склонируйте его:

```bash
git clone https://github.com/<ваш-логин>/devops-engineer-from-scratch-project-318.git
cd devops-engineer-from-scratch-project-318
```

Дальше все команды выполняются из корня проекта.

### 4. Зависимости Ansible

Внешние зависимости объявлены в `requirements.yml` (в корне проекта): роль
`geerlingguy.docker` (ставит Docker на обе ВМ) и коллекция
`prometheus.prometheus` (из неё используется роль `node_exporter` для
системных метрик). Установить их нужно один раз перед первым деплоем:

```bash
make deps        # установка роли geerlingguy.docker и коллекций из requirements.yml
```

(или вручную: `ansible-galaxy install -r requirements.yml -p ansible/roles`
для ролей и `ansible-galaxy collection install -r requirements.yml` для
коллекций). Роль устанавливается в `ansible/roles/`, коллекции — в стандартный
каталог Ansible.

### 5. Переменные окружения

Секреты и параметры стенда хранятся в одном месте — локальном файле
`ansible/.env`. Создайте его и заполните значениями вашего окружения:

| Переменная | Назначение |
| :--- | :--- |
| `METRICS_USER`, `METRICS_PASSWORD` | Basic-аутентификация actuator-эндпоинтов (Nginx `.htpasswd`) |
| `GRAFANA_ADMIN_USER`, `GRAFANA_ADMIN_PASSWORD` | Логин и пароль администратора Grafana |
| `GF_SMTP_HOST`, `SMTP_USER`, `SMTP_PASSWORD`, `SMTP_FROM_ADDRESS` | SMTP для алертинга (пароль **приложения** Яндекс Почты, не основной пароль) |
| Секреты БД (`DB_*`) | Подключение приложения к Managed PostgreSQL |
| Секреты S3 (`STORAGE_S3_*`) | Доступ к Object Storage |

Файл `ansible/.env` не попадает в репозиторий (см. `.gitignore`) — он нужен
только на машине, с которой выполняется деплой. Ansible и Makefile подгружают
его автоматически при запуске `make deploy` / `make monitoring`.

### 6. Запуск

```bash
make deps        # установка внешних ролей и коллекций (один раз)
make ping        # проверка доступности обеих ВМ
make deploy      # деплой приложения (Nginx, Docker, экспортеры)
make monitoring  # деплой стека мониторинга (Prometheus, Grafana, Loki, Promtail)
make smoke       # smoke-тест стенда (8 проверок)
```

### 7. Проверка

- `make smoke` — все проверки должны вернуть OK (API и Swagger через Nginx,
  метрики закрыты извне, порт 8080 недоступен, health, Prometheus, Grafana);
- таргеты Prometheus: `http://51.250.39.118:9090/targets` — все четыре
  таргета (`prometheus`, `node_exporter`, `spring_actuator`, `nginx`) в статусе **UP**;
- Grafana: `http://51.250.39.118:3000` — четыре дашборда с данными;
- алертинг: раздел «Как проверить работу алертинга» ниже.

## Обратный прокси и защита эндпоинтов

Приложение недоступно напрямую: порт `8080` контейнера привязан к `127.0.0.1`
и наружу не отвечает. Весь трафик (API, Swagger UI) проходит через **Nginx**
(порт 80). Management-порт `9090` также слушает только `127.0.0.1`.

Настройка actuator-эндпоинтов в Nginx:

- `location = /actuator/prometheus` — **без аутентификации, но ограничен
  приватной подсетью мониторинга**: `allow 10.130.0.0/24; deny all;`.
  Prometheus скрейпит метрики по приватному адресу ВМ приложения
  (`http://10.130.0.15/actuator/prometheus`). Снаружи эндпоинт отдаёт **403** —
  это та же схема, что у stub_status для nginx-exporter;
- `location /actuator/` — весь остальной actuator (`health`, `env`, `threaddump` и
  прочее) защищён Basic-аутентификацией (`auth_basic`), логин и пароль задаются
  в `ansible/.env` и разворачиваются в `.htpasswd-metrics` во время деплоя.

Проверка эндпоинтов:

```bash
set -a && . ./ansible/.env && set +a

# Метрики снаружи — закрыты (allow-лист по подсети мониторинга)
curl -s -o /dev/null -w "%{http_code}\n" http://130.193.58.173/actuator/prometheus
# Ожидается: 403

# Метрики из подсети мониторинга (выполнить на ВМ observability2) — скрейп проходит
curl -s -o /dev/null -w "%{http_code}\n" http://10.130.0.15/actuator/prometheus
# Ожидается: 200

# Приложение напрямую — порт 8080 привязан к loopback, соединение не устанавливается
curl -m 5 http://130.193.58.173:8080/api/bulletins
# Ожидается: ошибка соединения (connection refused)

# Health — под паролем: без него 401, с ним 200
curl -s -o /dev/null -w "%{http_code}\n" http://130.193.58.173/actuator/health
# Ожидается: 401
curl -s -u "${METRICS_USER}:${METRICS_PASSWORD}" http://130.193.58.173/actuator/health
# Ожидается: {"groups":["liveness","readiness"],"status":"UP"}
```

Все обращения через Nginx логируются в JSON-формате
(`/var/log/nginx/metrics_access.log`): время, IP, статус, upstream и время ответа.
Поскольку весь трафик приложения идёт через Nginx, лог охватывает все запросы
(API, Swagger, actuator), а не только management-эндпоинты. Это удобно для
разбора инцидентов и для централизованного сбора логов (Loki).

Пример записи в логе:

```json
{"time":"2026-11-25T13:36:20+00:00","remote_addr":"37.128.243.198","request":"GET /actuator/prometheus HTTP/1.1","status":200,"body_bytes_sent":21632,"upstream_addr":"127.0.0.1:9090","upstream_response_time":"0.054","http_user_agent":"curl/8.9.1"}
```

## Метрики для Prometheus

Метрики поступают из трёх источников:

- **Spring Boot Actuator** (Micrometer) — эндпоинт `/actuator/prometheus` за Nginx
  (скрейп из приватной подсети мониторинга);
- **node_exporter** — системные метрики ВМ (устанавливается ролью `node_exporter`
  из коллекции `prometheus.prometheus`, см. `ansible/deploy.yml`);
- **nginx-prometheus-exporter** — метрики Nginx (роль `nginx-exporter` в Ansible),
  см. раздел [Nginx Prometheus Exporter](#nginx-prometheus-exporter).

Обязательные категории метрик по заданию: **CPU load, память, диски, сеть,
процессы, системные сервисы** — они покрыты метриками `node_exporter` ниже;
метрики приложения отражают работу JVM, HTTP и пула соединений с БД.

## Сервер наблюдаемости (Prometheus)

Prometheus развёрнут на отдельной ВМ (группа `monitoring` в inventory) через Docker
и Ansible. Контейнер изолирован в Docker-сети `monitoring` — она же связывает
Prometheus, Grafana и Loki. Для конфигов и данных выделены отдельные
volumes, поэтому при пересоздании контейнера история метрик сохраняется.

Сбор метрик организован так:

- `node_exporter` (на ВМ приложения) — скрейпится по приватной подсети;
- Spring Actuator — скрейпится через Nginx по приватному адресу ВМ
  (`10.130.0.15:80`); location `/actuator/prometheus` ограничен allow-листом
  подсети мониторинга, management-порт 9090 наружу не открыт, весь остальной
  actuator закрыт Basic-аутентификацией;
- `nginx-exporter` (на ВМ приложения) — скрейпится по приватной подсети на порту 9113;
- таргеты описаны переменными Ansible (`group_vars/monitoring.yml`) и рендерятся
  в `prometheus.yml` из шаблона Jinja2 — новые экспортеры добавляются правкой
  vars, без редактирования шаблона.

Пароль для защищённых эндпоинтов берётся из `ansible/.env`
(`METRICS_USER`, `METRICS_PASSWORD`).

### Деплой и повторный запуск

```bash
make monitoring   # раскатка/обновление Prometheus, Grafana, Loki и Promtail
```

### Проверка таргетов (up == 1)

```bash
curl -s http://51.250.39.118:9090/api/v1/targets | python3 -m json.tool \
  | grep -E '"job"|"health"|"lastError"'
# Ожидается: prometheus, node_exporter, spring_actuator, nginx — все "health": "up", lastError пуст
```

Или через UI: откройте `http://51.250.39.118:9090/targets` — все четыре таргета
(`prometheus`, `node_exporter`, `spring_actuator`, `nginx`) должны быть в статусе **UP**.

### Метрики приложения (Spring Boot / Micrometer)

| Метрика | Тип | Описание | Зачем отслеживать |
| :--- | :--- | :--- | :--- |
| `process_uptime_seconds` | Gauge | Время работы процесса с момента старта | Детект рестартов и крашей: сброс значения — признак перезапуска сервиса |
| `http_server_requests_seconds_count` | Counter | Количество HTTP-запросов (с тегами `uri`, `method`, `status`) | Базовый трафик-метрик; рост 5xx — сигнал о деградации |
| `http_server_requests_seconds_sum` | Counter | Суммарное время ответов на HTTP-запросы | Вместе с `_count` даёт среднюю latency: `_sum / _count` |
| `http_server_requests_seconds_max` | Gauge | Максимальное время ответа за окно | Хвосты задержек (p-max), которые прячутся за средней |
| `system_cpu_usage` | Gauge | Загрузка CPU системы (0–1) | Детект нехватки ресурсов под нагрузкой |
| `process_cpu_usage` | Gauge | Загрузка CPU процессом приложения | Отделить «виновника» тормозов: JVM или соседние процессы |
| `jvm_memory_used_bytes` | Gauge | Использованная память JVM по пулам (тег `area`) | Рост к пределу кучи — риск GC-пауз и OOM |
| `jvm_gc_pause_seconds_sum` | Counter | Суммарное время GC-пауз | Частые/долгие паузы = деградация отзывчивости |
| `hikaricp_connections_active` | Gauge | Активные соединения с БД (пул HikariCP) | Исчерпание пула соединений при росте нагрузки |
| `bulletins_created_total` *(пример кастомной)* | Counter | Число созданных объявлений | Бизнес-метрика: следить за активностью пользователей |

### Метрики хоста (node_exporter)

| Метрика | Тип | Описание | Зачем отслеживать |
| :--- | :--- | :--- | :--- |
| `node_load1` | Gauge | Средняя нагрузка (load average) за 1 минуту | Быстрая реакция на пик нагрузки; сравнивать с числом ядер |
| `node_cpu_seconds_total` | Counter | Время CPU по режимам (тег `mode`: user, system, iowait...) | Высокий `iowait` — узкое место в диске |
| `node_memory_MemAvailable_bytes` | Gauge | Доступная память | Алерт при падении ниже порога — риск OOM-killer |
| `node_filesystem_avail_bytes` | Gauge | Свободное место на ФС (тег `mountpoint`) | Заполненный диск = остановка приложения и БД |
| `node_network_receive_bytes_total` | Counter | Принятые байты по сетевым интерфейсам | Аномальный трафик и его распределение по интерфейсам |
| `node_procs_running` | Gauge | Число процессов в состоянии running | Очередь к CPU: стабильно больше числа ядер — нехватка процессора |
| `node_procs_blocked` | Gauge | Число заблокированных процессов (ожидают I/O) | Рост — узкое место в диске или сети, синхрон с `iowait` |
| `node_systemd_unit_state` | Gauge | Состояние systemd-юнитов (тег `name`, 1 = active) | Падение нужного юнита (`nginx`, `docker`, `node_exporter`) — мгновенный сигнал о сбое сервиса |

### Метрики Nginx (nginx-prometheus-exporter)

| Метрика | Тип | Описание | Зачем отслеживать |
| :--- | :--- | :--- | :--- |
| `nginx_up` | Gauge | Успешность последнего скрейпа (1 = ок) | Доступность Nginx для мониторинга |
| `nginx_connections_active` | Gauge | Активные клиентские соединения | Общая нагрузка на прокси |
| `nginx_connections_reading` | Gauge | Соединения, где Nginx читает заголовок запроса | Рост — запросы «застревают» на входе |
| `nginx_connections_writing` | Gauge | Соединения, где Nginx пишет ответ клиенту | Рост — клиенты медленно забирают ответ |
| `nginx_connections_waiting` | Gauge | Простаивающие keepalive-соединения | Норма в диапазоне keepalive-настроек |
| `nginx_connections_accepted` | Counter | Принятые соединения | Динамика подключений |
| `nginx_connections_handled` | Counter | Обработанные соединения | Расхождение с accepted — очередь соединений |
| `nginx_http_requests_total` | Counter | Всего HTTP-запросов | RPS через `rate(...)` на дашборде |

**Ограничение по кодам ответов и latency:** в открытой версии Nginx метрики
экспортера не содержат разбивку по кодам (1xx–5xx) и время обработки запроса —
это ограничение сборки (такие данные доступны только в NGINX Plus через его API).
Коды ответов и latency в этом проекте приходят из метрик приложения
(Micrometer, см. раздел «Метрики приложения»), а из access-логов Nginx —
через Loki (см. раздел «Централизованное логирование»).

### Порядок сбора

1. node_exporter установлен ролью `node_exporter` из коллекции
   `prometheus.prometheus` и слушает `9100` (скрейпится по приватной подсети).
2. nginx-exporter слушает `9113` (привязка к приватной подсети, см. ниже).
3. Prometheus на отдельной ВМ `51.250.39.118` (группа `monitoring`) скрейпит:
   - `http://10.130.0.15/actuator/prometheus` — через Nginx, по приватной подсети
     (allow-лист в location, снаружи 403);
   - `10.130.0.15:9100/metrics` — по приватной подсети (node_exporter);
   - `10.130.0.15:9113/metrics` — по приватной подсети (nginx-exporter).
4. Конфиг рендерится Ansible из шаблона `prometheus.yml.j2`; alert-правила
   провизионируются в Grafana из YAML-файлов (см. раздел «Алертинг и уведомления»).

## Nginx Prometheus Exporter

Reverse proxy — ключевой компонент цепочки, поэтому метрики Nginx собираются
отдельно через **nginx-prometheus-exporter** (v1.4.2) и включены в общий стек.

### Как устроено

- Nginx на ВМ приложения отдаёт страницу **stub_status** на отдельном location —
  **только на loopback `127.0.0.1:8081`** (`allow 127.0.0.1; deny all;`).
  Снаружи endpoint недоступен в принципе: серверу мониторинга внешний доступ к
  stub_status не нужен, экспортер читает его локально на той же ВМ. Это более
  строгая альтернатива allowlist-у по IP из задания.
- Экспортер установлен ролью `nginx-exporter` (бинарь `/usr/local/bin/nginx-prometheus-exporter`
  + systemd-юнит `nginx-exporter.service`). Сервис запускается от отдельного
  пользователя и обеспечен автоперезапуском средствами systemd
  (`Restart=always`), статус — `enabled`, т.е. переживает ребут ВМ.
- Экспортер читает `http://127.0.0.1:8081/stub_status` и отдаёт метрики на
  порту `9113` (приватная подсеть).
- Prometheus (ВМ `observability2`) опрашивает таргет `job="nginx"`.
- Дашборд «Nginx Monitoring» провизионируется из репозитория вместе с остальными:
  `ansible/roles/grafana/files/dashboards/nginx-monitoring.json`.

### Что показывает дашборд

Дашборд **«Nginx Monitoring»** в Grafana (рядом с HTTP Metrics, Application Health
и System Resources):

- **Nginx Status** — доступность (`nginx_up`);
- **Nginx Active Connections** — активные соединения (`nginx_connections_active`);
- **Nginx Connections State** — reading / writing / waiting;
- **Nginx RPS** — `rate(nginx_http_requests_total[1m])`.

Панели с кодами ответов и латентностью находятся на дашборде HTTP Metrics —
они строятся на метриках приложения, а не на метриках Nginx (почему — см.
ограничение в разделе «Метрики Nginx»).

### Проверка

На ВМ приложения (`observability`):

```bash
curl -s http://127.0.0.1:8081/stub_status
# Ожидается:
# Active connections: N
# server accepts handled requests
#  X X Y
# Reading: N Writing: N Waiting: N

# Метрики экспортера
curl -s http://localhost:9113/metrics | grep nginx_
# Ожидается: nginx_up 1, nginx_connections_*, nginx_http_requests_total

# Статус сервиса
systemctl status nginx-exporter.service
# Ожидается: active (running), enabled
```

Ссылка на дашборд: `http://51.250.39.118:3000` → Dashboards → **Nginx Monitoring**.

## Централизованное логирование (Loki + Promtail)

Логи Nginx (JSON access-лог) и логи приложения (stdout контейнера Docker)
централизованно собираются стеком **Promtail → Loki** и просматриваются в Grafana.

### Как устроено

- **Loki** (v3.1.1) развёрнут на ВМ мониторинга (`observability2`) ролью `loki`:
  Docker-контейнер в сети `monitoring`, политика `restart: unless-stopped`,
  данные хранятся в отдельном volume — логи переживают пересоздание контейнера.
  Порт `3100` привязан к приватной подсети и наружу не открыт.
- **Promtail** развёрнут на ВМ приложения (`observability`) ролью `promtail`:
  конфиг рендерится из шаблона `promtail-config.yml.j2`, сервис обеспечен
  автоперезапуском, позиция чтения файлов (`positions`) хранится в volume —
  после рестарта агент продолжает с того места, где остановился.
- **Источники логов:**
  - `/var/log/nginx/*.log` — JSON access-логи Nginx;
  - логи контейнеров Docker (`/var/lib/docker/containers/**`) — stdout/stderr
    приложения, Promtail читает их через механизм автодискавери Docker.
- **Парсинг и лейблы.** JSON-логи Nginx разбираются пайплайном (`json_parser`),
  из них извлекаются поля `status`, `request`, `upstream_response_time` — по ним
  можно строить алерты и графики. К каждому лог-потоку применяются лейблы:
  `job` (`app` для логов приложения, `nginx` для access-логов), `app`
  (`bulletins`), `container` (имя контейнера), `env`, `host`. Такой разметки
  достаточно, чтобы фильтровать логи по источнику в Grafana и Loki API.
- **Grafana** подключена к Loki как datasource (провижинится из репозитория),
  в Explore доступны поиск по тексту, выборка по лейблам и график объёма логов
  (Logs volume).

### E2E-тест доставки логов

Проверка сквозной доставки: запрос к несуществующей странице → лог в приложении
→ Promtail → Loki → Grafana.

```bash
curl -s -o /dev/null http://130.193.58.173/nonexistent-page-for-e2e-test
```

Приложение корректно обрабатывает запрос и пишет в лог исключение
`NoResourceFoundException`. Строка появляется в Grafana Explore по запросу:

```logql
{job=~"app|nginx"} |= "e2e-test"
```

В Common labels подтверждается разметка от Promtail:
`app=bulletins, container=bulletins-container, env=prod, host=observability, job=app, service_name=bulletins, stream=stdout`.

### Проверка

```bash
# Список лейблов в Loki
curl -s http://10.130.0.19:3100/loki/api/v1/labels | python3 -m json.tool
# Ожидается: app, container, env, filename, host, job, log_type, service_name, stream

# Статусы сервисов
docker ps | grep -E 'loki|promtail'
# Ожидается: оба контейнера Up, restart policy unless-stopped
```

## Grafana

На ВМ мониторинга развёрнута **Grafana** (порт 3000) — визуализация метрик
Prometheus и логов Loki. Grafana развёрнута отдельной Ansible-ролью `grafana`:
Docker-контейнер в сети `monitoring`, переменные для SMTP и пароля администратора
берутся из `ansible/.env`, все конфиги (datasources, дашборды, алертинг)
провижинятся из репозитория. Создано четыре дашборда:

1. **HTTP Metrics** — RPS по кодам ответов, средняя латентность, P95, ошибки 5xx
   (источник — `http_server_requests_seconds_*`);
2. **Application Health** — JVM heap, живые потоки, GC-паузы, uptime
   (источник — `jvm_*`, `process_uptime_seconds`);
3. **System Resources** — CPU, память, диск, сеть (источник — `node_exporter`);
4. **Nginx Monitoring** — доступность Nginx, активные соединения,
   reading/writing/waiting и RPS (источник — `nginx_*` через nginx-prometheus-exporter).

Все дашборды провизионируются из репозитория
(`ansible/roles/grafana/files/dashboards/*.json`).

## Алертинг и уведомления

Настроены шесть alert-правил Grafana, покрывающих обязательные сценарии задания.
Все правила и контакт-поинты созданы через **provisioning** (YAML-файлы), а не
через UI — это гарантирует воспроизводимость стенда при повторном деплое.

Файлы провижининга:

```
ansible/roles/grafana/files/provisioning/alerting/
├── rules.yml    # alert-правила (группы application-health, nginx-errors, system-resources)
├── smtp.yml     # Contact point email-alerts (SMTP Яндекс Почты)
└── policies.yml # Notification policies: маршрутизация алертов на email-alerts
```

### Настроенные правила

| Правило | Запрос (A) | Условие срабатывания | for | noDataState | Severity |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **ContainerDown** | `up{job="spring_actuator"}` | значение < 1 | 1 мин | Alerting | critical |
| **MetricsMissing** | `up{job=~"spring_actuator\|node_exporter"}` | значение < 1 | 5 мин | Alerting | critical |
| **High5xxErrors** | `sum(rate(http_server_requests_seconds_count{status=~"5.."}[5m]))` | > 0 | 2 мин | NoData | critical |
| **Nginx 5xx Errors** | LogQL к логам Nginx в Loki: `sum(rate({job="nginx"} \| json \| status >= 500 [5m]))` | > 0 | 1 мин | NoData | warning |
| **DiskSpaceLow** | Заполнение корневого раздела `/` | > 85% | 5 мин | NoData | warning |
| **HighCPUUsage** | `100 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100` | > 90% | 5 мин | NoData | warning |

**Почему условие задано через порог, а не через `== 0`.** Правила доступности
(ContainerDown, MetricsMissing) используют запрос `up{...}` **без сравнения**,
а порог срабатывания задан в условии как «значение < 1». Так поведение правила
однозначно: живой таргет даёт `up = 1` → Normal, упавший — `up = 0` → Firing,
а пропавшая серия (нет данных вовсе) при `noDataState: Alerting` тоже уводит
правило в Firing. Если бы в запросе стояло `up == 0`, живой контейнер давал бы
**пустой результат** (серия отфильтровывается), Grafana считала бы это NoData,
и при `noDataState: Alerting` правило горело бы Firing постоянно. Этот реальный
инцидент был обнаружен и исправлен (см. раздел «Инциденты»).

Правило **Nginx 5xx Errors** работает поверх Loki: Promtail разбирает JSON-access-логи
Nginx, извлекает поле `status`, и правило срабатывает, когда количество ошибок 5xx
превышает порог. Значения `for` подобраны так, чтобы короткие всплески (единичные
ошибки, кратковременные пики CPU) не порождали ложных срабатываний, но реальная
деградация фиксировалась быстро.

**Про бейджи «No data» на списке правил:** правила High5xxErrors и
Nginx 5xx Errors находятся в состоянии NoData, когда за последние 5 минут нет
ни одной ошибки 5xx — это нормальная рабочая картина, а не сбой (у обоих правил
`noDataState: NoData`).

### Канал уведомлений

- **Тип:** Email (SMTP), сервис — Яндекс Почта.
- **Contact Point:** `email-alerts`, настроен через provisioning (`smtp.yml`).
- **Конфигурация:** переменные `GF_SMTP_HOST`, `SMTP_USER`, `SMTP_PASSWORD`,
  `SMTP_FROM_ADDRESS` берутся из файла `ansible/.env` —
  он не попадает в репозиторий (см. `.gitignore`), для доступа используется
  **пароль приложения**, а не основной пароль почты.
- **Проверка доставки:** письма реально доходят во «Входящие» (скриншот ниже);
  при отсутствии письма стоит проверить папку «Спам».

### Как проверить работу алертинга (инструкция для проверяющего)

1. **Статус правил.** Откройте `http://51.250.39.118:3000/alerting/list` —
   все правила загружены из provisioning (статус «Provisioned»), в спокойном
   состоянии все находятся в **Normal**.

2. **Ручная проверка доставки.** Самый быстрый способ убедиться, что почта работает:
   в Grafana откройте **Alerting → Contact points → email-alerts → Test** —
   придёт тестовое письмо.

3. **Полный цикл срабатывания (проверено на стенде 08.12.2026).** Чтобы повторить
   демонстрацию:

   ```bash
   # 1. Остановить контейнер приложения (на ВМ 130.193.58.173)
   docker stop bulletins-container
   ```

   Дальше Grafana проходит через состояния: через ~30 секунд правило
   ContainerDown переходит в **Pending** (условие выполняется, но ещё не
   отработало окно `for: 1m`), через минуту — в **Firing**. Одновременно в
   Pending уходит правило MetricsMissing (`for: 5m`), которое также детектирует
   пропажу таргета `spring_actuator`. На почту приходит письмо с заголовком Firing,
   summary «Контейнер приложения упал» и значениями запроса (`A=0` — метрика
   `up` равна нулю, `C=1` — условие сработало).

   ```bash
   # 2. Вернуть сервис
   docker start bulletins-container
   ```

   Через 1–2 минуты ContainerDown возвращается в **Normal**, MetricsMissing —
   после отработки своего окна `for: 5m`. Состояние всех правил снова Normal —
   цикл «падение → обнаружение → уведомление → восстановление» замкнут.

4. **Скриншоты цикла** (см. раздел «Скриншоты → Алертинг»):
   `grafana-alert-rules-firing.png` — правило в состоянии Firing после остановки
   контейнера; `grafana-alert-rules-pending.png` — переходное состояние Pending;
   `grafana-email-notification.png` — реально доставленное письмо.

## Нагрузочное тестирование

Тест: серия последовательных запросов `GET /api/bulletins` (суммарно более 1500
запросов через curl). На дашборде HTTP Metrics зафиксирован стабильный рост RPS
до ~5 req/s без ошибок.

| Метрика | Значение |
| :--- | :--- |
| RPS в пик | ~5 |
| Средняя латентность (200) | ~4.6 мс |
| P95 (200) | ~10–12 мс |
| Ошибки 5xx | 0 |

Воспроизвести нагрузку можно так (трафик идёт через Nginx, порт 80):

```bash
curl -s -o /dev/null -w "%{http_code}\n" http://130.193.58.173/api/bulletins
# Ожидается: 200

for i in {1..100}; do curl -s -o /dev/null http://130.193.58.173/api/bulletins; done
```

## Скриншоты

### Дашборды метрик

- ![HTTP Metrics](assets/http-metrics.png) — RPS по кодам ответов (видны пики
  после генерации трафика), средняя латентность и P95; адресная строка
  подтверждает работу Grafana на ВМ мониторинга (`51.250.39.118:3000`);
- ![Application Health](assets/application-health.png) — JVM heap, живые потоки,
  GC-паузы и uptime приложения;
- ![System Resources](assets/system-resources.png) — CPU, память, диск и сетевой
  трафик ВМ приложения (node_exporter);
- ![Nginx Monitoring](assets/nginx-monitoring.png) — дашборд метрик Nginx: статус (`nginx_up`), активные соединения, reading/writing/waiting и RPS (`rate(nginx_http_requests_total[1m])`).

### Логирование (Loki + Promtail)

- ![Loki E2E test success](assets/loki-e2e-test-success.png) — результат E2E-теста
  доставки логов: строки лога приложения с исключением `NoResourceFoundException`
  найдены в Grafana Explore по запросу `{job="app"} |= "e2e-test"`, видны график
  Logs volume (всплеск в момент теста) и Common labels (`job=app`, `app=bulletins`,
  `container=bulletins-container`, `env=prod`, `host=observability`) — подтверждение,
  что Promtail корректно проставляет лейблы;
- ![Loki E2E log rows](assets/loki-e2e-log-rows.png) — сырые строки лога в Grafana
  Explore: запрос к `/nonexistent-page-for-e2e-test`, обработка ошибки и исключение
  `NoResourceFoundException` от Spring Boot (временные метки и полный текст ошибки).

### Алертинг

- ![Alert rules Firing](assets/grafana-alert-rules-firing.png) — список alert-правил
  в Grafana: правило в состоянии **Firing** после остановки контейнера приложения;
- ![Alert rules Pending](assets/grafana-alert-rules-pending.png) — переходное
  состояние **Pending**: условие выполняется, окно `for` ещё не отработало
  (ContainerDown — окно 1 мин, MetricsMissing — окно 5 мин);
- ![Alert rules Nginx 5xx](assets/grafana-alert-rules-nginx-5xx.png) — правило
  **Nginx 5xx Errors** (LogQL-алерт по логам Loki) в нормальном состоянии:
  правило активно, оценивается каждую минуту, ошибок 5xx нет;
- ![Email notification](assets/grafana-email-notification.png) — письмо-уведомление
  Grafana, реально доставленное на почту (подтверждение работы SMTP-канала).

## Инциденты

### Инцидент 08.12.2026: приложение было доступно напрямую по порту 8080, метрики — без ограничений

Обнаружено при ревью: контейнер публиковал порт `8080` на все интерфейсы —
приложение было доступно напрямую, минуя Nginx, а эндпоинт `/actuator/prometheus`
открывался без аутентификации для всего интернета.

Диагностика: `docker inspect` показал проброс `8080:8080`; проверка снаружи
подтверждала доступность API и метрик в обход прокси.

Исправление: порт контейнера перепривязан на `127.0.0.1:8080` — весь трафик
(API, Swagger UI) идёт через Nginx на порт 80; для `/actuator/prometheus`
добавлены `allow 10.130.0.0/24; deny all;` (та же схема, что у stub_status);
таргет `spring_actuator` в Prometheus переведён на приватный адрес ВМ
(`10.130.0.15:80`). Контроль: снаружи метрики отдают 403, порт 8080 не отвечает,
скрейп из подсети мониторинга проходит (таргет UP). Smoke-тест дополнен двумя
проверками безопасности (ожидание 403 на метрики, закрытость 8080) — 8/8 OK.

### Инцидент 30.11.2026: таргет spring_actuator DOWN после перезапуска ВМ

После перезапуска ВМ приложения Nginx поднялся с прежней конфигурацией, в которой
Basic-аутентификация действовала на весь `/actuator/` — Prometheus стал получать
401, таргет `spring_actuator` упал.

Диагностика: `journalctl -u nginx` (момент рестарта), проверка management-порта
(`curl http://127.0.0.1:9090/actuator/prometheus` → 200), локализация места
разрыва (ответ 401 отдавал Nginx, а не приложение).

Исправление: в `metrics.conf` выделен отдельный location для
`/actuator/prometheus` без аутентификации; остальной actuator остался под паролем.
После `nginx -t && systemctl reload nginx` все три таргета вернулись в статус UP.

## Где лежат плейбуки

Плейбуки Ansible расположены в директории `ansible/`:

- `ansible/deploy.yml` — основной плейбук для подготовки сервера и деплоя приложения;
- `ansible/monitoring.yml` — деплой стека наблюдаемости
  (Prometheus, Grafana, Loki, Promtail) на обе ВМ;
- `ansible/inventory.ini` — инвентарь (список хостов) для Ansible;
- `requirements.yml` (в корне проекта) — внешние зависимости Ansible: роль
  `geerlingguy.docker` и коллекция `prometheus.prometheus` (роль node_exporter),
  устанавливаются через `make deps`;
- `ansible/.env` — переменные окружения (секреты), создаётся локально,
  в репозиторий не попадает (см. `.gitignore`).

Роли наблюдаемости:

```
ansible/roles/
├── prometheus/    # сервер Prometheus (Docker, конфиг, таргеты)
├── grafana/       # Grafana на ВМ мониторинга: дашборды, datasource и alert-правила (provisioning)
├── loki/          # Loki на ВМ мониторинга (Docker, volume, приватный порт 3100)
└── promtail/      # Promtail на ВМ приложения (сбор логов Nginx и Docker, лейблы)
```

## Команды запуска

Все операции выполняются через Makefile в корне проекта:

```bash
make deps         # Установка внешних ролей и коллекций из requirements.yml (ansible-galaxy install)
make ping         # Проверка доступности обеих ВМ (ansible ping)
make deploy       # Запуск плейбука ansible/deploy.yml: подготовка сервера и раскатка приложения
make monitoring   # Деплой Prometheus, Grafana, Loki и Promtail (включая provisioning алертинга)
make status       # Проверка состояния контейнеров на сервере (аналог docker ps)
make logs         # Просмотр логов приложения
make health       # Проверка работоспособности сервиса (curl к /actuator/health)
make metrics      # Метрики приложения: curl с ВМ мониторинга к приватному /actuator/prometheus
make nginx-status # Значение nginx_up из Prometheus API (метрики nginx-exporter)
make smoke        # Smoke-тест стенда: 8 проверок (API, Swagger, безопасность метрик, health, Prometheus, Grafana)
make lint         # ansible-lint (профиль production)
make test         # ping хостов + smoke-тест
```

Проверка `make lint` использует файл `ansible/.ansible-lint`: из неё исключены
сторонняя роль `geerlingguy.docker`, коллекция `prometheus.prometheus` и
статические ассеты Grafana (`roles/grafana/files`) — это ассеты и внешние
зависимости, а не код проекта; собственные плейбуки, роли и шаблоны
проверяются полностью.

## Примеры проверки работы

После выполнения make deploy проверьте доступность сервиса (через Nginx, порт 80):

```bash
curl http://130.193.58.173/api/bulletins
# Ожидается список объявлений (JSON)

curl http://130.193.58.173/swagger-ui/index.html
# Ожидается страница Swagger UI
```

Swagger UI доступен по адресу: http://130.193.58.173/swagger-ui/index.html

## О Хекслете

[Хекслет](https://ru.hexlet.io/) — школа программирования: авторские программы обучения с практикой, поддержкой наставников и реальными проектами, которые остаются в резюме. Этот репозиторий — один из таких проектов.