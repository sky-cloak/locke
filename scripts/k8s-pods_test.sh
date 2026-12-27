#!/usr/bin/env bash
# Starts the pods of benchmark/k8s and of the operator test database on a throwaway kind
# cluster, each with the image, user, read-only root filesystem, volumes and command its
# manifest gives it. Only what ties a pod to the real rig is removed: node selectors,
# affinity, tolerations, resource sizes and the Keycloak replica count.
#
# The bench images are built from benchmark/k8s/images and replace any local images with
# the same tags.
#
# Needs docker, kind, kubectl and yq (v4).
#
#   ./scripts/k8s-pods_test.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BENCH="$ROOT/benchmark/k8s"
NS=locke-bench
CLUSTER=pods-test
KCB_VERSION=26.6.0-SNAPSHOT
KCB_URL="https://github.com/keycloak/keycloak-benchmark/releases/download/$KCB_VERSION"
# The release assets can be replaced under the same name, so their content is pinned here.
KCB_DATASET_SHA256=05bed247d2e0b721cf1b5b8fb5781a063bce031e39bd9aaf3e3169a4d64df745
KCB_DIST_SHA256=3db1320ce84a5dacddce51ada3b9d21420cdc40307ba1954647c9b5de2387ce8
REG=ghcr.io/sky-cloak
WORK="$(mktemp -d)"
export KUBECONFIG="$WORK/kubeconfig"

k(){ kubectl -n "$NS" "$@"; }
say(){ echo; echo "== $* =="; }

finish(){
  status=$?
  if [ "$status" -ne 0 ]; then
    kubectl get pods -A || true
    for ns in "$NS" operator-db; do
      for pod in $(kubectl get pods -n "$ns" -o name 2>/dev/null); do
        echo "---- $ns $pod"
        kubectl describe -n "$ns" "$pod" | tail -20 || true
        kubectl logs -n "$ns" "$pod" --all-containers --tail=60 || true
      done
    done
  fi
  kind delete cluster --name "$CLUSTER" || true
  rm -rf "$WORK"
  exit "$status"
}
trap finish EXIT

render(){ # <manifest>
  yq 'del(.spec.nodeSelector, .spec.tolerations, .spec.containers[]?.resources,
          .spec.template.spec.nodeSelector, .spec.template.spec.tolerations,
          .spec.template.spec.affinity, .spec.template.spec.containers[]?.resources)
      | (select(.kind == "StatefulSet" and .metadata.name == "kc-*") | .spec.replicas) = 0' "$1"
}
apply(){ render "$BENCH/$1" | kubectl apply -f -; }

retry(){ # <command...>
  for _ in $(seq 1 60); do "$@" && return 0; sleep 5; done
  return 1
}
rolled_out(){ k rollout status "$1" --timeout=600s; }
start(){ k scale sts "$1" --replicas=1; rolled_out "sts/$1"; }
gone(){ local pods; pods=$(k get pods -l "app=$1" -o name) && [ -z "$pods" ]; }
stop(){ k scale sts "$1" --replicas=0; retry gone "$1"; }

stores_ready(){
  rolled_out deploy/postgres
  rolled_out deploy/redis
  retry k exec deploy/postgres -- psql -h 127.0.0.1 -U keycloak -d keycloak -c 'select 1'
  retry k exec deploy/redis -- redis-cli set probe 1
}
fresh_stores(){ k rollout restart deploy/postgres deploy/redis; stores_ready; }

import_realm(){ # <service>
  local code
  code=$(k exec loadgen -- sh -c \
    "TOK=\$(curl -s -d 'client_id=admin-cli&username=admin&password=admin&grant_type=password' \
      http://$1:8080/realms/master/protocol/openid-connect/token | sed -E 's/.*\"access_token\":\"([^\"]+)\".*/\1/'); \
     curl -s -o /dev/null -w '%{http_code}' -X POST -H \"Authorization: Bearer \$TOK\" \
      -H 'Content-Type: application/json' -d @/realm.json http://$1:8080/admin/realms")
  echo "realm import on $1: $code"
  [ "$code" = 201 ]
}

load(){ # <service>, with the bench realm already imported
  local out
  k cp "$BENCH/write-load.sh" loadgen:/tmp/write-load.sh
  out=$(k exec loadgen -- sh /tmp/write-load.sh "$1" 1 20 2)
  echo "$out"
  grep -q 'users_created=[1-9]' <<<"$out"
  grep -q 'KCBRESULT ups=1 rps=' <<<"$out"
}

say "build the bench images"
curl -fsSL -o "$WORK/dataset.jar" "$KCB_URL/keycloak-benchmark-dataset-$KCB_VERSION.jar"
curl -fsSL -o "$WORK/kcb.tar.gz" "$KCB_URL/keycloak-benchmark-$KCB_VERSION.tar.gz"
sha256sum -c <<SUMS
$KCB_DATASET_SHA256  $WORK/dataset.jar
$KCB_DIST_SHA256  $WORK/kcb.tar.gz
SUMS
tar xzf "$WORK/kcb.tar.gz" -C "$WORK"
cp -R "$BENCH/images" "$WORK/images"
cp "$WORK/dataset.jar" "$WORK/images/dataset.jar"
cp "$WORK/keycloak-benchmark-$KCB_VERSION/lib/keycloak-benchmark-$KCB_VERSION.jar" "$WORK/images/kcb.jar"
kind create cluster --name "$CLUSTER" --wait 180s
while read -r file tag; do
  docker build -f "$WORK/images/Dockerfile.$file" -t "$REG/$tag" "$WORK/images"
  [ "$(docker image inspect -f '{{.Config.User}}' "$REG/$tag")" = 1000 ]
  kind load docker-image --name "$CLUSTER" "$REG/$tag"
  docker image rm "$REG/$tag"
done <<'IMAGES'
loadgen locke-bench-loadgen:1
vanilla-2635 locke-bench-vanilla:26.3.5
vanilla locke-bench-vanilla:26.6.1
vanilla-2663 locke-bench-vanilla:26.6.3
locke-2635 locke-bench-locke:26.3.5
locke locke-bench-locke:26.6.1
locke-2662 locke-bench-locke:26.6.2
locke-2662-fix locke-bench-locke:26.6.2-2
locke-2663 locke-bench-locke:26.6.3-2
IMAGES

say "00-base, 10-loadgen"
apply 00-base.yaml
apply 10-loadgen.yaml
apply 30-realm-cm.yaml
k create configmap dataset-provider --from-file=keycloak-benchmark-dataset.jar="$WORK/dataset.jar"
stores_ready
k wait --for=condition=Ready pod/loadgen --timeout=600s

say "40-a3-infinispan"
apply 40-a3-infinispan.yaml
start kc-a3
load kc-a3
stop kc-a3

say "50-b3-locke-redis, then an image change on every container"
fresh_stores
apply 50-b3-locke-redis.yaml
start kc-b3
load kc-b3
k set image sts/kc-b3 "*=$REG/locke:26.6.1-2"
rolled_out sts/kc-b3
[ "$(k get pod kc-b3-0 -o jsonpath='{.spec.initContainers[0].image}')" = "$REG/locke:26.6.1-2" ]
stop kc-b3

for manifest in v3-a3:kc-a3 v3-b3:kc-b3 v4-b-fix:kc-b3; do
  say "${manifest%:*}"
  fresh_stores
  k delete sts "${manifest#*:}"
  apply "${manifest%:*}.yaml"
  start "${manifest#*:}"
  import_realm "${manifest#*:}"
  stop "${manifest#*:}"
done

say "mig-vanilla to mig-locke, under the same database"
fresh_stores
apply mig-vanilla.yaml
start kc-mig
import_realm kc-mig
apply mig-locke.yaml
start kc-mig
stop kc-mig

for stack in vanilla locke; do
  say "$stack upgrade 26.3.5 to 26.6.1"
  fresh_stores
  apply "mig-$stack.yaml"
  k set image sts/kc-mig "*=$REG/locke-bench-$stack:26.3.5"
  start kc-mig
  k set image sts/kc-mig "*=$REG/locke-bench-$stack:26.6.1"
  rolled_out sts/kc-mig
  stop kc-mig
done

say "locke-bench-locke:26.6.2"
fresh_stores
k set image sts/kc-mig "*=$REG/locke-bench-locke:26.6.2"
start kc-mig
stop kc-mig

say "azure-bench"
k delete deploy/postgres deploy/redis pod/loadgen sts/kc-a3 sts/kc-b3 --wait
apply azure-bench.yaml
stores_ready
k wait --for=condition=Ready pod/loadgen --timeout=600s
for app in kc-a3 kc-b3; do
  fresh_stores
  start "$app"
  import_realm "$app"
  load "$app"
  stop "$app"
done

say "redis-cluster"
apply redis-cluster.yaml
rolled_out sts/rediscluster
# shellcheck disable=SC2016 # expanded inside the pod
retry k exec rediscluster-0 -- sh -c 'redis-cli --cluster create $(for i in 0 1 2 3 4 5; do getent hosts rediscluster-$i.rediscluster | awk "{print \$1\":6379\"}"; done) --cluster-replicas 1 --cluster-yes'
retry sh -c "kubectl -n $NS exec rediscluster-0 -- redis-cli cluster info | grep -q cluster_state:ok"

say "90-runner"
# A short stand-in for the hours-long matrix, doing what the matrix asks of the runner pod.
cat > "$WORK/matrix-all.sh" <<'RUNNER'
set -eu
kubectl get pods -n locke-bench
kubectl exec -n locke-bench loadgen -- true
kubectl cp /scripts/matrix-all.sh locke-bench/loadgen:/tmp/runner-probe.sh
test -w "$HOME"
mktemp
echo RUNNER-OK
RUNNER
k create configmap bench-scripts --from-file="$WORK/matrix-all.sh"
apply 90-runner.yaml
k wait --for=jsonpath='{.status.phase}'=Succeeded pod/bench-runner --timeout=600s
# the pod's command pipes into tee, so only the log shows whether the script got to its end
k logs bench-runner | grep RUNNER-OK

say "operator test database"
kubectl create namespace operator-db
kubectl apply -n operator-db -f "$ROOT/operator/src/test/resources/example-db-secret.yaml"
kubectl apply -n operator-db -f "$ROOT/operator/src/test/resources/example-postgres.yaml"
kubectl rollout status -n operator-db sts/postgresql-db --timeout=600s
# shellcheck disable=SC2016 # expanded inside the pod
retry kubectl exec -n operator-db postgresql-db-0 -- sh -c \
  'PGPASSWORD="$POSTGRESQL_PASSWORD" psql -h 127.0.0.1 -U "$POSTGRESQL_USER" -d keycloak -c "select 1"'

say "all pods started"
