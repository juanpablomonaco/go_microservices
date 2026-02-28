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
