# Go Microservices - Proyecto Educativo Completo

## Levantar el proyecto

```bash
cd go-microservices
docker-compose up --build
```

## Probar

```bash
chmod +x scripts/test_all.sh
./scripts/test_all.sh
```

## Servicios

| Servicio | Puerto HTTP | Puerto gRPC | Base de datos |
|----------|-------------|-------------|---------------|
| User Service | 8080 | - | users_db (5432) |
| Book Service | 8081 | 9091 | books_db (5433) |
| Order Service | 8082 | - | orders_db (5434) |

## Flujo de comunicacion

```
Cliente -> POST /orders -> Order Service
                              |
                              +-- gRPC GetBook(id) -------> Book Service :9091
                              |   <- {id, title, price, stock}
                              |
                              +-- Guarda pedido en orders_db
                              |
                              +-- HTTP POST /internal/stock/decrease -> Book Service :8081
```

Ver EXPLICACION_PARA_DUMMIES.md para una explicacion detallada.
