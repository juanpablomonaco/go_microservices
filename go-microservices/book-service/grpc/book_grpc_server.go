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
