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
