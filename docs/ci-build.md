# 이미지 빌드와 푸시 (Jenkins `venfit-build`·`venfit-push` 파드 틀)

앱 레포(BE·FE·AGENT·ERP 어댑터 등)의 Jenkinsfile이 코드를 검사하고 이미지를 빌드해 ECR에 올리고, SBOM과 다이제스트를 남기는 방법. 두 파드 틀은 이 레포 `eks_addons.tf`가 Jenkins Helm 설정(`additionalAgents`)으로 넣는다. 배포 계획서 12/18판 "Jenkins 파이프라인"을 따른다.

## 왜 파드를 둘로 나누나

쿠버네티스는 AWS 권한(IRSA)을 **파드 단위로만** 준다. 한 파드에서 검사·빌드·푸시를 다 하면 검사 도구(Trivy·Semgrep 등)도 푸시 권한을 같이 갖는다. 검사 도구가 공급망 공격으로 바뀌면 이미지를 바꿔치기해 올릴 수 있다. 그래서:

| 파드 | AWS 권한 | 하는 일 |
|---|---|---|
| `venfit-build` | **없음**(네임스페이스 기본 서비스 계정, 토큰도 안 붙임). 레지스트리 인증 파일도 없음 | 테스트, Semgrep, Trivy(비밀정보·IaC), 빌드(이미지 파일로만), 취약점 검사·SBOM, 차단 게이트 |
| `venfit-push` | 서비스 계정 `jenkins-push`(IRSA): 벤핏 앱 ECR 저장소 푸시·당기기, S3 `sbom` 쓰기뿐 | 게이트를 통과한 이미지 파일을 ECR에 올리고, 다이제스트를 받아 SBOM을 그 이름으로 보관 |
| 기본 에이전트 | 없음(토큰 안 붙임) | 다이제스트를 바꾸는 venfit-deploy PR 올리기(GitHub 앱 토큰, 1시간짜리) |

빌드 파드에서 푸시 파드로는 Jenkins `stash`/`unstash`로 이미지 파일(`image.tar`)과 SBOM만 넘긴다. 동시 에이전트가 1개(`containerCap = 1`)라 두 파드가 차례로 뜬다.

두 파드 틀은 `nodeUsageMode = "EXCLUSIVE"`라 라벨을 지정한 단계만 받는다. `agent any` 단계는 기본 에이전트에서 돈다. 차트가 세 틀에 모두 붙이는 라벨 `jenkins-jenkins-agent`는 푸시 파드에도 맞으므로 Jenkinsfile에 쓰지 않는다.

## 결정

| 항목 | 정한 것 | 이유 |
|---|---|---|
| 빌더 | **BuildKit rootless** `moby/buildkit:v0.35.2-rootless` | 특권(privileged)·Docker 소켓 없이 빌드한다. Kaniko(GoogleContainerTools/kaniko)는 2025-06에 보관(archived)되어 관리가 끝났다 |
| 빌드 결과 | 레지스트리가 아니라 이미지 파일(`--output type=docker,dest=image.tar`) | 빌드 파드에 푸시 권한이 없으므로 |
| 정적 분석 | `semgrep/semgrep:1.190.0`, 규칙 `p/default`, ERROR가 있으면 중단 | 배포 계획서 2단계 |
| 비밀정보·IaC | `aquasec/trivy:0.77.0`(CI와 같은 버전) `trivy fs --scanners secret,misconfig`, HIGH 이상이면 중단 | 배포 계획서 3단계 |
| 취약점·SBOM | 같은 Trivy로 이미지 파일(`--input image.tar`)을 검사. 수정판이 있는 HIGH·CRITICAL이면 중단(`--ignore-unfixed --exit-code 1`). SBOM은 CycloneDX | 배포 계획서 5·6단계. 클러스터 안 Trivy Operator는 SBOM을 만들지 않는다(venfit-deploy) |
| 푸시 | `quay.io/skopeo/stable:v1.25.1-immutable` `skopeo copy docker-archive:… docker://…` | 데몬 없이 이미지 파일을 올리고 다이제스트를 파일로 준다(`--digestfile`) |
| 배포 기준 | **다이제스트**(`@sha256:…`). 태그는 빌드마다 새로 붙이고 덮어쓸 수 없다(ECR IMMUTABLE) | 같은 이름에 다른 이미지가 올라가도 모르고 배포되는 일을 막는다 |
| 배포 기록 | Jenkins가 venfit-deploy에 **PR을 올리고 사람이 병합**한다. 자격 증명은 **GitHub 앱** | main은 자동 검사를 통과해야 병합된다. 배포 키로는 PR을 만들 수 없고, 개인 토큰은 사람 계정에 묶인다 |
| 예외 | 앱 레포의 `.trivyignore.yaml`(취약점 ID, `statement`에 사유·승인자, `expired_at` 기한), Semgrep은 그 줄에 `# nosemgrep: <규칙> -- 사유`. 예외는 PR 리뷰로 승인 | 배포 계획서 "게이트 예외: 승인자·사유·기한" |

## 파드 구성

| 파드 | 컨테이너 | 보안 |
|---|---|---|
| 둘 다 | `jnlp`(Jenkins 연결, 차트 기본) | 차트 기본 |
| `venfit-build` | `buildkit`: `buildkitd`가 떠 있고 `buildctl`로 빌드 | 사용자 1000, 루트 파일 시스템 읽기 전용. **seccomp·AppArmor 풀림**, 권한 상승 막기 없음(rootlesskit이 사용자 이름공간을 만든다. BuildKit 공식 쿠버네티스 예시와 같다) |
| `venfit-build` | `trivy`, `semgrep`: `sleep`으로 대기, Jenkins가 명령을 넣는다 | 사용자 1000, 읽기 전용, 권한 모두 뺌. 쓰기는 `/tmp`(emptyDir) |
| `venfit-push` | `aws`(ECR 로그인 파일, S3 SBOM), `skopeo`(푸시) | 위와 같음 |

- 모두 우선순위 `venfit-platform`, 업무 파드(`venfit.io/tier: business`)가 있는 노드를 피한다.
- 자원: buildkit 요청 0.5 CPU·1Gi(상한 2 CPU·3Gi), semgrep 상한 1.5Gi. 큰 이미지(Spring Boot 등)가 넘치면 상한을 올린다.
- 캐시는 파드마다 비워진다(emptyDir). 빌드가 느리면 빌드 캐시를 나중에 붙인다(빌드 파드는 레지스트리 권한이 없으므로 레지스트리 캐시는 쓰지 않는다).
- Trivy 취약점 DB와 Semgrep 규칙은 빌드마다 NAT를 거쳐 받는다. 취약점 DB는 자바용까지 약 1GB라 Trivy 제한 시간을 기본 5분에서 20분으로 늘린다.

## Jenkinsfile 예시 (앱 레포에 둔다)

```groovy
pipeline {
  agent none
  options {
    skipDefaultCheckout()
    disableConcurrentBuilds()         // 앞 빌드가 늦게 끝나 배포 PR을 옛 다이제스트로 덮어쓰지 않게 한다
  }
  environment {
    // ECR_REGISTRY, SBOM_BUCKET은 Jenkins 전역 환경 변수로 들어 있다(eks_addons.tf). 계정 번호를 공개 레포에 적지 않는다
    REGION = 'ap-northeast-2'
    APP    = 'backend' // backend, frontend, agent, pdf-converter, mirror, erp-adapter, crawler
  }
  stages {
    stage('검사·빌드') {
      agent { label 'venfit-build' }   // AWS 권한 없음
      steps {
        script {
          def scmVars = checkout scm   // 직접 부르면 env.GIT_COMMIT이 채워지지 않아 결과에서 꺼낸다
          env.TAG   = "${env.BUILD_NUMBER}-${scmVars.GIT_COMMIT.take(7)}"   // ECR 태그는 덮어쓸 수 없다. 빌드마다 새 태그
          env.IMAGE = "${env.ECR_REGISTRY}/venfit-customer-a/${env.APP}:${env.TAG}"
        }
        // 1. 테스트: 앱마다 다름(예: ./gradlew test). 필요한 도구 컨테이너는 앱 레포에서 정한다
        container('semgrep') {          // 2. 정적 분석: ERROR가 있으면 중단
          // 이미지에 든 이 변수가 있으면 코드가 /src에 있다고 보고 멈춘다. Jenkins는 작업 폴더에 받는다
          sh 'env -u SEMGREP_IN_DOCKER semgrep scan --config p/default --error --severity ERROR --metrics=off'
        }
        container('trivy') {            // 3. 비밀정보·IaC: HIGH 이상이면 중단
          sh 'trivy fs --scanners secret,misconfig --severity HIGH,CRITICAL --exit-code 1 .'
        }
        container('buildkit') {         // 4. 빌드: 이미지 파일로만
          sh '''
            buildctl build --frontend dockerfile.v0 \
              --local context=. --local dockerfile=. \
              --output type=docker,name="$IMAGE",dest=image.tar
          '''
        }
        container('trivy') {            // 5. SBOM, 6. 게이트: 수정판이 있는 HIGH·CRITICAL이면 중단
          sh '''
            ignore=""; [ -f .trivyignore.yaml ] && ignore="--ignorefile .trivyignore.yaml"
            trivy image --timeout 20m --input image.tar --format cyclonedx --output sbom.cdx.json
            trivy image --timeout 20m --input image.tar $ignore --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1
          '''
        }
        stash name: 'image', includes: 'image.tar,sbom.cdx.json'
        archiveArtifacts artifacts: 'sbom.cdx.json'
      }
    }
    stage('푸시') {
      agent { label 'venfit-push' }    // 이 파드만 IRSA jenkins-push
      steps {
        unstash 'image'
        container('aws') {
          sh '''
            set +x   # 켜 두면 비밀번호가 빌드 로그에 찍힌다
            pw=$(aws ecr get-login-password --region "$REGION")
            auth=$(printf 'AWS:%s' "$pw" | base64 | tr -d '\\n')
            printf '{"auths":{"%s":{"auth":"%s"}}}' "$ECR_REGISTRY" "$auth" > /docker-config/config.json
          '''
        }
        container('skopeo') {           // 7. 게이트를 통과한 이미지 파일만 올리고 다이제스트를 받는다
          sh 'skopeo copy --authfile /docker-config/config.json --digestfile digest.txt docker-archive:image.tar "docker://$IMAGE"'
        }
        script { env.DIGEST = readFile('digest.txt').trim() }   // sha256:...
        container('aws') {              // SBOM은 다이제스트 이름으로 보관(주 1회 재검사가 읽는다)
          sh 'aws s3 cp sbom.cdx.json "s3://$SBOM_BUCKET/$APP/${DIGEST#sha256:}.cdx.json"'
        }
        archiveArtifacts artifacts: 'digest.txt'
      }
    }
    stage('배포 기록') {
      agent any                         // 기본 에이전트(AWS 권한 없음). 빌드·푸시 파드는 라벨 없는 단계를 받지 않는다
      steps {
        // venfit-deploy에 다이제스트를 바꾸는 PR을 올린다. 사람이 병합하면 Argo CD가 그 다이제스트로 배포한다.
        // 이미지는 이미 ECR에 있으므로, 여기서 실패하면 빌드를 '불안정'으로만 남기고 사람이 digest.txt로 PR을 연다.
        catchError(buildResult: 'UNSTABLE', stageResult: 'FAILURE') {
          withCredentials([usernamePassword(credentialsId: 'github-deploy', usernameVariable: 'GH_APP', passwordVariable: 'GH_TOKEN')]) {
            sh '''
              git clone --depth 1 https://github.com/refactory-lgcns6th/venfit-deploy.git deploy
              bash deploy/scripts/open_image_pr.sh "$APP" "$DIGEST"
            '''
          }
        }
      }
    }
  }
}
```

- 브랜치마다 도는 작업이면 '푸시'와 '배포 기록'에 main만 도는 조건(`when`)을 둔다(venfit-backend `Jenkinsfile` 참고).
- `Dockerfile`이 레포 맨 위가 아니면 `--local context=<폴더> --local dockerfile=<폴더>`로 바꾼다.
- 빌드 단계는 `RUN`마다 사용자 이름공간 안의 root(밖에서는 사용자 1000)로 돈다. 노드 권한은 없다.
- 빌드 파드는 레지스트리 인증이 없으므로 `FROM` 베이스 이미지는 공개 이미지(Docker Hub 공식, `public.ecr.aws`, `gcr.io/distroless`)만 쓴다.
- 가장 큰 이미지는 `pdf-converter`다(이미지 파일 약 1.4GB). 노트북에서 빌드 파드와 같은 상한(buildkit 3Gi, trivy 1Gi)으로 만들고 SBOM까지 뽑았고 메모리 때문에 꺼지지 않았다. 빌드하는 동안 노드 디스크를 약 8GB 쓴다(BuildKit 4.2GB, 이미지 파일 1.4GB, Trivy 1.9GB).
- `stash`한 이미지 파일은 Jenkins 컨트롤러 볼륨(`gp3-ci`)을 거친다. 이미지가 크면(1GB 이상) 볼륨 크기를 본다.

예외 파일 예시(앱 레포 `.trivyignore.yaml`):

```yaml
vulnerabilities:
  - id: CVE-0000-00000
    statement: "수정판 없음, 쓰지 않는 기능. 승인: <승인자>, PR #00"
    expired_at: 2027-01-22
```

## 배포 기록 (venfit-deploy PR)

1. Jenkins가 venfit-deploy `scripts/open_image_pr.sh`를 부른다. 이 스크립트가 그 ECR 저장소를 쓰는 `apps/*/kustomization.yaml`의 `digest`를 바꾼다.
2. 앱마다 브랜치 `jenkins/<앱>-image` 하나를 쓴다. 병합 전에 새 이미지가 나오면 열려 있는 PR이 새 다이제스트로 바뀐다. **이 브랜치에 사람이 커밋하지 않는다**(덮어쓴다).
3. 사람이 PR을 병합하면 Argo CD가 배포한다. Argo CD에 등록하지 않은 앱은 병합해도 배포되지 않는다.

### GitHub 앱 준비 (사람, 한 번)

1. 조직 관리자가 조직 설정 → Developer settings → GitHub Apps에서 앱을 만든다. Webhook은 끄고, 레포 권한은 **Contents: Read and write**, **Pull requests: Read and write**만 준다.
2. **`venfit-deploy` 하나에만** 설치한다(Only select repositories).
3. 앱의 비밀 키(`.pem`)를 만들어 Jenkins가 읽는 PKCS#8 형식으로 바꾼다.
   ```
   openssl pkcs8 -topk8 -inform PEM -outform PEM -nocrypt -in <받은 키>.pem -out github-app.pem
   ```
4. 1/12 apply 뒤 Secrets Manager `venfit-customer-a/github-deploy`에 JSON으로 넣는다. App ID는 따옴표로 감싸고, 키의 줄바꿈은 `\n`으로 적는다(아래 `jq`가 해 준다). **Git Bash에서** 돌린다. PowerShell 5.1의 `>`는 파일을 UTF-16으로 저장해 값이 깨진다.
   ```
   jq -n --arg id "<App ID>" --rawfile key github-app.pem '{app_id: $id, private_key: $key}' > github-deploy.json
   aws secretsmanager put-secret-value --secret-id venfit-customer-a/github-deploy --secret-string file://github-deploy.json
   ```
5. 두 `.pem` 파일과 `github-deploy.json`을 지운다. 레포에 커밋하지 않는다.
6. venfit-deploy의 `platform`이 동기화되면 확인한다: `kubectl -n cicd get externalsecret github-deploy`가 Ready, Jenkins 화면의 Credentials에 `github-deploy`가 보인다.

- 키가 새면 GitHub 앱 화면에서 그 키를 지우고 새로 만든다. 앱은 venfit-deploy에만 쓸 수 있고 main에는 자동 검사 없이 병합할 수 없다. 다만 필수 리뷰가 없어, 검사를 통과한 PR은 이 키로도 병합할 수 있다. 사람이 병합하는 것은 약속이다.
- 1/23 정리 때 GitHub 앱도 지운다.

## 확인

- 12/22 사전 점검 `30_verify` 5번:
  - "BuildKit rootless 빌드(권한 없음)": 같은 이미지·같은 보안 설정, 서비스 계정 토큰 없이 노드(AL2023)에서 `RUN`이 있는 빌드를 이미지 파일로 만든다(`precheck/manifests/build.yaml`).
  - "ECR 푸시(jenkins-push IRSA)": 푸시 권한을 확인한다(`precheck/manifests/ecr-push.yaml`).
- GitHub 앱 자격 증명으로 PR이 올라가는지는 1/12 이후 첫 빌드에서 본다. 그 전에는 스크립트 시험과 차트 렌더, 플러그인 버전 조합만 확인했다.
- Jenkins 안에서 두 파드 틀이 뜨고 `stash`로 넘어가는지는 1/12 첫 Jenkinsfile에서 본다. `agent any` 단계가 기본 에이전트에서 도는지도 함께 본다.

## 확인 필요

- 게이트 예외 승인자(누가 `.trivyignore.yaml`·`nosemgrep` PR을 승인하나).
- GitHub 앱을 만들 조직 관리자. 앱이 준비되기 전에는 사람이 `digest.txt`를 보고 venfit-deploy PR을 연다.
- venfit-frontend와 venfit-agent는 `Jenkinsfile`로 이미지를 하나씩(`frontend`, `agent`) 만든다. venfit-agent에는 PDF 변환 이미지(`pdf-converter`)를 만드는 `Jenkinsfile.converter`가 하나 더 있다. Jenkins 작업을 따로 만들고 Script Path를 이 파일로 둔다. venfit-backend는 `Jenkinsfile` 하나로 이미지 넷을 만들고, Jenkins 작업 이름(`backend`, `erp-adapter`, `mirror`, `crawler`)이 만들 이미지를 정한다.
- 세 레포의 Jenkins 작업은 브랜치마다 도는 작업(Multibranch)이 아니라 일반 Pipeline(`*/main`)으로 만든다. 바뀐 것이 없을 때 건너뛰기는 커밋 확인(`pollSCM`, 5분마다. `pdf-converter`는 한 시간마다)으로 시작한 빌드에만 된다.

출처: https://github.com/moby/buildkit/blob/v0.35.2/docs/rootless.md, https://github.com/moby/buildkit/blob/v0.35.2/examples/kubernetes/job.rootless.yaml, https://github.com/semgrep/semgrep/releases/tag/v1.190.0, https://quay.io/repository/skopeo/stable, https://github.com/containers/skopeo/blob/main/docs/skopeo-copy.1.md(`--digestfile`), https://trivy.dev/latest/docs/configuration/filtering/(`.trivyignore.yaml`), Jenkins Helm 차트 jenkins-5.15.15 `values.yaml`(`additionalAgents`)·`templates/_helpers.tpl`(에이전트 서비스 계정), https://github.com/jenkinsci/github-branch-source-plugin/blob/master/docs/github-app.adoc, https://jenkinsci.github.io/kubernetes-credentials-provider-plugin/examples/(GitHub App).
