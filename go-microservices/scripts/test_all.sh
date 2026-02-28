#!/bin/bash
# test_all.sh - Script de prueba completo
# Uso: chmod +x scripts/test_all.sh && ./scripts/test_all.sh
set -e
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
USER_SERVICE="http://localhost:8080"
BOOK_SERVICE="http://localhost:8081"
ORDER_SERVICE="http://localhost:8082"
echo -e "${BLUE}=== Go Microservices Test Suite ===${NC}"
echo -e "${YELLOW}Health Checks${NC}"
curl -s "$USER_SERVICE/health" | jq .
curl -s "$BOOK_SERVICE/health" | jq .
curl -s "$ORDER_SERVICE/health" | jq .
echo -e "${YELLOW}1. Registrar usuario${NC}"
curl -s -X POST "$USER_SERVICE/register" -H "Content-Type: application/json" -d '{"email":"test@example.com","password":"password123","name":"Test User"}' | jq .
echo -e "${YELLOW}2. Login${NC}"
LOGIN=$(curl -s -X POST "$USER_SERVICE/login" -H "Content-Type: application/json" -d '{"email":"test@example.com","password":"password123"}')
echo $LOGIN | jq .
TOKEN=$(echo $LOGIN | jq -r '.token')
[ "$TOKEN" = "null" ] || [ -z "$TOKEN" ] && { echo -e "${RED}ERROR: No token${NC}"; exit 1; }
echo -e "${GREEN}Token: ${TOKEN:0:50}...${NC}"
echo -e "${YELLOW}3. Ver perfil${NC}"
curl -s "$USER_SERVICE/profile" -H "Authorization: Bearer $TOKEN" | jq .
echo -e "${YELLOW}4. Listar libros${NC}"
BOOKS=$(curl -s "$BOOK_SERVICE/books")
echo $BOOKS | jq .
BOOK_ID=$(echo $BOOKS | jq -r '.[0].id')
[ "$BOOK_ID" = "null" ] || [ -z "$BOOK_ID" ] && { echo -e "${RED}ERROR: No books${NC}"; exit 1; }
echo -e "${GREEN}Book ID: $BOOK_ID${NC}"
echo -e "${YELLOW}5. Crear pedido (gRPC GetBook + HTTP DecreaseStock)${NC}"
ORDER=$(curl -s -X POST "$ORDER_SERVICE/orders" -H "Content-Type: application/json" -H "Authorization: Bearer $TOKEN" -d "{\"book_id\":\"$BOOK_ID\",\"quantity\":2}")
echo $ORDER | jq .
echo -e "${YELLOW}6. Ver mis pedidos${NC}"
curl -s "$ORDER_SERVICE/orders" -H "Authorization: Bearer $TOKEN" | jq .
echo -e "${YELLOW}7. Verificar stock reducido${NC}"
curl -s "$BOOK_SERVICE/books/$BOOK_ID" | jq '{title,stock}'
echo -e "${YELLOW}8. Error: sin token (debe dar 401)${NC}"
curl -s "$ORDER_SERVICE/orders" | jq .
echo -e "${YELLOW}9. Error: stock insuficiente (debe dar 409)${NC}"
curl -s -X POST "$ORDER_SERVICE/orders" -H "Content-Type: application/json" -H "Authorization: Bearer $TOKEN" -d "{\"book_id\":\"$BOOK_ID\",\"quantity\":9999}" | jq .
echo -e "${GREEN}=== Tests completados ===${NC}"
