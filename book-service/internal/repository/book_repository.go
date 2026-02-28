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
