#!/usr/bin/env bash
# End-to-end functional test against a running stack.
#   ./scripts/smoke-test.sh http://localhost:8080
#   ./scripts/smoke-test.sh "$(make -s url)"
set -uo pipefail
BASE="${1:-http://localhost:8080}"
BASE="${BASE%/}"
USER_ID="smoke-$(date +%s)"
PASS=0; FAIL=0

req() { # method path [json] -> sets CODE and BODY
  local m=$1 p=$2 d=${3:-}
  local out
  if [ -n "$d" ]; then
    out=$(curl -s -m 15 -w $'\n%{http_code}' -X "$m" -H 'content-type: application/json' -d "$d" "$BASE$p")
  else
    out=$(curl -s -m 15 -w $'\n%{http_code}' -X "$m" "$BASE$p")
  fi
  CODE=${out##*$'\n'}; BODY=${out%$'\n'*}
}
check() { # description condition
  if eval "$2"; then PASS=$((PASS+1)); printf '  \033[32mPASS\033[0m %s\n' "$1"
  else FAIL=$((FAIL+1)); printf '  \033[31mFAIL\033[0m %s  (code=%s body=%s)\n' "$1" "$CODE" "${BODY:0:200}"; fi
}
jq_() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)" <<<"$BODY"; }

echo "Target: $BASE   user: $USER_ID"

echo "Frontend"
req GET /;            check "storefront HTML served"            '[ "$CODE" = 200 ] && grep -q JasimCart <<<"$BODY"'
req GET /app.js;      check "static assets served"              '[ "$CODE" = 200 ]'

echo "Product service"
req GET /api/products; check "list products"                    '[ "$CODE" = 200 ] && [ "$(jq_ "len(d)")" -ge 12 ]'
check "catalog metadata present"          '[ "$(jq_ "all(p[\"category\"] and p[\"icon\"] and p[\"rating\"] for p in d)")" = True ]'
STOCK_BEFORE=$(jq_ "d[0]['stock']"); PRICE=$(jq_ "d[0]['price_cents']")
req GET /api/products/1;      check "get product by id"         '[ "$CODE" = 200 ] && [ "$(jq_ "d[\"id\"]")" = 1 ]'
req GET /api/products/99999;  check "unknown product -> 404"     '[ "$CODE" = 404 ]'

echo "Cart service"
req GET /api/cart/$USER_ID;   check "empty cart"                 '[ "$CODE" = 200 ] && [ "$(jq_ "len(d[\"items\"])")" = 0 ]'
req POST /api/cart/$USER_ID/items '{"productId":1,"quantity":2}'; check "add item"        '[ "$CODE" = 201 ]'
req POST /api/cart/$USER_ID/items '{"productId":1,"quantity":1}'; check "increment item"  '[ "$(jq_ "d[\"items\"][0][\"quantity\"]")" = 3 ]'
req POST /api/cart/$USER_ID/items '{"productId":2,"quantity":1}'; check "add 2nd item"    '[ "$(jq_ "len(d[\"items\"])")" = 2 ]'
req PUT /api/cart/$USER_ID/items/2 '{"quantity":5}';             check "set quantity"    '[ "$CODE" = 200 ] && [ "$(jq_ "[i[\"quantity\"] for i in d[\"items\"] if i[\"productId\"]==2][0]")" = 5 ]'
req PUT /api/cart/$USER_ID/items/2 '{"quantity":0}';             check "quantity 0 removes item" '[ "$(jq_ "len(d[\"items\"])")" = 1 ]'
req POST /api/cart/$USER_ID/items '{"productId":2,"quantity":1}'
req DELETE /api/cart/$USER_ID/items/2;                            check "remove item"     '[ "$(jq_ "len(d[\"items\"])")" = 1 ]'
req POST /api/cart/$USER_ID/items '{"productId":-1}';             check "invalid item -> 400" '[ "$CODE" = 400 ]'
req GET '/api/cart/bad%20user';                                   check "invalid userId -> 400" '[ "$CODE" = 400 ]'

echo "Order service (checkout saga)"
req POST /api/orders "{\"user_id\":\"$USER_ID\"}"
check "checkout creates order"            '[ "$CODE" = 201 ]'
check "order total = 3 x price"           '[ "$(jq_ "d[\"total_cents\"]")" = $((PRICE*3)) ]'
ORDER_ID=$(jq_ "d['id']" 2>/dev/null)
req GET /api/products/1;   check "stock decremented by 3"   '[ "$(jq_ "d[\"stock\"]")" = $((STOCK_BEFORE-3)) ]'
req GET /api/cart/$USER_ID; check "cart cleared after order" '[ "$(jq_ "len(d[\"items\"])")" = 0 ]'
req GET "/api/orders?user_id=$USER_ID"; check "order history lists order" '[ "$(jq_ "d[0][\"id\"]")" = "$ORDER_ID" ]'
req GET /api/orders/$ORDER_ID;          check "get order by id"           '[ "$CODE" = 200 ] && [ "$(jq_ "len(d[\"items\"])")" = 1 ]'
req POST /api/orders "{\"user_id\":\"$USER_ID\"}"; check "empty cart checkout -> 400" '[ "$CODE" = 400 ]'

echo "Compensation (insufficient stock rolls back earlier reservations)"
req GET /api/products/2; S2=$(jq_ "d['stock']")
req GET /api/products/3; S3=$(jq_ "d['stock']")
req POST /api/cart/$USER_ID/items '{"productId":2,"quantity":1}'
req POST /api/cart/$USER_ID/items "{\"productId\":3,\"quantity\":100}"  # product 3 has < 100
req POST /api/orders "{\"user_id\":\"$USER_ID\"}"; check "oversell rejected -> 409" '[ "$CODE" = 409 ]'
req GET /api/products/2; check "product 2 reservation released" '[ "$(jq_ "d[\"stock\"]")" = "$S2" ]'
req GET /api/products/3; check "product 3 stock untouched"      '[ "$(jq_ "d[\"stock\"]")" = "$S3" ]'
req GET /api/cart/$USER_ID; check "cart kept after failed order" '[ "$(jq_ "len(d[\"items\"])")" = 2 ]'
req DELETE /api/cart/$USER_ID; check "clear cart -> 204" '[ "$CODE" = 204 ]'

echo
echo "Result: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
