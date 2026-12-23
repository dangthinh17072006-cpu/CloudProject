#!/usr/bin/env bash
# Test validate cua POST /jobs va luu evidence. Chay trong CloudShell: bash scripts/test_validate.sh
set -u
API="${API:-https://y3oxbzxoxk.execute-api.us-east-1.amazonaws.com}"
OUT=evidence/validate_test.txt
mkdir -p evidence
D='"depot":{"lat":10.85,"lon":106.77}'
O='"lat":10.80,"lon":106.70'
FAIL=0

{
  echo "Account: $(aws sts get-caller-identity --query Account --output text)"
  echo "Region: us-east-1"
  echo "Time: $(date -u)"
} > "$OUT"

check() { # ten, ma mong doi, body
  local res code
  res=$(curl -s -w '\n%{http_code}' -X POST "$API/jobs" -H 'content-type: application/json' -d "$3")
  code=${res##*$'\n'}
  [ "$code" = "$2" ] && r=PASS || { r=FAIL; FAIL=1; }
  printf '\n[%s] %s (mong doi %s, nhan %s)\nBody: %s\nResponse: %s\n' "$r" "$1" "$2" "$code" "$3" "${res%$'\n'*}" | tee -a "$OUT"
}

check "JSON hong"            400 '{abc'
check "body la so"           400 '5'
check "orders rong"          400 "{$D,\"orders\":[]}"
check "depot rong"           400 "{\"depot\":{},\"orders\":[{$O}]}"
check "order thieu lat lon"  400 "{$D,\"orders\":[{}]}"
check "order la so"          400 "{$D,\"orders\":[1]}"
check "time_window la chu"   400 "{$D,\"orders\":[{$O,\"time_window\":[\"a\",1]}]}"
check "time_window nguoc"    400 "{$D,\"orders\":[{$O,\"time_window\":[100,1]}]}"
check "num_vehicles bang 0"  400 "{$D,\"orders\":[{$O}],\"num_vehicles\":0}"
check "demand am"            400 "{$D,\"orders\":[{$O,\"demand\":-1}]}"
check "hop le"               202 "{$D,\"orders\":[{$O}]}"

exit $FAIL