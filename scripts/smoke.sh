#!/usr/bin/env bash
# Smoke-тест: быстрая проверка доступности всех сервисов стенда.
# Запуск: make smoke (или ./scripts/smoke.sh)

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${SCRIPT_DIR}/../ansible/.env"

if [ ! -f "${ENV_FILE}" ]; then
  echo "ERROR: файл ${ENV_FILE} не найден. Скопируйте .env.example и заполните его."
  exit 2
fi

set -a
# shellcheck disable=SC1090
source "${ENV_FILE}"
set +a

APP_HOST="${APP_HOST:-130.193.58.173}"
MONITORING_HOST="${MONITORING_HOST:-51.250.39.118}"

fail=0
pass=0

check() {
  # check "описание" "ожидаемый код" "url" [доп. curl-аргументы]
  local desc="$1" expected="$2" url="$3"; shift 3
  local code
  code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 "$@" "${url}")
  if [ "${code}" = "${expected}" ]; then
    echo "OK   ${desc} (${code})"
    pass=$((pass + 1))
  else
    echo "FAIL ${desc} — получен ${code}, ожидался ${expected}"
    fail=1
  fi
}

check_closed() {
  # check_closed "описание" "url" — ожидаем, что соединение не устанавливается
  local desc="$1" url="$2"
  local code
  code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "${url}" 2>/dev/null)
  if [ "${code}" = "000" ]; then
    echo "OK   ${desc} (соединение отклонено)"
    pass=$((pass + 1))
  else
    echo "FAIL ${desc} — порт отвечает (код ${code}), ожидалось закрытое соединение"
    fail=1
  fi
}

echo "=== Smoke-тест стенда ==="
echo "Приложение: ${APP_HOST}, мониторинг: ${MONITORING_HOST}"
echo

echo "--- Приложение (через Nginx) ---"
check "API: список объявлений"            200 "http://${APP_HOST}/api/bulletins"
check "Swagger UI"                        200 "http://${APP_HOST}/swagger-ui/index.html"

echo "--- Nginx / безопасность ---"
check "Метрики Prometheus закрыты извне (ожидаем 403)" 403 "http://${APP_HOST}/actuator/prometheus"
check_closed "Порт 8080 не доступен извне (только loopback)" "http://${APP_HOST}:8080/api/bulletins"
check "Health без пароля (ожидаем 401)"   401 "http://${APP_HOST}/actuator/health"
check "Health с Basic-аутентификацией"    200 "http://${APP_HOST}/actuator/health" \
  -u "${METRICS_USER}:${METRICS_PASSWORD}"

echo "--- Мониторинг ---"
check "Prometheus healthy"                200 "http://${MONITORING_HOST}:9090/-/healthy"
check "Grafana health API"                200 "http://${MONITORING_HOST}:3000/api/health"

echo
if [ "${fail}" = "0" ]; then
  echo "ВСЕ ПРОВЕРКИ ПРОЙДЕНЫ (${pass} OK)"
else
  echo "ЕСТЬ СБОИ — см. строки FAIL выше"
fi
exit "${fail}"

