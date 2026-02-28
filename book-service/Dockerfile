FROM golang:1.21-alpine AS builder
RUN apk add --no-cache git ca-certificates
WORKDIR /workspace
COPY proto/book /workspace/proto/book
COPY book-service /workspace/book-service
WORKDIR /workspace/book-service
RUN go mod download
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-w -s" -o /app/server ./cmd/main.go
FROM alpine:3.19
RUN apk add --no-cache ca-certificates tzdata wget
RUN addgroup -S appgroup && adduser -S appuser -G appgroup
WORKDIR /app
COPY --from=builder /app/server .
COPY book-service/migrations/ ./migrations/
USER appuser
EXPOSE 8081 9091
CMD ["./server"]
