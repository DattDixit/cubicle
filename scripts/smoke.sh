#!/usr/bin/env bash
# Smoke test: create a Sandbox on gVisor, prove it is gVisor, exec, write+read a file, delete. Prints step timings.
set -euo pipefail
NAME=smoke-$(date +%s)-$RANDOM
IMAGE=${SMOKE_IMAGE:-python:3.12-slim}
now() { date +%s.%N; }
T0=$(now)
lap() { local s=$1 label=$2; awk -v a="$s" -v b="$(now)" -v l="$label" 'BEGIN{printf "  %-10s %6.2fs\n", l, b-a}'; }
fail() { echo "FAIL: $*" >&2; kubectl delete sandbox "$NAME" --ignore-not-found --wait=false >/dev/null 2>&1; exit 1; }

echo "smoke: $NAME"
s=$(now)
kubectl apply -f - >/dev/null <<YAML
apiVersion: agents.x-k8s.io/v1beta1
kind: Sandbox
metadata:
  name: $NAME
spec:
  podTemplate:
    spec:
      runtimeClassName: sandbox-local
      containers:
      - name: main
        image: $IMAGE
        command: ["sleep", "infinity"]
YAML
kubectl wait "sandbox/$NAME" --for=condition=Ready --timeout=300s >/dev/null || fail "sandbox not Ready"
SEL=$(kubectl get sandbox "$NAME" -o jsonpath='{.status.selector}')
POD=$(kubectl get pod -l "$SEL" -o jsonpath='{.items[0].metadata.name}')
[ -n "$POD" ] || fail "no pod for selector '$SEL'"
lap "$s" create

s=$(now)
kubectl exec "$POD" -- dmesg 2>/dev/null | grep -qi gvisor || fail "pod $POD is not running under gVisor"
lap "$s" isolation

s=$(now)
out=$(kubectl exec "$POD" -- python3 -c 'print(2+2)')
[ "$out" = "4" ] || fail "exec returned '$out', want 4"
lap "$s" exec

s=$(now)
want="cubicle $NAME"
printf '%s' "$want" | kubectl exec -i "$POD" -- sh -c 'cat > /tmp/smoke.txt'
got=$(kubectl exec "$POD" -- cat /tmp/smoke.txt)
[ "$got" = "$want" ] || fail "read back '$got', want '$want'"
lap "$s" write+read

s=$(now)
kubectl delete sandbox "$NAME" --wait=true >/dev/null
kubectl wait --for=delete "pod/$POD" --timeout=120s >/dev/null 2>&1 || true
kubectl get pod "$POD" >/dev/null 2>&1 && fail "pod $POD still exists after delete"
lap "$s" delete

lap "$T0" total
echo "PASS"
