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
