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
