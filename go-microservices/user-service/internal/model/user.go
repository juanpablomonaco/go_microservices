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
