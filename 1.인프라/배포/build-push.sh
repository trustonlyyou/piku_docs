#!/usr/bin/env bash
# 로컬(Mac)에서 운영 이미지 3개를 linux/amd64로 빌드해 GHCR에 올린다. 서버에서는 build 하지 않는다.
# 사용: ./build-push.sh [api|admin|store ...]   (인자가 없으면 셋 다)
# 먼저: docker login ghcr.io -u trustonlyyou   (비밀번호 자리에 write:packages 권한의 GitHub 토큰)
# 각 저장소는 커밋된 상태(HEAD)로 빌드한다. 커밋 안 한 변경은 이미지에 들어가지 않는다.
set -euo pipefail

ROOT="${PIKU_ROOT:-$HOME/project/piku-project}"
REG="ghcr.io/trustonlyyou"
PLATFORM="linux/amd64"   # EC2 t3.small은 x86_64. Apple Silicon 기본 빌드(arm64)는 서버에서 돌지 않는다
targets=("$@"); [ ${#targets[@]} -eq 0 ] && targets=(api admin store)

tag_of() { git -C "$1" rev-parse --short HEAD; }

for t in "${targets[@]}"; do
  case "$t" in
    api)
      dir="$ROOT/piku_api"; image="$REG/piku-api"
      # jar는 밖에서 만든다(Dockerfile이 build/libs/*.jar만 복사). bootJar는 테스트까지 돈다
      (cd "$dir" && ./gradlew bootJar -q)
      # 프로그램 버전(커밋 번호)을 이미지에 넣는다. 뽑기 기록과 기록 사슬에 남는다 (CR-21)
      docker build --platform "$PLATFORM" --build-arg APP_VERSION="$(tag_of "$dir")" -t "$image:latest" -t "$image:$(tag_of "$dir")" "$dir"
      ;;
    admin|store)
      [ "$t" = admin ] && dir="$ROOT/piku_admin" || dir="$ROOT/piku_shop"
      image="$REG/piku-$t"
      # 커밋된 파일만 보내 node_modules·.env.local이 섞이지 않게
      git -C "$dir" archive --format=tar HEAD | docker build --platform "$PLATFORM" -t "$image:latest" -t "$image:$(tag_of "$dir")" -
      ;;
    *) echo "모르는 대상: $t (api|admin|store)"; exit 1 ;;
  esac
  docker push "$image:latest"
  docker push "$image:$(tag_of "$dir")"
  echo "== $t: $image:latest, :$(tag_of "$dir")"
done
