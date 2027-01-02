# 사전 점검(12/22)·본 배포(1/12)를 한 줄 명령으로. 환경은 ENV=precheck(기본) | edu
#   AWS_PROFILE=precheck make precheck-preflight
#   AWS_PROFILE=bootcamp make precheck-apply ENV=edu
# 실행할 명령만 보려면 DRY_RUN=1 (AWS·클러스터에 접속하지 않는다)
ENV ?= precheck
S := scripts/precheck
ARGS := --env $(ENV) $(if $(DRY_RUN),--dry-run,)

.PHONY: precheck-preflight precheck-bootstrap precheck-apply precheck-verify precheck-failover precheck-link \
        precheck-permissions precheck-destroy precheck-leftovers precheck-dry-run \
        precheck-vpn-up precheck-vpn-test precheck-vpn-down precheck-neo4j precheck-demo-tls precheck-v11

precheck-preflight:   ; bash $(S)/00_preflight.sh $(ARGS)
precheck-bootstrap:   ; bash $(S)/10_bootstrap.sh $(ARGS)
precheck-apply:       ; bash $(S)/20_apply.sh $(ARGS)
precheck-demo-tls:    ; bash $(S)/25_demo_tls.sh $(ARGS)
precheck-verify:      ; bash $(S)/30_verify.sh $(ARGS)
precheck-neo4j:       ; bash $(S)/neo4j_check.sh $(ARGS)
precheck-v11:         ; bash $(S)/v11_check.sh $(ARGS)
precheck-failover:    ; bash $(S)/40_failover.sh $(ARGS)
precheck-link:        ; bash $(S)/50_link.sh $(ARGS)
precheck-permissions: ; bash $(S)/80_permissions.sh $(ARGS)
precheck-destroy:     ; bash $(S)/90_destroy.sh $(ARGS)
precheck-leftovers:   ; bash $(S)/99_leftovers.sh $(ARGS)
# VPN만 따로 띄워 시험(사전 점검 전용): up → test(여러 번) → down
precheck-vpn-up:      ; bash $(S)/35_vpn_lab.sh up $(ARGS)
precheck-vpn-test:    ; bash $(S)/35_vpn_lab.sh test $(ARGS)
precheck-vpn-down:    ; bash $(S)/35_vpn_lab.sh down $(ARGS)

# 모든 스크립트를 dry-run으로(CI도 같은 것을 돈다)
precheck-dry-run:
	@for f in $(S)/[0-9]*.sh; do \
	  case $$f in *35_vpn_lab.sh) [ "$(ENV)" = precheck ] || continue; acts="up test down" ;; *) acts="-" ;; esac; \
	  for a in $$acts; do [ "$$a" = - ] && a=; echo "== $$f $$a"; bash $$f $$a --env $(ENV) --dry-run --yes || exit 1; done; \
	done
	@for f in neo4j_check v11_check; do echo "== $(S)/$$f.sh"; bash $(S)/$$f.sh --env $(ENV) --dry-run --yes || exit 1; done
