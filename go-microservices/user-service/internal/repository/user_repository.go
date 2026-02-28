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
