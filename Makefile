SHELL := /bin/sh

COMPOSE ?= docker compose
CERT_DIR := certs
PUBLIC_CERT := $(CERT_DIR)/public/demo-short-lived.crt
PRIVATE_KEY := $(CERT_DIR)/private/demo-short-lived.key
ENV_FILE := .env
PROMETHEUS_URL ?= http://127.0.0.1:49090

.PHONY: cert-monitoring-up cert-monitoring-down cert-demo-break cert-demo-fix \
	cert-generate cert-wait-for-prometheus cert-wait-for-alert compose-config

cert-monitoring-up: cert-generate compose-config
	@$(COMPOSE) up -d
	@$(MAKE) --no-print-directory cert-wait-for-prometheus
	@echo "Certificate monitoring lab is running."

cert-monitoring-down:
	@$(COMPOSE) down

cert-demo-break:
	@$(MAKE) --no-print-directory cert-generate DAYS=20
	@$(COMPOSE) up -d --force-recreate demo-web cert-exporter
	@$(MAKE) --no-print-directory cert-wait-for-prometheus
	@$(MAKE) --no-print-directory cert-wait-for-alert ALERT=CertificateExpiry21Days EXPECTED=1
	@echo "CertificateExpiry21Days is firing for the 20-day demo certificate."

cert-demo-fix:
	@$(MAKE) --no-print-directory cert-generate DAYS=365
	@$(COMPOSE) up -d --force-recreate demo-web cert-exporter
	@$(MAKE) --no-print-directory cert-wait-for-prometheus
	@$(MAKE) --no-print-directory cert-wait-for-alert ALERT=CertificateExpiry21Days EXPECTED=0
	@echo "CertificateExpiry21Days has cleared for the renewed demo certificate."

cert-generate:
	@mkdir -p $(CERT_DIR)/public $(CERT_DIR)/private
	@if [ ! -f $(ENV_FILE) ]; then \
		cp .env.example $(ENV_FILE); chmod 600 $(ENV_FILE); \
		echo "Created $(ENV_FILE) from .env.example"; \
	fi
	@if [ "$(DAYS)" = "" ] && [ -f $(PUBLIC_CERT) ] && [ -f $(PRIVATE_KEY) ]; then \
		echo "Using existing demo certificate $(PUBLIC_CERT)"; \
	else \
		days="$${DAYS:-365}"; \
		echo "Generating a self-signed demo certificate valid for $${days} days"; \
		openssl req -x509 -nodes -newkey rsa:2048 -sha256 \
			-keyout $(PRIVATE_KEY) -out $(PUBLIC_CERT) -days "$${days}" \
			-subj "/CN=demo-web" \
			-addext "subjectAltName=DNS:demo-web,DNS:localhost"; \
		chmod 600 $(PRIVATE_KEY); chmod 644 $(PUBLIC_CERT); \
	fi

compose-config:
	@$(COMPOSE) config --quiet

cert-wait-for-prometheus:
	@i=0; \
	while [ $$i -lt 40 ]; do \
		if curl --fail --silent --show-error "$(PROMETHEUS_URL)/-/ready" >/dev/null 2>&1; then exit 0; fi; \
		i=$$((i + 1)); sleep 3; \
	done; \
	echo "Prometheus did not become ready at $(PROMETHEUS_URL)" >&2; exit 1

cert-wait-for-alert:
	@test -n "$(ALERT)" || { echo "ALERT is required" >&2; exit 2; }
	@test "$(EXPECTED)" = 0 -o "$(EXPECTED)" = 1 || { echo "EXPECTED must be 0 or 1" >&2; exit 2; }
	@i=0; \
	while [ $$i -lt 40 ]; do \
		result="$$(curl --fail --silent --get "$(PROMETHEUS_URL)/api/v1/query" \
			--data-urlencode 'query=ALERTS{alertname="$(ALERT)",alertstate="firing"}' \
			| python3 -c 'import json, sys; print(1 if json.load(sys.stdin)["data"]["result"] else 0)' 2>/dev/null || echo 0)"; \
		if [ "$$result" = "$(EXPECTED)" ]; then exit 0; fi; \
		i=$$((i + 1)); sleep 3; \
	done; \
	echo "Timed out waiting for $(ALERT) firing=$(EXPECTED)" >&2; exit 1
