# Доска объявлений (Observability)

[![hexlet-check](https://github.com/Pro100Maks88/devops-engineer-from-scratch-project-318/actions/workflows/hexlet-check.yml/badge.svg)](https://github.com/Pro100Maks88/devops-engineer-from-scratch-project-318/actions/workflows/hexlet-check.yml)

Автоматизация раскатывания контейнеризированного приложения на сервер в облаке.

Учебный проект Хекслета: https://ru.hexlet.io/programs/devops-engineer-from-scratch
Как это должно работать: https://asciinema.org/a/v4evn7XjCdou7Yh71IG0ljb0W

## Стек

- **Java / Spring Boot** — приложение «доска объявлений» (REST API)
- **Docker** — контейнеризация приложения
- **Ansible** — автоматизация настройки и деплоя
- **Nginx** — обратный прокси, Basic-аутентификация, JSON-логи
- **Make** — интерфейс для запуска задач
- **Yandex Cloud** — инфраструктура (ВМ, Managed PostgreSQL, Object Storage)
- **Prometheus** — сервер наблюдаемости: сбор метрик с приложения и Node Exporter
- **Grafana** — дашборды (HTTP-трафик, JVM, системные ресурсы) и алертинг с email-уведомлениями

## Инфраструктура

| Компонент | Адрес / Данные |
| :--- | :--- |
| Сервер (ВМ Yandex Cloud) | `130.193.58.173` |
| Приложение (API, Swagger UI) | `http://130.193.58.173:8080` |
| Health-check (через Nginx, Basic Auth) | `http://130.193.58.173/actuator/health` |
| Метрики Prometheus (через Nginx) | `http://130.193.58.173/actuator/prometheus` |
| PostgreSQL | `rc1d-fnumjpmf6ujptcks.mdb.yandexcloud.net:6432`, база `bulletin` |
| Object Storage | бакет `bulletin-storage` |
| ВМ мониторинга (Yandex Cloud) | `51.250.39.118` |
| Prometheus UI | `http://51.250.39.118:9090` |
| Grafana | `http://51.250.39.118:3000` |

## Обратный прокси и защита эндпоинтов

Management-порт `9090` слушает только `127.0.0.1` и наружу недоступен. Доступ
организован через **Nginx** (порт 80):

- `location = /actuator/prometheus` — **без аутентификации**: это единственная
  точка, которая нужна Prometheus для скрейпа. Все остальные пути actuator закрыты;
- `location /actuator/` — весь остальной actuator (`health`, `env`, `threaddump` и
  прочее) защищён Basic-аутентификацией (`auth_basic`), логин и пароль задаются
  в `ansible/.env` и разворачиваются в `.htpasswd-metrics` во время деплоя.

Проверка эндпоинтов снаружи:

```bash
set -a && . ./ansible/.env && set +a

# Метрики — открыты для скрейпа Prometheus
curl -s -o /dev/null -w "%{http_code}\n" http://130.193.58.173/actuator/prometheus
# Ожидается: 200

# Health — под паролем: без него 401, с ним 200
curl -s -o /dev/null -w "%{http_code}\n" http://130.193.58.173/actuator/health
# Ожидается: 401
curl -s -u "${METRICS_USER}:${METRICS_PASSWORD}" http://130.193.58.173/actuator/health
# Ожидается: {"groups":["liveness","readiness"],"status":"UP"}
```

Все обращения к защищённым эндпоинтам логируются Nginx в JSON-формате
(`/var/log/nginx/metrics_access.log`): время, IP, статус, upstream и время ответа.
Это удобно для разбора инцидентов и для будущего сбора логов.

Пример записи в логе:

```json
{"time":"2026-11-25T13:36:20+00:00","remote_addr":"37.128.243.198","request":"GET /actuator/prometheus HTTP/1.1","status":200,"body_bytes_sent":21632,"upstream_addr":"127.0.0.1:9090","upstream_response_time":"0.054","http_user_agent":"curl/8.9.1"}
```

## Метрики для Prometheus

Метрики поступают из двух источников:

- **Spring Boot Actuator** (Micrometer) — эндпоинт `/actuator/prometheus` за Nginx;
- **node_exporter** — системные метрики ВМ (роль `node_exporter` в Ansible).

Обязательные категории метрик по заданию: **CPU load, память, диски, сеть,
процессы, системные сервисы** — они покрыты метриками `node_exporter` ниже;
метрики приложения отражают работу JVM, HTTP и пула соединений с БД.

## Сервер наблюдаемости (Prometheus)

Prometheus развёрнут на отдельной ВМ (группа `monitoring` в inventory) через Docker
и Ansible. Контейнер изолирован в Docker-сети `monitoring` — она же в дальнейшем
свяжет Prometheus с Grafana и Alertmanager. Для конфигов и данных выделены отдельные
volumes, поэтому при пересоздании контейнера история метрик сохраняется.

Сбор метрик организован так:

- `node_exporter` (на ВМ приложения) — скрейпится по приватной подсети;
- Spring Actuator — скрейпится через Nginx по открытому location
  `/actuator/prometheus`; management-порт 9090 наружу не открыт,
  весь остальной actuator закрыт Basic-аутентификацией;
- таргеты описаны переменными Ansible (`group_vars/monitoring.yml`) и рендерятся
  в `prometheus.yml` из шаблона Jinja2 — новые экспортеры добавляются правкой
  vars, без редактирования шаблона.

Пароль для защищённых эндпоинтов берётся из `ansible/.env`
(`METRICS_USER`, `METRICS_PASSWORD`).

### Деплой и повторный запуск

```bash
make monitoring   # раскатка/обновление Prometheus на ВМ мониторинга
```

### Проверка таргетов (up == 1)

```bash
curl -s http://51.250.39.118:9090/api/v1/targets | python3 -m json.tool \
  | grep -E '"job"|"health"|"lastError"'
# Ожидается: prometheus, node_exporter, spring_actuator — все "health": "up", lastError пуст
```

Или через UI: откройте `http://51.250.39.118:9090/targets` — все три таргета
(`prometheus`, `node_exporter`, `spring_actuator`) должны быть в статусе **UP**.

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

### Порядок сбора

1. node_exporter слушает `9100` на `127.0.0.1`.
2. Prometheus на отдельной ВМ `51.250.39.118` (группа `monitoring`) скрейпит:
   - `http://130.193.58.173/actuator/prometheus` — через Nginx;
   - `10.130.0.15:9100/metrics` — по приватной подсети.
3. Конфиг рендерится Ansible из шаблона `prometheus.yml.j2`; правила алертинга
   подключены через `rule_files` (`alert_rules.yml` в репозитории).

## Grafana

На ВМ мониторинга развёрнута **Grafana** (порт 3000) — визуализация метрик Prometheus.
Создано три дашборда:

1. **HTTP Metrics** — RPS по кодам ответов, средняя латентность, P95, ошибки 5xx
   (источник — `http_server_requests_seconds_*`);
2. **Application Health** — JVM heap, живые потоки, GC-паузы, uptime
   (источник — `jvm_*`, `process_uptime_seconds`);
3. **System Resources** — CPU, память, диск, сеть (источник — `node_exporter`).

## Алертинг и уведомления

Настроены пять alert-правил Grafana, покрывающих обязательные сценарии задания.
Все правила и контакт-поинты созданы через **provisioning** (YAML-файлы), а не
через UI — это гарантирует воспроизводимость стенда при повторном деплое.

Файлы провижининга:

```
ansible/roles/prometheus/files/grafana/provisioning/alerting/
├── rules.yml    # alert-правила (группы application-health и system-resources)
├── smtp.yml     # Contact point email-alerts (SMTP Яндекс Почты)
└── policies.yml # Notification policies: маршрутизация алертов на email-alerts
```

### Настроенные правила

| Правило | Триггер | Порог / for | Severity |
| :--- | :--- | :--- | :--- |
| **ContainerDown** | `absent(up{job="spring_actuator"})` | > 0, for 1 мин | critical |
| **High5xxErrors** | `sum(rate(http_server_requests_seconds_count{status=~"5.."}[5m]))` | > 0, for 2 мин | critical |
| **DiskSpaceLow** | Заполнение корневого раздела `/` | > 85%, for 5 мин | warning |
| **HighCPUUsage** | `100 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100` | > 90%, for 5 мин | warning |
| **MetricsMissing** | `up{job=~"spring_actuator\|node_exporter"} == 0` | for 5 мин | critical |

Значения `for` подобраны так, чтобы короткие всплески (единичные ошибки, кратковременные
пики CPU) не порождали ложных срабатываний, но реальная деградация фиксировалась быстро.

### Канал уведомлений

- **Тип:** Email (SMTP), сервис — Яндекс Почта.
- **Contact Point:** `email-alerts`, настроен через provisioning (`smtp.yml`).
- **Конфигурация:** переменные `GF_SMTP_*` берутся из файла `ansible/.env` —
  он не попадает в репозиторий (см. `.gitignore`), для доступа используется
  **пароль приложения**, а не основной пароль почты.
- **Проверка доставки:** письма реально доходят (скриншот ниже), при отсутствии
  письма стоит проверить папку «Спам».

### Как проверить работу алертинга (инструкция для проверяющего)

1. **Статус правил.** Откройте `http://51.250.39.118:3000/alerting/list` —
   все правила загружены из provisioning (статус «Provisioned»). На скриншоте
   `grafana-alert-rules-firing.png` видно правило в состоянии **Firing**:
   на момент съёмки контейнер приложения был остановлен, и `ContainerDown`
   корректно перешёл в Firing после 1 минуты (`for: 1m`).

2. **Ручная проверка доставки.** Самый быстрый способ убедиться, что почта работает:
   в Grafana откройте **Alerting → Contact points → email-alerts → Test** —
   придёт тестовое письмо.

3. **Полный цикл срабатывания.** Чтобы повторить демонстрацию:

   ```bash
   # остановить контейнер приложения (на ВМ 130.193.58.173)
   docker stop <имя-контейнера-приложения>
   # через 1 минуту ContainerDown перейдёт в Firing, Grafana отправит письмо
   # на maksim.golovin1@yandex.ru (проверьте и папку «Спам»)

   # вернуть сервис
   docker start <имя-контейнера-приложения>
   ```

   При остановленном приложении также срабатывает правило `MetricsMissing`
   (`up == 0` для таргета `spring_actuator`).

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

Воспроизвести нагрузку можно так:

```bash
curl -s -o /dev/null -w "%{http_code}\n" http://130.193.58.173:8080/api/bulletins
# Ожидается: 200

for i in {1..100}; do curl -s -o /dev/null http://130.193.58.173:8080/api/bulletins; done
```

## Скриншоты

### Дашборды метрик

- ![HTTP Metrics](assets/http-metrics.png) — RPS по кодам ответов (видны пики
  после генерации трафика), средняя латентность и P95; адресная строка
  подтверждает работу Grafana на ВМ мониторинга (`51.250.39.118:3000`);
- ![Application Health](assets/application-health.png) — JVM heap, живые потоки,
  GC-паузы и uptime приложения;
- ![System Resources](assets/system-resources.png) — CPU, память, диск и сетевой
  трафик ВМ приложения (node_exporter).

### Алертинг

- ![Alert rules Firing](assets/grafana-alert-rules-firing.png) — список alert-правил
  в Grafana: правило в состоянии **Firing** после остановки контейнера приложения;
- ![Email notification](assets/grafana-email-notification.png) — письмо-уведомление
  Grafana, реально доставленное на почту (подтверждение работы SMTP-канала).

## Инцидент 30.11.2026: таргет spring_actuator DOWN после перезапуска ВМ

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
- `ansible/inventory.ini` — инвентарь (список хостов) для Ansible;
- `ansible/.env` — переменные окружения (секреты), не попадают в репозиторий (см. `.gitignore`).

## Установка

```bash
git clone https://github.com/Pro100Maks88/devops-engineer-from-scratch-project-318.git
cd devops-engineer-from-scratch-project-318
```

Перед запуском необходимо подготовить файл с секретами:

```bash
cp ansible/.env.example ansible/.env
```

(Если файла .env.example нет, создайте ansible/.env вручную и пропишите в нём переменные согласно документации проекта.)

Заполните ansible/.env данными вашего окружения (IP, пользователь, пароли,
`GF_SMTP_*` — настройки почты для алертинга).

## Команды запуска

Все операции выполняются через Makefile в корне проекта:

```bash
make deploy      # Запуск плейбука ansible/deploy.yml: подготовка сервера и раскатка приложения
make status      # Проверка состояния контейнера на сервере (аналог docker ps)
make logs        # Просмотр логов приложения
make health      # Проверка работоспособности сервиса (curl к /actuator/health)
make metrics     # Проверка экспорта метрик Prometheus (curl к /actuator/prometheus)
make monitoring  # Деплой Prometheus и Grafana (включая provisioning алертинга) на ВМ мониторинга
```

## Примеры проверки работы

После выполнения make deploy проверьте доступность сервиса:

```bash
curl http://130.193.58.173:8080/api/bulletins
# Ожидается список объявлений (JSON)

curl http://130.193.58.173:8080/swagger-ui/index.html
# Ожидается страница Swagger UI
```

Swagger UI доступен по адресу: http://130.193.58.173:8080/swagger-ui/index.html

## О Хекслете

[Хекслет](https://ru.hexlet.io/) — школа программирования: авторские программы обучения с практикой, поддержкой наставников и реальными проектами, которые остаются в резюме. Этот репозиторий — один из таких проектов.
