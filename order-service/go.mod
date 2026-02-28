module github.com/example/go-microservices/order-service
go 1.21
require (
	github.com/golang-jwt/jwt/v5 v5.2.0
	github.com/gorilla/mux v1.8.1
	github.com/jackc/pgx/v5 v5.5.3
	google.golang.org/grpc v1.62.0
	google.golang.org/protobuf v1.33.0
	github.com/example/go-microservices/proto/book v0.0.0
)
replace github.com/example/go-microservices/proto/book => ../proto/book
require (
	github.com/jackc/pgpassfile v1.0.0 // indirect
	github.com/jackc/pgservicefile v0.0.0-20231201235250-de7065d787b7 // indirect
	github.com/jackc/puddle/v2 v2.2.1 // indirect
	golang.org/x/net v0.21.0 // indirect
	golang.org/x/sync v0.6.0 // indirect
	golang.org/x/sys v0.17.0 // indirect
	golang.org/x/text v0.14.0 // indirect
	google.golang.org/genproto/googleapis/rpc v0.0.0-20240221002015-b0ce06bbee7c // indirect
)
