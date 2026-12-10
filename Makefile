ANSIBLE_DIR := ansible
APP_HOST := 130.193.58.173
MONITORING_HOST := 51.250.39.118
SERVER := golovinmd@$(APP_HOST)
MONITORING_SERVER := maxim@$(MONITORING_HOST)
APP_PRIVATE_IP := 10.130.0.15

.PHONY: deps deploy ping status logs health metrics node-metrics monitoring nginx-status smoke lint test

deps: ## Установка внешних Ansible-ролей и коллекций из requirements.yml
	ansible-galaxy install -r requirements.yml -p $(ANSIBLE_DIR)/roles/ --force
	ansible-galaxy collection install -r requirements.yml --force

deploy:
	cd $(ANSIBLE_DIR) && set -a && . ./.env && ansible-playbook -i inventory.ini deploy.yml

ping: ## Проверка доступности обеих ВМ (ansible ping)
	cd $(ANSIBLE_DIR) && set -a && . ./.env && ansible all -i inventory.ini -m ping

status:
	ssh $(SERVER) "docker ps"

logs:
	ssh $(SERVER) "docker logs bulletins-container --tail 100"

health:
	cd $(ANSIBLE_DIR) && set -a && . ./.env && curl -s -u $${METRICS_USER:-admin}:$${METRICS_PASSWORD} http://$(APP_HOST)/actuator/health

metrics:
	ssh $(MONITORING_SERVER) "curl -s http://$(APP_PRIVATE_IP)/actuator/prometheus | head -20"

node-metrics:
	ssh $(SERVER) "curl -s http://localhost:9100/metrics | head -20"

monitoring:
	cd $(ANSIBLE_DIR) && set -a && . ./.env && ansible-playbook -i inventory.ini monitoring.yml

nginx-status:
	curl -s "http://$(MONITORING_HOST):9090/api/v1/query?query=nginx_up" | python3 -m json.tool

smoke: ## Smoke-тест: проверка доступности приложения, Prometheus и Grafana
	./scripts/smoke.sh

lint: ## Проверка ansible-ролей линтером
	cd $(ANSIBLE_DIR) && ansible-lint

test: ## Проверка доступности хостов и сервисов (ping + smoke)
	$(MAKE) ping
	$(MAKE) smoke


