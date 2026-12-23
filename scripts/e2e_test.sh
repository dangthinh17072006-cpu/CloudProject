#!/usr/bin/env bash
# Test E2E: POST /jobs -> poll GET /jobs/{id}. Chay trong CloudShell: bash scripts/e2e_test.sh
set -uo pipefail
export AWS_PAGER="" AWS_REGION=us-east-1
API="${API:-https://y3oxbzxoxk.execute-api.us-east-1.amazonaws.com}"
TIMEOUT="${TIMEOUT:-600}"
cd "$(dirname "$0")/.."
mkdir -p evidence
OUT="evidence/e2e_$(date -u +%Y%m%dT%H%M%SZ).txt"
FAIL=0

field() { python3 -c 'import sys,json;print(json.load(sys.stdin).get(sys.argv[1],""))' "$1" 2>/dev/null; }
check() { # ten, lenh...
  local name=$1; shift
  if "$@"; then echo "[PASS] $name"; else echo "[FAIL] $name"; FAIL=1; fi
}

run_case() { # ten, trang thai mong doi, body
  local res job batch body status="" end stream url
  echo; echo "=== $1 (mong doi $2)"; echo "POST $3"
  res=$(curl -s -X POST "$API/jobs" -H 'content-type: application/json' -d "$3")
  echo "$res"
  job=$(echo "$res" | field job_id); batch=$(echo "$res" | field batch_job_id)
  if [ -z "$job" ]; then echo "[FAIL] $1: khong tao duoc job"; FAIL=1; return; fi

  end=$((SECONDS + TIMEOUT))
  while [ $SECONDS -lt $end ]; do
    body=$(curl -s "$API/jobs/$job"); status=$(echo "$body" | field status)
    echo "$(date -u +%T) $status"
    [[ $status == SUCCEEDED || $status == FAILED ]] && break
    sleep 15
  done
  echo "GET /jobs/$job"
  # bo chu ky cua presigned URL truoc khi luu vao repo
  echo "$body" | sed -E 's/\?[^"]*(X-Amz|AWSAccessKeyId)[^"]*/?<da-an>/g'
  check "$1: trang thai $2" [ "$status" = "$2" ]

  if [ "$2" = SUCCEEDED ]; then
    for k in result_url map_url; do
      url=$(echo "$body" | field $k)
      check "$1: tai duoc $k" curl -sf -o /dev/null "$url"
    done
  fi

  echo "--- CloudWatch: Batch log"
  sleep 20
  stream=$(aws batch describe-jobs --jobs "$batch" --query 'jobs[0].container.logStreamName' --output text)
  aws logs get-log-events --log-group-name /aws/batch/job --log-stream-name "$stream" \
    --query 'events[].message' --output text
  if [ "$2" = FAILED ]; then
    echo "--- CloudWatch: Lambda vrp-update-status"
    aws logs tail /aws/lambda/vrp-update-status --since 10m
  fi
}

D='"depot":{"lat":10.85,"lon":106.77}'
{
  echo "Account: $(aws sts get-caller-identity --query Account --output text)"
  echo "Region: $AWS_REGION"
  echo "Time: $(date -u)"
  echo "--- Lambda dang trien khai"
  aws lambda list-functions --query "Functions[?starts_with(FunctionName,'vrp-')].[FunctionName,LastModified]" --output text
  run_case "Job hop le" SUCCEEDED "{$D,\"orders\":[{\"lat\":10.80,\"lon\":106.70}]}"
  run_case "Ep FAILED" FAILED "{$D,\"orders\":[{\"lat\":10.80,\"lon\":106.70,\"time_window\":[0,1]}]}"
  echo; [ $FAIL = 0 ] && echo "KET QUA: PASS" || echo "KET QUA: FAIL"
} > >(tee "$OUT") 2>&1
sleep 1
echo "Da luu: $OUT"
exit $FAIL
