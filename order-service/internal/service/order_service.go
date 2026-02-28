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
