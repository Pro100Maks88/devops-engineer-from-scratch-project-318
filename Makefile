ANSIBLE_DIR := ansible
APP_HOST := 130.193.58.173
MONITORING_HOST := 51.250.39.118
SERVER := golovinmd@$(APP_HOST)

.PHONY: deploy ping status logs health metrics node-metrics monitoring nginx-status smoke lint test

deploy:
	cd $(ANSIBLE_DIR) && set -a && . ./.env && ansible-playbook -i inventory.ini deploy.yml

ping:
	cd $(ANSIBLE_DIR) && set -a && . ./.env && ansible webservers -i inventory.ini -m ping

status:
	ssh $(SERVER) "docker ps"

logs:
	ssh $(SERVER) "docker logs bulletins-container --tail 100"

health:
	cd $(ANSIBLE_DIR) && set -a && . ./.env && curl -s -u $${METRICS_USER:-admin}:$${METRICS_PASSWORD} http://$(APP_HOST)/actuator/health

metrics:
	cd $(ANSIBLE_DIR) && set -a && . ./.env && curl -s -u $${METRICS_USER:-admin}:$${METRICS_PASSWORD} http://$(APP_HOST)/actuator/prometheus | head -20

node-metrics:
	ssh $(SERVER) "curl -s http://localhost:9100/metrics | head -20"

monitoring:
	cd $(ANSIBLE_DIR) && set -a && . ./.env && ansible-playbook -i inventory.ini monitoring.yml

nginx-status:
	cd $(ANSIBLE_DIR) && set -a && . ./.env && curl -s -u $${METRICS_USER:-admin}:$${METRICS_PASSWORD} http://$(APP_HOST)/actuator/prometheus | grep 'nginx_up{' | head -1

smoke: ## Smoke-тест: проверка доступности приложения, Prometheus и Grafana
	./scripts/smoke.sh

lint: ## Проверка ansible-ролей линтером
	cd $(ANSIBLE_DIR) && ansible-lint

test: ## Проверка доступности хостов и сервисов (ping + smoke)
	$(MAKE) ping
	$(MAKE) smoke


