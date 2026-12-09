# asterisk-container — build/test/run helpers (Podman-first)
#
# Usage:
#   make build            # build both variants
#   make build-pjsip      # Asterisk 22.12.0 (chan_pjsip)
#   make build-chan-sip   # Asterisk 20.22.0 (chan_sip, legacy)
#   make test-pjsip       # boot smoke test
#   make up / make down   # run/stop the default (pjsip) via compose
#
# --format docker is required so Podman preserves the HEALTHCHECK instruction.
# --pull=always: always rebuild on the newest UBI base (picks up security errata).

ENGINE        ?= podman
COMPOSE       ?= podman-compose
IMAGE         ?= docker.io/lucasvirgilioo/asterisk-ubi9

# pjsip / Asterisk 22
PJSIP_TAG      ?= $(IMAGE):22.12.0
PJSIP_AST      ?= 22.12.0
PJSIP_CODEC    ?= ast220

# chan_sip / Asterisk 20 (legacy)
CHANSIP_TAG    ?= $(IMAGE):20.22.0-chan_sip
CHANSIP_AST    ?= 20.22.0
CHANSIP_CODEC  ?= ast200

CODEC_VARIANT  ?= x86_64-core2-sse4

.DEFAULT_GOAL := help
.PHONY: help build build-pjsip build-chan-sip test-pjsip test-chan-sip \
        up up-chan-sip down cert-pjsip cert-chan-sip lint clean

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
	  | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

build: build-pjsip build-chan-sip ## Build both variants

build-pjsip: ## Build Asterisk 22.12.0 (chan_pjsip)
	$(ENGINE) build --format docker --pull=always \
	  --build-arg AST_VERSION=$(PJSIP_AST) \
	  --build-arg SIP_DRIVER=pjsip \
	  --build-arg CODEC_AST_TAG=$(PJSIP_CODEC) \
	  --build-arg CODEC_VARIANT=$(CODEC_VARIANT) \
	  -t $(PJSIP_TAG) .

build-chan-sip: ## Build Asterisk 20.22.0 (chan_sip, legacy)
	$(ENGINE) build --format docker --pull=always \
	  --build-arg AST_VERSION=$(CHANSIP_AST) \
	  --build-arg SIP_DRIVER=chan_sip \
	  --build-arg CODEC_AST_TAG=$(CHANSIP_CODEC) \
	  --build-arg CODEC_VARIANT=$(CODEC_VARIANT) \
	  -t $(CHANSIP_TAG) .

test-pjsip: ## Smoke test the pjsip image (boot + module + transports)
	@SIP_MOD=chan_pjsip ./scripts/smoke-test.sh $(PJSIP_TAG)

test-chan-sip: ## Smoke test the chan_sip image
	@SIP_MOD=chan_sip ./scripts/smoke-test.sh $(CHANSIP_TAG)

up: ## Start the default (pjsip) deployment via compose
	$(COMPOSE) up -d

up-chan-sip: ## Start the chan_sip (Asterisk 20) deployment via compose
	$(COMPOSE) -f docker-compose.chan_sip.yml up -d

down: ## Stop the default deployment
	$(COMPOSE) down

cert-pjsip: ## Generate a self-signed TLS cert for the pjsip variant
	./config/pjsip/keys/generate-selfsigned-cert.sh

cert-chan-sip: ## Generate a self-signed TLS cert for the chan_sip variant
	./config/chan_sip/keys/generate-selfsigned-cert.sh

lint: ## Lint the Containerfile with hadolint (if installed)
	@command -v hadolint >/dev/null 2>&1 \
	  && hadolint Containerfile \
	  || echo "hadolint not installed; skipping"

clean: ## Remove built images
	-$(ENGINE) rmi $(PJSIP_TAG) $(CHANSIP_TAG) 2>/dev/null || true
