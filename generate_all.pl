#!/usr/bin/perl
use strict;
use warnings;
use File::Path qw(make_path);
use File::Basename;

my $B = "go-microservices";

sub wf {
    my ($path, $content) = @_;
    my $dir = dirname($path);
    make_path($dir) unless -d $dir;
    open(my $fh, ">", $path) or die "Cannot write $path: $!";
    print $fh $content;
    close($fh);
    print "OK: $path\n";
}

# ============================================================
# USER SERVICE
# ============================================================
wf("$B/user-service/go.mod", <<'EOF');
module github.com/example/go-microservices/user-service
go 1.21
require (
	github.com/golang-jwt/jwt/v5 v5.2.0
	github.com/gorilla/mux v1.8.1
	github.com/jackc/pgx/v5 v5.5.3
	golang.org/x/crypto v0.19.0
)
require (
	github.com/jackc/pgpassfile v1.0.0 // indirect
	github.com/jackc/pgservicefile v0.0.0-20231201235250-de7065d787b7 // indirect
	github.com/jackc/puddle/v2 v2.2.1 // indirect
	golang.org/x/sync v0.6.0 // indirect
	golang.org/x/text v0.14.0 // indirect
)
EOF

wf("$B/user-service/internal/model/user.go", <<'EOF');
// Package model define las estructuras de datos del dominio del User Service.
// PasswordHash tiene json:"-" para nunca exponerlo en respuestas de API.
package model
import "time"
type User struct {
	ID string `db:"id" json:"id"`
	Email string `db:"email" json:"email"`
	PasswordHash string `db:"password_hash" json:"-"`
	Name string `db:"name" json:"name"`
	CreatedAt time.Time `db:"created_at" json:"created_at"`
}
type RegisterRequest struct { Email string `json:"email"`; Password string `json:"password"`; Name string `json:"name"` }
type LoginRequest struct { Email string `json:"email"`; Password string `json:"password"` }
type LoginResponse struct { Token string `json:"token"`; User UserResponse `json:"user"` }
type UserResponse struct { ID string `json:"id"`; Email string `json:"email"`; Name string `json:"name"`; CreatedAt time.Time `json:"created_at"` }
func (u *User) ToResponse() UserResponse { return UserResponse{ID: u.ID, Email: u.Email, Name: u.Name, CreatedAt: u.CreatedAt} }
EOF

wf("$B/user-service/pkg/jwt/jwt.go", <<'EOF');
// Package jwt provee utilidades para generar y validar tokens JWT.
package jwt
import (
	"fmt"; "time"
	"github.com/golang-jwt/jwt/v5"
)
type Claims struct {
	UserID string `json:"user_id"`
	Email  string `json:"email"`
	jwt.RegisteredClaims
}
type Manager struct { secretKey string; tokenDuration time.Duration }
func NewManager(secretKey string, tokenDuration time.Duration) *Manager { return &Manager{secretKey: secretKey, tokenDuration: tokenDuration} }
func (m *Manager) Generate(userID, email string) (string, error) {
	claims := &Claims{UserID: userID, Email: email, RegisteredClaims: jwt.RegisteredClaims{ExpiresAt: jwt.NewNumericDate(time.Now().Add(m.tokenDuration)), IssuedAt: jwt.NewNumericDate(time.Now()), Issuer: "user-service"}}
	token := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	signed, err := token.SignedString([]byte(m.secretKey))
	if err != nil { return "", fmt.Errorf("jwt.Generate: %w", err) }
	return signed, nil
}
func (m *Manager) Validate(tokenString string) (*Claims, error) {
	token, err := jwt.ParseWithClaims(tokenString, &Claims{}, func(token *jwt.Token) (interface{}, error) {
		if _, ok := token.Method.(*jwt.SigningMethodHMAC); !ok { return nil, fmt.Errorf("unexpected signing method: %v", token.Header["alg"]) }
		return []byte(m.secretKey), nil
	})
	if err != nil { return nil, fmt.Errorf("jwt.Validate: %w", err) }
	claims, ok := token.Claims.(*Claims)
	if !ok || !token.Valid { return nil, fmt.Errorf("jwt.Validate: invalid token claims") }
	return claims, nil
}
EOF

wf("$B/user-service/internal/repository/user_repository.go", <<'EOF');
// Package repository implementa el acceso a la base de datos para el User Service.
package repository
import (
	"context"; "fmt"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/example/go-microservices/user-service/internal/model"
)
type UserRepository interface {
	Create(ctx context.Context, user *model.User) (*model.User, error)
	FindByEmail(ctx context.Context, email string) (*model.User, error)
	FindByID(ctx context.Context, id string) (*model.User, error)
}
type postgresUserRepository struct{ db *pgxpool.Pool }
func NewUserRepository(db *pgxpool.Pool) UserRepository { return &postgresUserRepository{db: db} }
func (r *postgresUserRepository) Create(ctx context.Context, user *model.User) (*model.User, error) {
	created := &model.User{}
	err := r.db.QueryRow(ctx, `INSERT INTO users (email, password_hash, name) VALUES ($1, $2, $3) RETURNING id, email, password_hash, name, created_at`, user.Email, user.PasswordHash, user.Name).Scan(&created.ID, &created.Email, &created.PasswordHash, &created.Name, &created.CreatedAt)
	if err != nil { return nil, fmt.Errorf("repository.Create: %w", err) }
	return created, nil
}
func (r *postgresUserRepository) FindByEmail(ctx context.Context, email string) (*model.User, error) {
	user := &model.User{}
	err := r.db.QueryRow(ctx, `SELECT id, email, password_hash, name, created_at FROM users WHERE email = $1`, email).Scan(&user.ID, &user.Email, &user.PasswordHash, &user.Name, &user.CreatedAt)
	if err != nil { return nil, fmt.Errorf("repository.FindByEmail: %w", err) }
	return user, nil
}
func (r *postgresUserRepository) FindByID(ctx context.Context, id string) (*model.User, error) {
	user := &model.User{}
	err := r.db.QueryRow(ctx, `SELECT id, email, password_hash, name, created_at FROM users WHERE id = $1`, id).Scan(&user.ID, &user.Email, &user.PasswordHash, &user.Name, &user.CreatedAt)
	if err != nil { return nil, fmt.Errorf("repository.FindByID: %w", err) }
	return user, nil
}
EOF

wf("$B/user-service/internal/service/user_service.go", <<'EOF');
// Package service implementa la logica de negocio del User Service.
package service
import (
	"context"; "errors"; "fmt"; "log/slog"; "strings"
	"golang.org/x/crypto/bcrypt"
	"github.com/example/go-microservices/user-service/internal/model"
	"github.com/example/go-microservices/user-service/internal/repository"
	"github.com/example/go-microservices/user-service/pkg/jwt"
)
var (
	ErrEmailAlreadyExists = errors.New("email already exists")
	ErrInvalidCredentials = errors.New("invalid email or password")
	ErrUserNotFound       = errors.New("user not found")
	ErrValidation         = errors.New("validation error")
)
type UserService interface {
	Register(ctx context.Context, req *model.RegisterRequest) (*model.UserResponse, error)
	Login(ctx context.Context, req *model.LoginRequest) (*model.LoginResponse, error)
	GetProfile(ctx context.Context, userID string) (*model.UserResponse, error)
}
type userService struct { repo repository.UserRepository; jwtManager *jwt.Manager; logger *slog.Logger }
func NewUserService(repo repository.UserRepository, jwtManager *jwt.Manager, logger *slog.Logger) UserService {
	return &userService{repo: repo, jwtManager: jwtManager, logger: logger}
}
func (s *userService) Register(ctx context.Context, req *model.RegisterRequest) (*model.UserResponse, error) {
	if strings.TrimSpace(req.Email) == "" || !strings.Contains(req.Email, "@") { return nil, fmt.Errorf("%w: email is invalid", ErrValidation) }
	if len(req.Password) < 8 { return nil, fmt.Errorf("%w: password must be at least 8 characters", ErrValidation) }
	if strings.TrimSpace(req.Name) == "" { return nil, fmt.Errorf("%w: name is required", ErrValidation) }
	existing, err := s.repo.FindByEmail(ctx, strings.ToLower(req.Email))
	if err == nil && existing != nil { return nil, ErrEmailAlreadyExists }
	passwordHash, err := bcrypt.GenerateFromPassword([]byte(req.Password), bcrypt.DefaultCost)
	if err != nil { return nil, fmt.Errorf("service.Register: %w", err) }
	created, err := s.repo.Create(ctx, &model.User{Email: strings.ToLower(req.Email), PasswordHash: string(passwordHash), Name: req.Name})
	if err != nil { return nil, fmt.Errorf("service.Register: %w", err) }
	s.logger.Info("user registered", slog.String("user_id", created.ID))
	response := created.ToResponse()
	return &response, nil
}
func (s *userService) Login(ctx context.Context, req *model.LoginRequest) (*model.LoginResponse, error) {
	user, err := s.repo.FindByEmail(ctx, strings.ToLower(req.Email))
	if err != nil { return nil, ErrInvalidCredentials }
	if err := bcrypt.CompareHashAndPassword([]byte(user.PasswordHash), []byte(req.Password)); err != nil { return nil, ErrInvalidCredentials }
	token, err := s.jwtManager.Generate(user.ID, user.Email)
	if err != nil { return nil, fmt.Errorf("service.Login: %w", err) }
	s.logger.Info("user logged in", slog.String("user_id", user.ID))
	return &model.LoginResponse{Token: token, User: user.ToResponse()}, nil
}
func (s *userService) GetProfile(ctx context.Context, userID string) (*model.UserResponse, error) {
	user, err := s.repo.FindByID(ctx, userID)
	if err != nil { return nil, ErrUserNotFound }
	response := user.ToResponse()
	return &response, nil
}
EOF

wf("$B/user-service/internal/middleware/auth.go", <<'EOF');
// Package middleware provee middlewares HTTP para el User Service.
package middleware
import (
	"context"; "encoding/json"; "net/http"; "strings"
	"github.com/example/go-microservices/user-service/pkg/jwt"
)
type contextKey string
const (UserIDKey contextKey = "user_id"; UserEmailKey contextKey = "user_email")
func AuthMiddleware(jwtManager *jwt.Manager) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			authHeader := r.Header.Get("Authorization")
			if authHeader == "" { writeError(w, http.StatusUnauthorized, "authorization header is required"); return }
			parts := strings.SplitN(authHeader, " ", 2)
			if len(parts) != 2 || strings.ToLower(parts[0]) != "bearer" { writeError(w, http.StatusUnauthorized, "authorization header format must be: Bearer <token>"); return }
			claims, err := jwtManager.Validate(parts[1])
			if err != nil { writeError(w, http.StatusUnauthorized, "invalid or expired token"); return }
			ctx := context.WithValue(r.Context(), UserIDKey, claims.UserID)
			ctx = context.WithValue(ctx, UserEmailKey, claims.Email)
			next.ServeHTTP(w, r.WithContext(ctx))
		})
	}
}
func GetUserIDFromContext(ctx context.Context) (string, bool) { userID, ok := ctx.Value(UserIDKey).(string); return userID, ok }
func writeError(w http.ResponseWriter, statusCode int, message string) {
	w.Header().Set("Content-Type", "application/json"); w.WriteHeader(statusCode)
	json.NewEncoder(w).Encode(map[string]string{"error": message})
}
EOF

wf("$B/user-service/internal/handler/user_handler.go", <<'EOF');
// Package handler implementa los handlers HTTP del User Service.
package handler
import (
	"encoding/json"; "errors"; "log/slog"; "net/http"
	"github.com/example/go-microservices/user-service/internal/middleware"
	"github.com/example/go-microservices/user-service/internal/model"
	"github.com/example/go-microservices/user-service/internal/service"
)
type UserHandler struct { userService service.UserService; logger *slog.Logger }
func NewUserHandler(userService service.UserService, logger *slog.Logger) *UserHandler { return &UserHandler{userService: userService, logger: logger} }
func (h *UserHandler) Register(w http.ResponseWriter, r *http.Request) {
	var req model.RegisterRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil { writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request body: " + err.Error()}); return }
	user, err := h.userService.Register(r.Context(), &req)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrEmailAlreadyExists): writeJSON(w, http.StatusConflict, map[string]string{"error": "email already registered"})
		case errors.Is(err, service.ErrValidation): writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		default: h.logger.Error("register error", slog.String("error", err.Error())); writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"})
		}
		return
	}
	writeJSON(w, http.StatusCreated, user)
}
func (h *UserHandler) Login(w http.ResponseWriter, r *http.Request) {
	var req model.LoginRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil { writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request body"}); return }
	response, err := h.userService.Login(r.Context(), &req)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrInvalidCredentials): writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "invalid email or password"})
		default: h.logger.Error("login error", slog.String("error", err.Error())); writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"})
		}
		return
	}
	writeJSON(w, http.StatusOK, response)
}
func (h *UserHandler) GetProfile(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.GetUserIDFromContext(r.Context())
	if !ok { writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "unauthorized"}); return }
	user, err := h.userService.GetProfile(r.Context(), userID)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrUserNotFound): writeJSON(w, http.StatusNotFound, map[string]string{"error": "user not found"})
		default: h.logger.Error("get profile error", slog.String("error", err.Error())); writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"})
		}
		return
	}
	writeJSON(w, http.StatusOK, user)
}
func (h *UserHandler) HealthCheck(w http.ResponseWriter, r *http.Request) { writeJSON(w, http.StatusOK, map[string]string{"status": "ok", "service": "user-service"}) }
func writeJSON(w http.ResponseWriter, statusCode int, data interface{}) {
	w.Header().Set("Content-Type", "application/json"); w.WriteHeader(statusCode); json.NewEncoder(w).Encode(data)
}
EOF

wf("$B/user-service/cmd/main.go", <<'EOF');
// Package main es el punto de entrada del User Service.
package main
import (
	"context"; "fmt"; "log/slog"; "net/http"; "os"; "os/signal"; "syscall"; "time"
	"github.com/gorilla/mux"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/example/go-microservices/user-service/internal/handler"
	"github.com/example/go-microservices/user-service/internal/middleware"
	"github.com/example/go-microservices/user-service/internal/repository"
	"github.com/example/go-microservices/user-service/internal/service"
	"github.com/example/go-microservices/user-service/pkg/jwt"
)
func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: slog.LevelInfo}))
	slog.SetDefault(logger)
	dbURL := getEnv("DATABASE_URL", "postgres://postgres:postgres@localhost:5432/users_db?sslmode=disable")
	jwtSecret := getEnv("JWT_SECRET", "super-secret-key-change-in-production-min-32-chars")
	jwtDurationStr := getEnv("JWT_DURATION", "24h")
	port := getEnv("PORT", "8080")
	logger.Info("starting user-service", slog.String("port", port))
	ctx := context.Background()
	db, err := pgxpool.New(ctx, dbURL)
	if err != nil { logger.Error("failed to connect to database", slog.String("error", err.Error())); os.Exit(1) }
	defer db.Close()
	if err := db.Ping(ctx); err != nil { logger.Error("failed to ping database", slog.String("error", err.Error())); os.Exit(1) }
	logger.Info("connected to database")
	jwtDuration, err := time.ParseDuration(jwtDurationStr)
	if err != nil { logger.Error("invalid JWT_DURATION", slog.String("error", err.Error())); os.Exit(1) }
	userRepo := repository.NewUserRepository(db)
	jwtManager := jwt.NewManager(jwtSecret, jwtDuration)
	userSvc := service.NewUserService(userRepo, jwtManager, logger)
	userHandler := handler.NewUserHandler(userSvc, logger)
	router := mux.NewRouter()
	router.Use(corsMiddleware)
	router.HandleFunc("/health", userHandler.HealthCheck).Methods(http.MethodGet)
	router.HandleFunc("/register", userHandler.Register).Methods(http.MethodPost)
	router.HandleFunc("/login", userHandler.Login).Methods(http.MethodPost)
	protected := router.PathPrefix("").Subrouter()
	protected.Use(middleware.AuthMiddleware(jwtManager))
	protected.HandleFunc("/profile", userHandler.GetProfile).Methods(http.MethodGet)
	srv := &http.Server{Addr: fmt.Sprintf(":%s", port), Handler: router, ReadTimeout: 15 * time.Second, WriteTimeout: 15 * time.Second, IdleTimeout: 60 * time.Second}
	go func() {
		logger.Info("server listening", slog.String("addr", srv.Addr))
		if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed { logger.Error("server error", slog.String("error", err.Error())); os.Exit(1) }
	}()
	quit := make(chan os.Signal, 1)
	signal.Notify(quit, syscall.SIGINT, syscall.SIGTERM)
	<-quit
	logger.Info("shutting down server...")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil { logger.Error("server forced to shutdown", slog.String("error", err.Error())) }
	logger.Info("server stopped")
}
func corsMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
		w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization")
		if r.Method == http.MethodOptions { w.WriteHeader(http.StatusNoContent); return }
		next.ServeHTTP(w, r)
	})
}
func getEnv(key, defaultValue string) string {
	if value, exists := os.LookupEnv(key); exists { return value }
	return defaultValue
}
EOF

wf("$B/user-service/migrations/001_create_users.sql", <<'EOF');
CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE TABLE IF NOT EXISTS users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email VARCHAR(255) UNIQUE NOT NULL,
    password_hash VARCHAR(255) NOT NULL,
    name VARCHAR(255) NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
EOF

wf("$B/user-service/Dockerfile", <<'EOF');
FROM golang:1.21-alpine AS builder
RUN apk add --no-cache git ca-certificates
WORKDIR /app
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-w -s" -o /app/server ./cmd/main.go
FROM alpine:3.19
RUN apk add --no-cache ca-certificates tzdata wget
RUN addgroup -S appgroup && adduser -S appuser -G appgroup
WORKDIR /app
COPY --from=builder /app/server .
COPY migrations/ ./migrations/
USER appuser
EXPOSE 8080
CMD ["./server"]
EOF

print "User Service done\n";

# ============================================================
# BOOK SERVICE
# ============================================================
wf("$B/book-service/go.mod", <<'EOF');
module github.com/example/go-microservices/book-service
go 1.21
require (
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
EOF

wf("$B/book-service/internal/model/book.go", <<'EOF');
package model
import "time"
type Book struct {
	ID string `db:"id" json:"id"`; Title string `db:"title" json:"title"`; Author string `db:"author" json:"author"`
	Price float64 `db:"price" json:"price"`; Stock int `db:"stock" json:"stock"`; CreatedAt time.Time `db:"created_at" json:"created_at"`
}
type CreateBookRequest struct { Title string `json:"title"`; Author string `json:"author"`; Price float64 `json:"price"`; Stock int `json:"stock"` }
type UpdateBookRequest struct { Title *string `json:"title"`; Author *string `json:"author"`; Price *float64 `json:"price"`; Stock *int `json:"stock"` }
type DecreaseStockRequest struct { BookID string `json:"book_id"`; Quantity int `json:"quantity"` }
type DecreaseStockResponse struct { Success bool `json:"success"`; Message string `json:"message"` }
EOF

wf("$B/book-service/internal/repository/book_repository.go", <<'EOF');
package repository
import (
	"context"; "fmt"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/example/go-microservices/book-service/internal/model"
)
type BookRepository interface {
	Create(ctx context.Context, book *model.Book) (*model.Book, error)
	FindAll(ctx context.Context) ([]*model.Book, error)
	FindByID(ctx context.Context, id string) (*model.Book, error)
	Update(ctx context.Context, id string, req *model.UpdateBookRequest) (*model.Book, error)
	Delete(ctx context.Context, id string) error
	DecreaseStock(ctx context.Context, bookID string, quantity int) error
}
type postgresBookRepository struct{ db *pgxpool.Pool }
func NewBookRepository(db *pgxpool.Pool) BookRepository { return &postgresBookRepository{db: db} }
func (r *postgresBookRepository) Create(ctx context.Context, book *model.Book) (*model.Book, error) {
	created := &model.Book{}
	err := r.db.QueryRow(ctx, `INSERT INTO books (title, author, price, stock) VALUES ($1, $2, $3, $4) RETURNING id, title, author, price, stock, created_at`, book.Title, book.Author, book.Price, book.Stock).Scan(&created.ID, &created.Title, &created.Author, &created.Price, &created.Stock, &created.CreatedAt)
	if err != nil { return nil, fmt.Errorf("repository.Create: %w", err) }
	return created, nil
}
func (r *postgresBookRepository) FindAll(ctx context.Context) ([]*model.Book, error) {
	rows, err := r.db.Query(ctx, `SELECT id, title, author, price, stock, created_at FROM books ORDER BY created_at DESC`)
	if err != nil { return nil, fmt.Errorf("repository.FindAll: %w", err) }
	defer rows.Close()
	var books []*model.Book
	for rows.Next() {
		book := &model.Book{}
		if err := rows.Scan(&book.ID, &book.Title, &book.Author, &book.Price, &book.Stock, &book.CreatedAt); err != nil { return nil, fmt.Errorf("repository.FindAll scan: %w", err) }
		books = append(books, book)
	}
	if err := rows.Err(); err != nil { return nil, fmt.Errorf("repository.FindAll rows: %w", err) }
	return books, nil
}
func (r *postgresBookRepository) FindByID(ctx context.Context, id string) (*model.Book, error) {
	book := &model.Book{}
	err := r.db.QueryRow(ctx, `SELECT id, title, author, price, stock, created_at FROM books WHERE id = $1`, id).Scan(&book.ID, &book.Title, &book.Author, &book.Price, &book.Stock, &book.CreatedAt)
	if err != nil { return nil, fmt.Errorf("repository.FindByID: %w", err) }
	return book, nil
}
func (r *postgresBookRepository) Update(ctx context.Context, id string, req *model.UpdateBookRequest) (*model.Book, error) {
	updated := &model.Book{}
	err := r.db.QueryRow(ctx, `UPDATE books SET title=COALESCE($1,title), author=COALESCE($2,author), price=COALESCE($3,price), stock=COALESCE($4,stock) WHERE id=$5 RETURNING id, title, author, price, stock, created_at`, req.Title, req.Author, req.Price, req.Stock, id).Scan(&updated.ID, &updated.Title, &updated.Author, &updated.Price, &updated.Stock, &updated.CreatedAt)
	if err != nil { return nil, fmt.Errorf("repository.Update: %w", err) }
	return updated, nil
}
func (r *postgresBookRepository) Delete(ctx context.Context, id string) error {
	result, err := r.db.Exec(ctx, `DELETE FROM books WHERE id = $1`, id)
	if err != nil { return fmt.Errorf("repository.Delete: %w", err) }
	if result.RowsAffected() == 0 { return fmt.Errorf("repository.Delete: book not found") }
	return nil
}
func (r *postgresBookRepository) DecreaseStock(ctx context.Context, bookID string, quantity int) error {
	result, err := r.db.Exec(ctx, `UPDATE books SET stock = stock - $1 WHERE id = $2 AND stock >= $1`, quantity, bookID)
	if err != nil { return fmt.Errorf("repository.DecreaseStock: %w", err) }
	if result.RowsAffected() == 0 { return fmt.Errorf("repository.DecreaseStock: insufficient stock or book not found") }
	return nil
}
EOF

wf("$B/book-service/internal/service/book_service.go", <<'EOF');
package service
import (
	"context"; "errors"; "fmt"; "log/slog"
	"github.com/example/go-microservices/book-service/internal/model"
	"github.com/example/go-microservices/book-service/internal/repository"
)
var (
	ErrBookNotFound      = errors.New("book not found")
	ErrInsufficientStock = errors.New("insufficient stock")
	ErrValidation        = errors.New("validation error")
)
type BookService interface {
	Create(ctx context.Context, req *model.CreateBookRequest) (*model.Book, error)
	GetAll(ctx context.Context) ([]*model.Book, error)
	GetByID(ctx context.Context, id string) (*model.Book, error)
	Update(ctx context.Context, id string, req *model.UpdateBookRequest) (*model.Book, error)
	Delete(ctx context.Context, id string) error
	DecreaseStock(ctx context.Context, bookID string, quantity int) error
}
type bookService struct { repo repository.BookRepository; logger *slog.Logger }
func NewBookService(repo repository.BookRepository, logger *slog.Logger) BookService { return &bookService{repo: repo, logger: logger} }
func (s *bookService) Create(ctx context.Context, req *model.CreateBookRequest) (*model.Book, error) {
	if req.Title == "" { return nil, fmt.Errorf("%w: title is required", ErrValidation) }
	if req.Author == "" { return nil, fmt.Errorf("%w: author is required", ErrValidation) }
	if req.Price < 0 { return nil, fmt.Errorf("%w: price cannot be negative", ErrValidation) }
	if req.Stock < 0 { return nil, fmt.Errorf("%w: stock cannot be negative", ErrValidation) }
	created, err := s.repo.Create(ctx, &model.Book{Title: req.Title, Author: req.Author, Price: req.Price, Stock: req.Stock})
	if err != nil { return nil, fmt.Errorf("service.Create: %w", err) }
	s.logger.Info("book created", slog.String("book_id", created.ID))
	return created, nil
}
func (s *bookService) GetAll(ctx context.Context) ([]*model.Book, error) {
	books, err := s.repo.FindAll(ctx)
	if err != nil { return nil, fmt.Errorf("service.GetAll: %w", err) }
	if books == nil { books = []*model.Book{} }
	return books, nil
}
func (s *bookService) GetByID(ctx context.Context, id string) (*model.Book, error) {
	book, err := s.repo.FindByID(ctx, id)
	if err != nil { return nil, ErrBookNotFound }
	return book, nil
}
func (s *bookService) Update(ctx context.Context, id string, req *model.UpdateBookRequest) (*model.Book, error) {
	if _, err := s.repo.FindByID(ctx, id); err != nil { return nil, ErrBookNotFound }
	if req.Price != nil && *req.Price < 0 { return nil, fmt.Errorf("%w: price cannot be negative", ErrValidation) }
	if req.Stock != nil && *req.Stock < 0 { return nil, fmt.Errorf("%w: stock cannot be negative", ErrValidation) }
	updated, err := s.repo.Update(ctx, id, req)
	if err != nil { return nil, fmt.Errorf("service.Update: %w", err) }
	return updated, nil
}
func (s *bookService) Delete(ctx context.Context, id string) error {
	if err := s.repo.Delete(ctx, id); err != nil { return ErrBookNotFound }
	return nil
}
func (s *bookService) DecreaseStock(ctx context.Context, bookID string, quantity int) error {
	if quantity <= 0 { return fmt.Errorf("%w: quantity must be positive", ErrValidation) }
	if err := s.repo.DecreaseStock(ctx, bookID, quantity); err != nil {
		s.logger.Warn("failed to decrease stock", slog.String("book_id", bookID), slog.Int("quantity", quantity))
		return ErrInsufficientStock
	}
	s.logger.Info("stock decreased", slog.String("book_id", bookID), slog.Int("quantity", quantity))
	return nil
}
EOF

wf("$B/book-service/internal/handler/book_handler.go", <<'EOF');
package handler
import (
	"encoding/json"; "errors"; "log/slog"; "net/http"
	"github.com/gorilla/mux"
	"github.com/example/go-microservices/book-service/internal/model"
	"github.com/example/go-microservices/book-service/internal/service"
)
type BookHandler struct { bookService service.BookService; logger *slog.Logger }
func NewBookHandler(bookService service.BookService, logger *slog.Logger) *BookHandler { return &BookHandler{bookService: bookService, logger: logger} }
func (h *BookHandler) CreateBook(w http.ResponseWriter, r *http.Request) {
	var req model.CreateBookRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil { writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request body"}); return }
	book, err := h.bookService.Create(r.Context(), &req)
	if err != nil {
		if errors.Is(err, service.ErrValidation) { writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()}); return }
		h.logger.Error("create book error", slog.String("error", err.Error()))
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"}); return
	}
	writeJSON(w, http.StatusCreated, book)
}
func (h *BookHandler) GetAllBooks(w http.ResponseWriter, r *http.Request) {
	books, err := h.bookService.GetAll(r.Context())
	if err != nil { h.logger.Error("get all books error", slog.String("error", err.Error())); writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"}); return }
	writeJSON(w, http.StatusOK, books)
}
func (h *BookHandler) GetBook(w http.ResponseWriter, r *http.Request) {
	book, err := h.bookService.GetByID(r.Context(), mux.Vars(r)["id"])
	if err != nil {
		if errors.Is(err, service.ErrBookNotFound) { writeJSON(w, http.StatusNotFound, map[string]string{"error": "book not found"}); return }
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"}); return
	}
	writeJSON(w, http.StatusOK, book)
}
func (h *BookHandler) UpdateBook(w http.ResponseWriter, r *http.Request) {
	var req model.UpdateBookRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil { writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request body"}); return }
	book, err := h.bookService.Update(r.Context(), mux.Vars(r)["id"], &req)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrBookNotFound): writeJSON(w, http.StatusNotFound, map[string]string{"error": "book not found"})
		case errors.Is(err, service.ErrValidation): writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		default: writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"})
		}
		return
	}
	writeJSON(w, http.StatusOK, book)
}
func (h *BookHandler) DeleteBook(w http.ResponseWriter, r *http.Request) {
	if err := h.bookService.Delete(r.Context(), mux.Vars(r)["id"]); err != nil {
		if errors.Is(err, service.ErrBookNotFound) { writeJSON(w, http.StatusNotFound, map[string]string{"error": "book not found"}); return }
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"}); return
	}
	w.WriteHeader(http.StatusNoContent)
}
func (h *BookHandler) DecreaseStock(w http.ResponseWriter, r *http.Request) {
	var req model.DecreaseStockRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil { writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request body"}); return }
	if err := h.bookService.DecreaseStock(r.Context(), req.BookID, req.Quantity); err != nil {
		if errors.Is(err, service.ErrInsufficientStock) { writeJSON(w, http.StatusConflict, model.DecreaseStockResponse{Success: false, Message: "insufficient stock"}); return }
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"}); return
	}
	writeJSON(w, http.StatusOK, model.DecreaseStockResponse{Success: true, Message: "stock updated successfully"})
}
func (h *BookHandler) HealthCheck(w http.ResponseWriter, r *http.Request) { writeJSON(w, http.StatusOK, map[string]string{"status": "ok", "service": "book-service"}) }
func writeJSON(w http.ResponseWriter, statusCode int, data interface{}) {
	w.Header().Set("Content-Type", "application/json"); w.WriteHeader(statusCode); json.NewEncoder(w).Encode(data)
}
EOF

wf("$B/book-service/grpc/book_grpc_server.go", <<'EOF');
package grpc
import (
	"context"; "fmt"; "log/slog"
	bookpb "github.com/example/go-microservices/proto/book"
	"github.com/example/go-microservices/book-service/internal/service"
)
type BookGRPCServer struct {
	bookpb.UnimplementedBookServiceServer
	bookService service.BookService
	logger      *slog.Logger
}
func NewBookGRPCServer(bookService service.BookService, logger *slog.Logger) *BookGRPCServer { return &BookGRPCServer{bookService: bookService, logger: logger} }
func (s *BookGRPCServer) GetBook(ctx context.Context, req *bookpb.GetBookRequest) (*bookpb.GetBookResponse, error) {
	s.logger.Info("gRPC GetBook called", slog.String("book_id", req.GetId()))
	book, err := s.bookService.GetByID(ctx, req.GetId())
	if err != nil { return nil, fmt.Errorf("book not found: %s", req.GetId()) }
	return &bookpb.GetBookResponse{Id: book.ID, Title: book.Title, Author: book.Author, Price: book.Price, Stock: int32(book.Stock)}, nil
}
func (s *BookGRPCServer) DecreaseStock(ctx context.Context, req *bookpb.DecreaseStockRequest) (*bookpb.DecreaseStockResponse, error) {
	if err := s.bookService.DecreaseStock(ctx, req.GetBookId(), int(req.GetQuantity())); err != nil {
		return &bookpb.DecreaseStockResponse{Success: false, Message: err.Error()}, nil
	}
	return &bookpb.DecreaseStockResponse{Success: true, Message: "stock updated successfully"}, nil
}
EOF

wf("$B/book-service/cmd/main.go", <<'EOF');
package main
import (
	"context"; "fmt"; "log/slog"; "net"; "net/http"; "os"; "os/signal"; "syscall"; "time"
	"github.com/gorilla/mux"
	"github.com/jackc/pgx/v5/pgxpool"
	"google.golang.org/grpc"
	bookgrpc "github.com/example/go-microservices/book-service/grpc"
	"github.com/example/go-microservices/book-service/internal/handler"
	"github.com/example/go-microservices/book-service/internal/repository"
	"github.com/example/go-microservices/book-service/internal/service"
	bookpb "github.com/example/go-microservices/proto/book"
)
func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: slog.LevelInfo}))
	slog.SetDefault(logger)
	dbURL := getEnv("DATABASE_URL", "postgres://postgres:postgres@localhost:5432/books_db?sslmode=disable")
	port := getEnv("PORT", "8081")
	grpcPort := getEnv("GRPC_PORT", "9091")
	logger.Info("starting book-service", slog.String("http_port", port), slog.String("grpc_port", grpcPort))
	ctx := context.Background()
	db, err := pgxpool.New(ctx, dbURL)
	if err != nil { logger.Error("failed to connect to database", slog.String("error", err.Error())); os.Exit(1) }
	defer db.Close()
	if err := db.Ping(ctx); err != nil { logger.Error("failed to ping database", slog.String("error", err.Error())); os.Exit(1) }
	logger.Info("connected to database")
	bookRepo := repository.NewBookRepository(db)
	bookSvc := service.NewBookService(bookRepo, logger)
	bookHandler := handler.NewBookHandler(bookSvc, logger)
	router := mux.NewRouter()
	router.Use(corsMiddleware)
	router.HandleFunc("/health", bookHandler.HealthCheck).Methods(http.MethodGet)
	router.HandleFunc("/books", bookHandler.GetAllBooks).Methods(http.MethodGet)
	router.HandleFunc("/books", bookHandler.CreateBook).Methods(http.MethodPost)
	router.HandleFunc("/books/{id}", bookHandler.GetBook).Methods(http.MethodGet)
	router.HandleFunc("/books/{id}", bookHandler.UpdateBook).Methods(http.MethodPut)
	router.HandleFunc("/books/{id}", bookHandler.DeleteBook).Methods(http.MethodDelete)
	router.HandleFunc("/internal/stock/decrease", bookHandler.DecreaseStock).Methods(http.MethodPost)
	httpServer := &http.Server{Addr: fmt.Sprintf(":%s", port), Handler: router, ReadTimeout: 15 * time.Second, WriteTimeout: 15 * time.Second, IdleTimeout: 60 * time.Second}
	grpcServer := grpc.NewServer()
	bookpb.RegisterBookServiceServer(grpcServer, bookgrpc.NewBookGRPCServer(bookSvc, logger))
	go func() {
		logger.Info("HTTP server listening", slog.String("addr", httpServer.Addr))
		if err := httpServer.ListenAndServe(); err != nil && err != http.ErrServerClosed { logger.Error("HTTP server error", slog.String("error", err.Error())); os.Exit(1) }
	}()
	go func() {
		lis, err := net.Listen("tcp", fmt.Sprintf(":%s", grpcPort))
		if err != nil { logger.Error("failed to listen for gRPC", slog.String("error", err.Error())); os.Exit(1) }
		logger.Info("gRPC server listening", slog.String("addr", lis.Addr().String()))
		if err := grpcServer.Serve(lis); err != nil { logger.Error("gRPC server error", slog.String("error", err.Error())); os.Exit(1) }
	}()
	quit := make(chan os.Signal, 1)
	signal.Notify(quit, syscall.SIGINT, syscall.SIGTERM)
	<-quit
	logger.Info("shutting down servers...")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	if err := httpServer.Shutdown(shutdownCtx); err != nil { logger.Error("HTTP server forced to shutdown", slog.String("error", err.Error())) }
	grpcServer.GracefulStop()
	logger.Info("servers stopped")
}
func corsMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
		w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization")
		if r.Method == http.MethodOptions { w.WriteHeader(http.StatusNoContent); return }
		next.ServeHTTP(w, r)
	})
}
func getEnv(key, defaultValue string) string {
	if value, exists := os.LookupEnv(key); exists { return value }
	return defaultValue
}
EOF

wf("$B/book-service/migrations/001_create_books.sql", <<'EOF');
CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE TABLE IF NOT EXISTS books (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title VARCHAR(255) NOT NULL,
    author VARCHAR(255) NOT NULL,
    price DECIMAL(10, 2) NOT NULL CHECK (price >= 0),
    stock INTEGER NOT NULL DEFAULT 0 CHECK (stock >= 0),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_books_title ON books(title);
INSERT INTO books (title, author, price, stock) VALUES
    ('Clean Code', 'Robert C. Martin', 29.99, 50),
    ('The Pragmatic Programmer', 'David Thomas, Andrew Hunt', 34.99, 30),
    ('Design Patterns', 'Gang of Four', 44.99, 20),
    ('Go Programming Language', 'Alan Donovan, Brian Kernighan', 39.99, 40),
    ('Microservices Patterns', 'Chris Richardson', 49.99, 25)
ON CONFLICT DO NOTHING;
EOF

wf("$B/book-service/Dockerfile", <<'EOF');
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
EOF

print "Book Service done\n";

# ============================================================
# ORDER SERVICE
# ============================================================
wf("$B/order-service/go.mod", <<'EOF');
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
EOF

wf("$B/order-service/internal/model/order.go", <<'EOF');
package model
import "time"
type OrderStatus string
const (OrderStatusPending OrderStatus = "pending"; OrderStatusConfirmed OrderStatus = "confirmed"; OrderStatusCancelled OrderStatus = "cancelled")
type Order struct {
	ID string `db:"id" json:"id"`; UserID string `db:"user_id" json:"user_id"`; BookID string `db:"book_id" json:"book_id"`
	Quantity int `db:"quantity" json:"quantity"`; TotalPrice float64 `db:"total_price" json:"total_price"`
	Status OrderStatus `db:"status" json:"status"`; CreatedAt time.Time `db:"created_at" json:"created_at"`
}
type CreateOrderRequest struct { BookID string `json:"book_id"`; Quantity int `json:"quantity"` }
type CreateOrderResponse struct { Order *Order `json:"order"`; Message string `json:"message"` }
EOF

wf("$B/order-service/internal/repository/order_repository.go", <<'EOF');
package repository
import (
	"context"; "fmt"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/example/go-microservices/order-service/internal/model"
)
type OrderRepository interface {
	Create(ctx context.Context, order *model.Order) (*model.Order, error)
	FindByID(ctx context.Context, id string) (*model.Order, error)
	FindByUserID(ctx context.Context, userID string) ([]*model.Order, error)
}
type postgresOrderRepository struct{ db *pgxpool.Pool }
func NewOrderRepository(db *pgxpool.Pool) OrderRepository { return &postgresOrderRepository{db: db} }
func (r *postgresOrderRepository) Create(ctx context.Context, order *model.Order) (*model.Order, error) {
	created := &model.Order{}
	err := r.db.QueryRow(ctx, `INSERT INTO orders (user_id, book_id, quantity, total_price, status) VALUES ($1, $2, $3, $4, $5) RETURNING id, user_id, book_id, quantity, total_price, status, created_at`, order.UserID, order.BookID, order.Quantity, order.TotalPrice, order.Status).Scan(&created.ID, &created.UserID, &created.BookID, &created.Quantity, &created.TotalPrice, &created.Status, &created.CreatedAt)
	if err != nil { return nil, fmt.Errorf("repository.Create: %w", err) }
	return created, nil
}
func (r *postgresOrderRepository) FindByID(ctx context.Context, id string) (*model.Order, error) {
	order := &model.Order{}
	err := r.db.QueryRow(ctx, `SELECT id, user_id, book_id, quantity, total_price, status, created_at FROM orders WHERE id = $1`, id).Scan(&order.ID, &order.UserID, &order.BookID, &order.Quantity, &order.TotalPrice, &order.Status, &order.CreatedAt)
	if err != nil { return nil, fmt.Errorf("repository.FindByID: %w", err) }
	return order, nil
}
func (r *postgresOrderRepository) FindByUserID(ctx context.Context, userID string) ([]*model.Order, error) {
	rows, err := r.db.Query(ctx, `SELECT id, user_id, book_id, quantity, total_price, status, created_at FROM orders WHERE user_id = $1 ORDER BY created_at DESC`, userID)
	if err != nil { return nil, fmt.Errorf("repository.FindByUserID: %w", err) }
	defer rows.Close()
	var orders []*model.Order
	for rows.Next() {
		order := &model.Order{}
		if err := rows.Scan(&order.ID, &order.UserID, &order.BookID, &order.Quantity, &order.TotalPrice, &order.Status, &order.CreatedAt); err != nil { return nil, fmt.Errorf("repository.FindByUserID scan: %w", err) }
		orders = append(orders, order)
	}
	if err := rows.Err(); err != nil { return nil, fmt.Errorf("repository.FindByUserID rows: %w", err) }
	if (!@orders) { @orders = () }
	return orders, nil
}
EOF

wf("$B/order-service/internal/client/book_client.go", <<'EOF');
package client
import (
	"bytes"; "context"; "encoding/json"; "fmt"; "net/http"; "time"
	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"
	bookpb "github.com/example/go-microservices/proto/book"
)
type BookInfo struct { ID string; Title string; Author string; Price float64; Stock int }
type BookClient interface {
	GetBook(ctx context.Context, bookID string) (*BookInfo, error)
	DecreaseStock(ctx context.Context, bookID string, quantity int) error
}
type bookClient struct { grpcClient bookpb.BookServiceClient; httpClient *http.Client; bookServiceURL string }
func NewBookClient(bookServiceURL, bookServiceGRPCAddr string) (BookClient, func(), error) {
	conn, err := grpc.Dial(bookServiceGRPCAddr, grpc.WithTransportCredentials(insecure.NewCredentials()))
	if err != nil { return nil, nil, fmt.Errorf("failed to connect to book service gRPC: %w", err) }
	return &bookClient{grpcClient: bookpb.NewBookServiceClient(conn), httpClient: &http.Client{Timeout: 10 * time.Second}, bookServiceURL: bookServiceURL}, func() { conn.Close() }, nil
}
func (c *bookClient) GetBook(ctx context.Context, bookID string) (*BookInfo, error) {
	resp, err := c.grpcClient.GetBook(ctx, &bookpb.GetBookRequest{Id: bookID})
	if err != nil { return nil, fmt.Errorf("book client GetBook gRPC: %w", err) }
	return &BookInfo{ID: resp.GetId(), Title: resp.GetTitle(), Author: resp.GetAuthor(), Price: resp.GetPrice(), Stock: int(resp.GetStock())}, nil
}
func (c *bookClient) DecreaseStock(ctx context.Context, bookID string, quantity int) error {
	body, _ := json.Marshal(map[string]interface{}{"book_id": bookID, "quantity": quantity})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, fmt.Sprintf("%s/internal/stock/decrease", c.bookServiceURL), bytes.NewBuffer(body))
	if err != nil { return fmt.Errorf("book client DecreaseStock: %w", err) }
	req.Header.Set("Content-Type", "application/json")
	resp, err := c.httpClient.Do(req)
	if err != nil { return fmt.Errorf("book client DecreaseStock HTTP: %w", err) }
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusConflict { return fmt.Errorf("insufficient stock for book %s", bookID) }
	if resp.StatusCode != http.StatusOK { return fmt.Errorf("book service returned status %d", resp.StatusCode) }
	return nil
}
EOF

wf("$B/order-service/internal/service/order_service.go", <<'EOF');
package service
import (
	"context"; "errors"; "fmt"; "log/slog"
	"github.com/example/go-microservices/order-service/internal/client"
	"github.com/example/go-microservices/order-service/internal/model"
	"github.com/example/go-microservices/order-service/internal/repository"
)
var (
	ErrOrderNotFound     = errors.New("order not found")
	ErrInsufficientStock = errors.New("insufficient stock")
	ErrBookNotFound      = errors.New("book not found")
	ErrValidation        = errors.New("validation error")
	ErrUnauthorized      = errors.New("unauthorized")
)
type OrderService interface {
	CreateOrder(ctx context.Context, userID string, req *model.CreateOrderRequest) (*model.CreateOrderResponse, error)
	GetOrder(ctx context.Context, userID, orderID string) (*model.Order, error)
	GetUserOrders(ctx context.Context, userID string) ([]*model.Order, error)
}
type orderService struct { repo repository.OrderRepository; bookClient client.BookClient; logger *slog.Logger }
func NewOrderService(repo repository.OrderRepository, bookClient client.BookClient, logger *slog.Logger) OrderService {
	return &orderService{repo: repo, bookClient: bookClient, logger: logger}
}
func (s *orderService) CreateOrder(ctx context.Context, userID string, req *model.CreateOrderRequest) (*model.CreateOrderResponse, error) {
	if req.BookID == "" { return nil, fmt.Errorf("%w: book_id is required", ErrValidation) }
	if req.Quantity <= 0 { return nil, fmt.Errorf("%w: quantity must be positive", ErrValidation) }
	s.logger.Info("fetching book info via gRPC", slog.String("book_id", req.BookID))
	book, err := s.bookClient.GetBook(ctx, req.BookID)
	if err != nil { return nil, ErrBookNotFound }
	if book.Stock < req.Quantity { return nil, ErrInsufficientStock }
	created, err := s.repo.Create(ctx, &model.Order{UserID: userID, BookID: req.BookID, Quantity: req.Quantity, TotalPrice: book.Price * float64(req.Quantity), Status: model.OrderStatusPending})
	if err != nil { return nil, fmt.Errorf("service.CreateOrder: %w", err) }
	s.logger.Info("order created", slog.String("order_id", created.ID))
	if err := s.bookClient.DecreaseStock(ctx, req.BookID, req.Quantity); err != nil {
		s.logger.Error("failed to decrease stock", slog.String("order_id", created.ID), slog.String("error", err.Error()))
		return nil, ErrInsufficientStock
	}
	created.Status = model.OrderStatusConfirmed
	return &model.CreateOrderResponse{Order: created, Message: fmt.Sprintf("Order created successfully for book '%s'", book.Title)}, nil
}
func (s *orderService) GetOrder(ctx context.Context, userID, orderID string) (*model.Order, error) {
	order, err := s.repo.FindByID(ctx, orderID)
	if err != nil { return nil, ErrOrderNotFound }
	if order.UserID != userID { return nil, ErrUnauthorized }
	return order, nil
}
func (s *orderService) GetUserOrders(ctx context.Context, userID string) ([]*model.Order, error) {
	return s.repo.FindByUserID(ctx, userID)
}
EOF

wf("$B/order-service/internal/middleware/auth.go", <<'EOF');
package middleware
import (
	"context"; "encoding/json"; "net/http"; "strings"
	"github.com/golang-jwt/jwt/v5"
)
type contextKey string
const UserIDKey contextKey = "user_id"
type Claims struct { UserID string `json:"user_id"`; Email string `json:"email"`; jwt.RegisteredClaims }
func AuthMiddleware(jwtSecret string) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			authHeader := r.Header.Get("Authorization")
			if authHeader == "" { writeError(w, http.StatusUnauthorized, "authorization header is required"); return }
			parts := strings.SplitN(authHeader, " ", 2)
			if len(parts) != 2 || strings.ToLower(parts[0]) != "bearer" { writeError(w, http.StatusUnauthorized, "authorization header format must be: Bearer <token>"); return }
			token, err := jwt.ParseWithClaims(parts[1], &Claims{}, func(token *jwt.Token) (interface{}, error) {
				if _, ok := token.Method.(*jwt.SigningMethodHMAC); !ok { return nil, jwt.ErrSignatureInvalid }
				return []byte(jwtSecret), nil
			})
			if err != nil || !token.Valid { writeError(w, http.StatusUnauthorized, "invalid or expired token"); return }
			claims, ok := token.Claims.(*Claims)
			if !ok { writeError(w, http.StatusUnauthorized, "invalid token claims"); return }
			ctx := context.WithValue(r.Context(), UserIDKey, claims.UserID)
			next.ServeHTTP(w, r.WithContext(ctx))
		})
	}
}
func GetUserIDFromContext(ctx context.Context) (string, bool) { userID, ok := ctx.Value(UserIDKey).(string); return userID, ok }
func writeError(w http.ResponseWriter, statusCode int, message string) {
	w.Header().Set("Content-Type", "application/json"); w.WriteHeader(statusCode)
	json.NewEncoder(w).Encode(map[string]string{"error": message})
}
EOF

wf("$B/order-service/internal/handler/order_handler.go", <<'EOF');
package handler
import (
	"encoding/json"; "errors"; "log/slog"; "net/http"
	"github.com/gorilla/mux"
	"github.com/example/go-microservices/order-service/internal/middleware"
	"github.com/example/go-microservices/order-service/internal/model"
	"github.com/example/go-microservices/order-service/internal/service"
)
type OrderHandler struct { orderService service.OrderService; logger *slog.Logger }
func NewOrderHandler(orderService service.OrderService, logger *slog.Logger) *OrderHandler { return &OrderHandler{orderService: orderService, logger: logger} }
func (h *OrderHandler) CreateOrder(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.GetUserIDFromContext(r.Context())
	if !ok { writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "unauthorized"}); return }
	var req model.CreateOrderRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil { writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request body"}); return }
	response, err := h.orderService.CreateOrder(r.Context(), userID, &req)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrBookNotFound): writeJSON(w, http.StatusNotFound, map[string]string{"error": "book not found"})
		case errors.Is(err, service.ErrInsufficientStock): writeJSON(w, http.StatusConflict, map[string]string{"error": "insufficient stock"})
		case errors.Is(err, service.ErrValidation): writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		default: h.logger.Error("create order error", slog.String("error", err.Error())); writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"})
		}
		return
	}
	writeJSON(w, http.StatusCreated, response)
}
func (h *OrderHandler) GetOrder(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.GetUserIDFromContext(r.Context())
	if !ok { writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "unauthorized"}); return }
	order, err := h.orderService.GetOrder(r.Context(), userID, mux.Vars(r)["id"])
	if err != nil {
		switch {
		case errors.Is(err, service.ErrOrderNotFound): writeJSON(w, http.StatusNotFound, map[string]string{"error": "order not found"})
		case errors.Is(err, service.ErrUnauthorized): writeJSON(w, http.StatusForbidden, map[string]string{"error": "access denied"})
		default: writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"})
		}
		return
	}
	writeJSON(w, http.StatusOK, order)
}
func (h *OrderHandler) GetUserOrders(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.GetUserIDFromContext(r.Context())
	if !ok { writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "unauthorized"}); return }
	orders, err := h.orderService.GetUserOrders(r.Context(), userID)
	if err != nil { h.logger.Error("get user orders error", slog.String("error", err.Error())); writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"}); return }
	writeJSON(w, http.StatusOK, orders)
}
func (h *OrderHandler) HealthCheck(w http.ResponseWriter, r *http.Request) { writeJSON(w, http.StatusOK, map[string]string{"status": "ok", "service": "order-service"}) }
func writeJSON(w http.ResponseWriter, statusCode int, data interface{}) {
	w.Header().Set("Content-Type", "application/json"); w.WriteHeader(statusCode); json.NewEncoder(w).Encode(data)
}
EOF

wf("$B/order-service/cmd/main.go", <<'EOF');
package main
import (
	"context"; "fmt"; "log/slog"; "net/http"; "os"; "os/signal"; "syscall"; "time"
	"github.com/gorilla/mux"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/example/go-microservices/order-service/internal/client"
	"github.com/example/go-microservices/order-service/internal/handler"
	"github.com/example/go-microservices/order-service/internal/middleware"
	"github.com/example/go-microservices/order-service/internal/repository"
	"github.com/example/go-microservices/order-service/internal/service"
)
func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: slog.LevelInfo}))
	slog.SetDefault(logger)
	dbURL := getEnv("DATABASE_URL", "postgres://postgres:postgres@localhost:5432/orders_db?sslmode=disable")
	jwtSecret := getEnv("JWT_SECRET", "super-secret-key-change-in-production-min-32-chars")
	port := getEnv("PORT", "8082")
	bookServiceURL := getEnv("BOOK_SERVICE_URL", "http://localhost:8081")
	bookServiceGRPCAddr := getEnv("BOOK_SERVICE_GRPC_ADDR", "localhost:9091")
	logger.Info("starting order-service", slog.String("port", port))
	ctx := context.Background()
	db, err := pgxpool.New(ctx, dbURL)
	if err != nil { logger.Error("failed to connect to database", slog.String("error", err.Error())); os.Exit(1) }
	defer db.Close()
	if err := db.Ping(ctx); err != nil { logger.Error("failed to ping database", slog.String("error", err.Error())); os.Exit(1) }
	logger.Info("connected to database")
	bookClient, cleanup, err := client.NewBookClient(bookServiceURL, bookServiceGRPCAddr)
	if err != nil { logger.Error("failed to connect to book service", slog.String("error", err.Error())); os.Exit(1) }
	defer cleanup()
	logger.Info("connected to book service")
	orderRepo := repository.NewOrderRepository(db)
	orderSvc := service.NewOrderService(orderRepo, bookClient, logger)
	orderHandler := handler.NewOrderHandler(orderSvc, logger)
	router := mux.NewRouter()
	router.Use(corsMiddleware)
	router.HandleFunc("/health", orderHandler.HealthCheck).Methods(http.MethodGet)
	protected := router.PathPrefix("").Subrouter()
	protected.Use(middleware.AuthMiddleware(jwtSecret))
	protected.HandleFunc("/orders", orderHandler.CreateOrder).Methods(http.MethodPost)
	protected.HandleFunc("/orders", orderHandler.GetUserOrders).Methods(http.MethodGet)
	protected.HandleFunc("/orders/{id}", orderHandler.GetOrder).Methods(http.MethodGet)
	srv := &http.Server{Addr: fmt.Sprintf(":%s", port), Handler: router, ReadTimeout: 15 * time.Second, WriteTimeout: 15 * time.Second, IdleTimeout: 60 * time.Second}
	go func() {
		logger.Info("server listening", slog.String("addr", srv.Addr))
		if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed { logger.Error("server error", slog.String("error", err.Error())); os.Exit(1) }
	}()
	quit := make(chan os.Signal, 1)
	signal.Notify(quit, syscall.SIGINT, syscall.SIGTERM)
	<-quit
	logger.Info("shutting down server...")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil { logger.Error("server forced to shutdown", slog.String("error", err.Error())) }
	logger.Info("server stopped")
}
func corsMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
		w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization")
		if r.Method == http.MethodOptions { w.WriteHeader(http.StatusNoContent); return }
		next.ServeHTTP(w, r)
	})
}
func getEnv(key, defaultValue string) string {
	if value, exists := os.LookupEnv(key); exists { return value }
	return defaultValue
}
EOF

wf("$B/order-service/migrations/001_create_orders.sql", <<'EOF');
CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE TABLE IF NOT EXISTS orders (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    book_id UUID NOT NULL,
    quantity INTEGER NOT NULL CHECK (quantity > 0),
    total_price DECIMAL(10, 2) NOT NULL CHECK (total_price >= 0),
    status VARCHAR(50) NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'confirmed', 'cancelled')),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_orders_user_id ON orders(user_id);
CREATE INDEX IF NOT EXISTS idx_orders_book_id ON orders(book_id);
EOF

wf("$B/order-service/Dockerfile", <<'EOF');
FROM golang:1.21-alpine AS builder
RUN apk add --no-cache git ca-certificates
WORKDIR /workspace
COPY proto/book /workspace/proto/book
COPY order-service /workspace/order-service
WORKDIR /workspace/order-service
RUN go mod download
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-w -s" -o /app/server ./cmd/main.go
FROM alpine:3.19
RUN apk add --no-cache ca-certificates tzdata wget
RUN addgroup -S appgroup && adduser -S appuser -G appgroup
WORKDIR /app
COPY --from=builder /app/server .
COPY order-service/migrations/ ./migrations/
USER appuser
EXPOSE 8082
CMD ["./server"]
EOF

print "Order Service done\n";

# ============================================================
# DOCKER-COMPOSE
# ============================================================
wf("$B/docker-compose.yml", <<'EOF');
version: '3.8'
services:
  users-db:
    image: postgres:15-alpine
    container_name: users-db
    environment:
      POSTGRES_DB: users_db
      POSTGRES_USER: postgres
      POSTGRES_PASSWORD: postgres
    ports:
      - "5432:5432"
    volumes:
      - users_db_data:/var/lib/postgresql/data
      - ./user-service/migrations:/docker-entrypoint-initdb.d
    networks:
      - microservices-net
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U postgres -d users_db"]
      interval: 5s
      timeout: 5s
      retries: 5

  books-db:
    image: postgres:15-alpine
    container_name: books-db
    environment:
      POSTGRES_DB: books_db
      POSTGRES_USER: postgres
      POSTGRES_PASSWORD: postgres
    ports:
      - "5433:5432"
    volumes:
      - books_db_data:/var/lib/postgresql/data
      - ./book-service/migrations:/docker-entrypoint-initdb.d
    networks:
      - microservices-net
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U postgres -d books_db"]
      interval: 5s
      timeout: 5s
      retries: 5

  orders-db:
    image: postgres:15-alpine
    container_name: orders-db
    environment:
      POSTGRES_DB: orders_db
      POSTGRES_USER: postgres
      POSTGRES_PASSWORD: postgres
    ports:
      - "5434:5432"
    volumes:
      - orders_db_data:/var/lib/postgresql/data
      - ./order-service/migrations:/docker-entrypoint-initdb.d
    networks:
      - microservices-net
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U postgres -d orders_db"]
      interval: 5s
      timeout: 5s
      retries: 5

  user-service:
    build:
      context: ./user-service
      dockerfile: Dockerfile
    container_name: user-service
    ports:
      - "8080:8080"
    environment:
      DATABASE_URL: postgres://postgres:postgres@users-db:5432/users_db?sslmode=disable
      JWT_SECRET: super-secret-key-change-in-production-min-32-chars
      JWT_DURATION: 24h
      PORT: "8080"
    depends_on:
      users-db:
        condition: service_healthy
    networks:
      - microservices-net
    restart: unless-stopped
    healthcheck:
      test: ["CMD-SHELL", "wget -qO- http://localhost:8080/health || exit 1"]
      interval: 10s
      timeout: 5s
      retries: 3

  book-service:
    build:
      context: .
      dockerfile: ./book-service/Dockerfile
    container_name: book-service
    ports:
      - "8081:8081"
      - "9091:9091"
    environment:
      DATABASE_URL: postgres://postgres:postgres@books-db:5432/books_db?sslmode=disable
      PORT: "8081"
      GRPC_PORT: "9091"
    depends_on:
      books-db:
        condition: service_healthy
    networks:
      - microservices-net
    restart: unless-stopped
    healthcheck:
      test: ["CMD-SHELL", "wget -qO- http://localhost:8081/health || exit 1"]
      interval: 10s
      timeout: 5s
      retries: 3

  order-service:
    build:
      context: .
      dockerfile: ./order-service/Dockerfile
    container_name: order-service
    ports:
      - "8082:8082"
    environment:
      DATABASE_URL: postgres://postgres:postgres@orders-db:5432/orders_db?sslmode=disable
      JWT_SECRET: super-secret-key-change-in-production-min-32-chars
      PORT: "8082"
      BOOK_SERVICE_URL: http://book-service:8081
      BOOK_SERVICE_GRPC_ADDR: book-service:9091
    depends_on:
      orders-db:
        condition: service_healthy
      book-service:
        condition: service_healthy
    networks:
      - microservices-net
    restart: unless-stopped
    healthcheck:
      test: ["CMD-SHELL", "wget -qO- http://localhost:8082/health || exit 1"]
      interval: 10s
      timeout: 5s
      retries: 3

networks:
  microservices-net:
    driver: bridge

volumes:
  users_db_data:
  books_db_data:
  orders_db_data:
EOF

print "docker-compose done\n";

# ============================================================
# SCRIPTS
# ============================================================
wf("$B/scripts/test_all.sh", <<'EOF');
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
EOF

# Make executable
chmod(0755, "$B/scripts/test_all.sh");

print "Scripts done\n";

# ============================================================
# README
# ============================================================
wf("$B/README.md", <<'EOF');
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
EOF

print "README done\n";

# ============================================================
# EXPLICACION PARA DUMMIES
# ============================================================
wf("$B/EXPLICACION_PARA_DUMMIES.md", <<'EOF');
# Explicacion Para Dummies: Que hice, como funciona y por que tome esas decisiones

## Que construi?

Construi una **tienda de libros online** dividida en 3 programas independientes (microservicios):

1. **User Service** - Maneja usuarios (registro, login, perfil)
2. **Book Service** - Maneja el catalogo de libros y el stock
3. **Order Service** - Maneja los pedidos de los usuarios

Cada uno corre en su propio contenedor Docker y tiene su propia base de datos PostgreSQL.

---

## Por que 3 programas separados y no uno solo?

Imagina que tienes una tienda fisica con 3 departamentos:
- Recursos Humanos (usuarios)
- Almacen (libros)
- Ventas (pedidos)

Si el almacen se incendia, Recursos Humanos sigue funcionando. Lo mismo pasa aqui:
- Si el Book Service se cae, los usuarios todavia pueden hacer login.
- Si el User Service se cae, los libros todavia se pueden ver.
- Cada servicio se puede actualizar sin afectar a los otros.

Esto se llama **arquitectura de microservicios**.

---

## Como funciona cada servicio?

### Dentro de cada servicio hay 4 capas:

```
HTTP Request
    |
    v
[Handler]     <- Recibe la request HTTP, la convierte a structs Go
    |
    v
[Service]     <- Aplica las reglas de negocio (validaciones, calculos)
    |
    v
[Repository]  <- Habla con la base de datos PostgreSQL
    |
    v
[Database]    <- PostgreSQL guarda los datos
```

**Por que 4 capas?**

Porque cada capa tiene UNA sola responsabilidad. Si cambias la base de datos de PostgreSQL a MongoDB, solo cambias el Repository. El Handler y el Service no se enteran.

---

## Como se comunican los servicios entre si?

### Cuando un usuario hace un pedido, pasan 5 cosas:

```
1. Usuario -> POST /orders -> Order Service
              (con JWT en el header)

2. Order Service valida el JWT
   (sin consultar la DB - solo verifica la firma matematica)

3. Order Service -> gRPC GetBook(book_id) -> Book Service
   <- {titulo, precio, stock disponible}

4. Order Service guarda el pedido en orders_db

5. Order Service -> HTTP POST /internal/stock/decrease -> Book Service
   <- { success: true }
```

### Por que dos formas de comunicacion (gRPC y HTTP)?

**gRPC** (paso 3): Es como hablar en codigo binario. Mas rapido, mas eficiente, y el compilador verifica que los mensajes sean correctos. Ideal para comunicacion frecuente entre servicios.

**HTTP** (paso 5): Es como hablar en texto plano (JSON). Mas facil de debuggear con curl o Postman. Ideal para operaciones simples.

---

## Que es JWT y por que lo uso?

JWT (JSON Web Token) es como un **pasaporte digital**.

Cuando haces login:
1. El servidor verifica tu email y password
2. Te da un "pasaporte" firmado matematicamente: `eyJhbGciOiJIUzI1NiJ9.eyJ1c2VyX2lkIjoiMTIzIn0.firma`
3. En cada request siguiente, presentas ese pasaporte
4. El servidor verifica la firma matematica (sin consultar la DB)

**Por que sin consultar la DB?**
Porque la firma matematica garantiza que el pasaporte es autentico. Si alguien lo modifica, la firma no coincide y se rechaza.

**Por que el mismo JWT_SECRET en User Service y Order Service?**
Porque el User Service firma el token con esa clave, y el Order Service necesita la misma clave para verificar la firma. Es como tener el mismo sello oficial.

---

## Que es bcrypt y por que lo uso para las contrasenas?

Nunca guardamos contrasenas en texto plano. En cambio:

```
"password123" -> bcrypt -> "$2a$10$N9qo8uLOickgx2ZMRZoMyeIjZAgcfl7p92ldGxad68LJZdL17lhWy"
```

**Por que bcrypt es especial?**
- Es **lento por diseno** (tarda ~100ms). Si alguien roba la DB, necesitaria anos para descifrar todas las contrasenas.
- Incluye un **salt aleatorio** automaticamente. Dos usuarios con la misma contrasena tienen hashes diferentes.
- Es **resistente a timing attacks**: siempre tarda el mismo tiempo, sin importar si la contrasena es correcta o no.

---

## Que es el Repository Pattern y por que lo uso?

```go
// Interfaz - el Service solo conoce esto
type UserRepository interface {
    Create(ctx context.Context, user *model.User) (*model.User, error)
    FindByEmail(ctx context.Context, email string) (*model.User, error)
}

// Implementacion concreta - usa PostgreSQL
type postgresUserRepository struct { db *pgxpool.Pool }
```

**Por que una interfaz?**
- Si manana quiero cambiar de PostgreSQL a MongoDB, solo cambio la implementacion.
- En tests, puedo crear un "FakeUserRepository" que no usa DB real.
- El Service no sabe (ni le importa) si los datos vienen de PostgreSQL, MongoDB, o un archivo de texto.

---

## Que es Dependency Injection y por que lo uso?

En `main.go`:
```go
// Creo las dependencias en orden
userRepo := repository.NewUserRepository(db)      // 1. Repository necesita DB
jwtManager := jwt.NewManager(secret, duration)    // 2. JWT Manager
userSvc := service.NewUserService(userRepo, jwt)  // 3. Service necesita Repository + JWT
userHandler := handler.NewUserHandler(userSvc)    // 4. Handler necesita Service
```

**Por que no crear las dependencias dentro de cada struct?**
Porque si el Service crea su propio Repository internamente, no puedo reemplazarlo en tests. Con inyeccion de dependencias, puedo pasar un "FakeRepository" en tests y el Service funciona igual.

---

## Que es Graceful Shutdown y por que lo uso?

Cuando Docker detiene un contenedor, envia una senal SIGTERM. Sin graceful shutdown:
- El servidor se cierra inmediatamente
- Las requests en curso se cortan a la mitad
- Los usuarios ven errores

Con graceful shutdown:
```go
signal.Notify(quit, syscall.SIGTERM)
<-quit  // Espera la senal

// Da 30 segundos para terminar las requests en curso
ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
srv.Shutdown(ctx)  // Cierra el servidor limpiamente
```

---

## Por que bases de datos separadas?

Cada servicio tiene su propia base de datos:
- `users_db` - solo para el User Service
- `books_db` - solo para el Book Service
- `orders_db` - solo para el Order Service

**Por que no una sola DB compartida?**

1. **Independencia**: Si cambio el esquema de `users`, no afecto a `books`.
2. **Escalabilidad**: Si `books` recibe mucho trafico, escalo solo esa DB.
3. **Tecnologia**: Podria usar Redis para `users` (sesiones rapidas) y PostgreSQL para `orders` (transacciones).

**El problema**: No puedo usar foreign keys entre bases de datos. La tabla `orders` tiene `user_id` y `book_id`, pero no puede referenciar las tablas de otras DBs. La integridad se mantiene a nivel de aplicacion (el Order Service verifica que el libro existe antes de crear el pedido).

---

## Que es gRPC y por que lo uso?

gRPC es una forma de comunicacion entre servicios que usa:
- **Protobuf** (Protocol Buffers): formato binario, mas compacto que JSON
- **HTTP/2**: mas eficiente que HTTP/1.1
- **Contrato tipado**: si cambias la API, el compilador lo detecta

El archivo `proto/book/book.proto` define el contrato:
```protobuf
service BookService {
  rpc GetBook(GetBookRequest) returns (GetBookResponse);
}
message GetBookRequest { string id = 1; }
message GetBookResponse { string id = 1; string title = 2; double price = 4; int32 stock = 5; }
```

De este archivo se genera automaticamente el codigo Go para cliente y servidor.

**Comparacion REST vs gRPC:**
| | REST/JSON | gRPC/Protobuf |
|--|--|--|
| Formato | Texto (JSON) | Binario |
| Velocidad | Normal | ~5x mas rapido |
| Tipado | Debil | Fuerte |
| Herramientas | curl, Postman | grpcurl |
| Uso ideal | APIs publicas | Comunicacion interna |

---

## Que es Docker y docker-compose?

**Docker**: Empaqueta cada servicio con todas sus dependencias en un "contenedor". Como una caja sellada que funciona igual en cualquier computadora.

**docker-compose**: Orquesta multiples contenedores. Con un solo comando levanta:
- 3 servicios Go
- 3 bases de datos PostgreSQL
- Las redes entre ellos
- Los volumenes para persistir datos

```bash
docker-compose up --build
# Esto hace:
# 1. Compila los 3 servicios Go
# 2. Crea las imagenes Docker
# 3. Levanta 6 contenedores (3 servicios + 3 DBs)
# 4. Ejecuta las migraciones SQL automaticamente
# 5. Conecta todo en una red privada
```

---

## Que es el Context en Go y por que lo paso en todas partes?

```go
func (s *userService) Register(ctx context.Context, req *model.RegisterRequest) {
    user, err := s.repo.Create(ctx, user)  // ctx se pasa al repository
}
```

El `context.Context` sirve para:
1. **Cancelacion**: Si el cliente cierra la conexion, el context se cancela y todas las operaciones en curso se detienen.
2. **Timeout**: Si una operacion tarda demasiado, el context expira automaticamente.
3. **Valores**: Pasamos el `user_id` del JWT a traves del context sin necesidad de parametros adicionales.

---

## Que es Error Wrapping y por que lo uso?

```go
// En el repository
return nil, fmt.Errorf("repository.Create: %w", err)

// En el service
return nil, fmt.Errorf("service.Register: %w", err)

// En el handler
if errors.Is(err, service.ErrEmailAlreadyExists) {
    // Retorna 409 Conflict
}
```

El `%w` "envuelve" el error original. Esto permite:
1. **Contexto**: Saber exactamente donde ocurrio el error (`repository.Create: pq: duplicate key`)
2. **Comparacion**: `errors.Is()` puede detectar el tipo de error aunque este envuelto en multiples capas
3. **Trazabilidad**: En los logs, el error completo muestra toda la cadena

---

## Resumen de decisiones de diseno

| Decision | Por que |
|----------|---------|
| 3 servicios separados | Independencia, escalabilidad, resiliencia |
| Repository Pattern | Desacoplar DB del negocio, facilitar tests |
| Dependency Injection | Testabilidad, flexibilidad |
| JWT stateless | Escala horizontalmente, sin sesiones en DB |
| bcrypt para passwords | Seguridad contra ataques de fuerza bruta |
| gRPC para GetBook | Eficiencia, contrato tipado |
| HTTP para DecreaseStock | Simplicidad, facil de debuggear |
| Bases de datos separadas | Independencia, escalabilidad por servicio |
| Graceful Shutdown | Evitar cortar requests en curso |
| Context propagation | Cancelacion, timeouts, valores compartidos |
| Error wrapping | Trazabilidad, comparacion de tipos de error |
| Structured logging (slog) | Logs en JSON para sistemas centralizados |
| Multi-stage Dockerfile | Imagenes pequenas (~15MB vs ~800MB) |
EOF

print "EXPLICACION_PARA_DUMMIES.md done\n";

# ============================================================
# POSTMAN COLLECTION
# ============================================================
wf("$B/postman/go-microservices.postman_collection.json", <<'EOF');
{
  "info": {
    "name": "Go Microservices",
    "description": "Coleccion completa. Flujo: Register -> Login (guarda token) -> usar endpoints.",
    "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json"
  },
  "variable": [
    {"key": "user_service_url", "value": "http://localhost:8080"},
    {"key": "book_service_url", "value": "http://localhost:8081"},
    {"key": "order_service_url", "value": "http://localhost:8082"},
    {"key": "token", "value": ""},
    {"key": "book_id", "value": ""}
  ],
  "item": [
    {
      "name": "User Service",
      "item": [
        {"name": "Health Check", "request": {"method": "GET", "url": "{{user_service_url}}/health"}},
        {
          "name": "Register User",
          "request": {
            "method": "POST", "url": "{{user_service_url}}/register",
            "header": [{"key": "Content-Type", "value": "application/json"}],
            "body": {"mode": "raw", "raw": "{\n  \"email\": \"user@example.com\",\n  \"password\": \"password123\",\n  \"name\": \"John Doe\"\n}"}
          }
        },
        {
          "name": "Login",
          "event": [{"listen": "test", "script": {"exec": ["var r=pm.response.json(); if(r.token){pm.collectionVariables.set('token',r.token);}"], "type": "text/javascript"}}],
          "request": {
            "method": "POST", "url": "{{user_service_url}}/login",
            "header": [{"key": "Content-Type", "value": "application/json"}],
            "body": {"mode": "raw", "raw": "{\n  \"email\": \"user@example.com\",\n  \"password\": \"password123\"\n}"}
          }
        },
        {
          "name": "Get Profile",
          "request": {"method": "GET", "url": "{{user_service_url}}/profile", "header": [{"key": "Authorization", "value": "Bearer {{token}}"}]}
        }
      ]
    },
    {
      "name": "Book Service",
      "item": [
        {"name": "Health Check", "request": {"method": "GET", "url": "{{book_service_url}}/health"}},
        {
          "name": "List Books",
          "event": [{"listen": "test", "script": {"exec": ["var b=pm.response.json(); if(b&&b.length>0){pm.collectionVariables.set('book_id',b[0].id);}"], "type": "text/javascript"}}],
          "request": {"method": "GET", "url": "{{book_service_url}}/books"}
        },
        {"name": "Get Book", "request": {"method": "GET", "url": "{{book_service_url}}/books/{{book_id}}"}},
        {
          "name": "Create Book",
          "request": {
            "method": "POST", "url": "{{book_service_url}}/books",
            "header": [{"key": "Content-Type", "value": "application/json"}],
            "body": {"mode": "raw", "raw": "{\n  \"title\": \"Learning Go\",\n  \"author\": \"Jon Bodner\",\n  \"price\": 45.99,\n  \"stock\": 15\n}"}
          }
        },
        {
          "name": "Update Book",
          "request": {
            "method": "PUT", "url": "{{book_service_url}}/books/{{book_id}}",
            "header": [{"key": "Content-Type", "value": "application/json"}],
            "body": {"mode": "raw", "raw": "{\n  \"price\": 39.99\n}"}
          }
        },
        {"name": "Delete Book", "request": {"method": "DELETE", "url": "{{book_service_url}}/books/{{book_id}}"}}
      ]
    },
    {
      "name": "Order Service",
      "item": [
        {"name": "Health Check", "request": {"method": "GET", "url": "{{order_service_url}}/health"}},
        {
          "name": "Create Order",
          "request": {
            "method": "POST", "url": "{{order_service_url}}/orders",
            "header": [{"key": "Content-Type", "value": "application/json"}, {"key": "Authorization", "value": "Bearer {{token}}"}],
            "body": {"mode": "raw", "raw": "{\n  \"book_id\": \"{{book_id}}\",\n  \"quantity\": 2\n}"}
          }
        },
        {
          "name": "List My Orders",
          "request": {"method": "GET", "url": "{{order_service_url}}/orders", "header": [{"key": "Authorization", "value": "Bearer {{token}}"}]}
        },
        {
          "name": "Get Order",
          "request": {"method": "GET", "url": "{{order_service_url}}/orders/:order_id", "header": [{"key": "Authorization", "value": "Bearer {{token}}"}]}
        }
      ]
    }
  ]
}
EOF

print "Postman collection done\n";
print "\n=== ALL FILES CREATED SUCCESSFULLY ===\n";
print "Total files: ";
my $count = 0;
use File::Find;
find(sub { $count++ if -f $_ }, $B);
print "$count\n";
