# venfit-infra-customer-v2

사내 설치형 벤핏의 고객사 AWS 인프라(Terraform). 기존 [venfit-infra-customer](https://github.com/refactory-lgcns6th/venfit-infra-customer)의 내용을 PR로 나눠 검토받고 승인받으며 옮기는 레포.

- 작업 규칙: [AGENTS.md](AGENTS.md)
- 이관이 끝날 때까지 실제 기준은 기존 레포임

## 기준 레포를 바꿀 때 챙길 것

- Argo CD가 보는 배포 레포 주소: 기존 `venfit-deploy`를 가리킴. venfit-deploy-v2로 바꾸는 때를 함께 정함
- 환경별 `*.tfvars`와 backend 설정은 레포에 없음. 새 폴더로 옮겨야 `make precheck-*`가 돎
