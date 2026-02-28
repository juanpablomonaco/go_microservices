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
