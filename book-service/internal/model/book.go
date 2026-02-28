package model
import "time"
type Book struct {
	ID string `db:"id" json:"id"`; Title string `db:"title" json:"title"`; Author string `db:"author" json:"author"`
	Price float64 `db:"price" json:"price"`; Stock int `db:"stock" json:"stock"`; CreatedAt time.Time `db:"created_at" json:"created_at"`
}
type CreateBookRequest struct { Title string `json:"title"`; Author string `json:"author"`; Price float64 `json:"price"`; Stock int `json:"stock"` }
type UpdateBookRequest struct { Title *string `json:"title"`; Author *string `json:"author"`; Price *float64 `json:"price"`; Stock *int `json:"stock"` }
type DecreaseStockRequest struct { BookID string `json:"book_id"`; Quantity int `json:"quantity"` }
type DecreaseStockResponse struct { Success bool `json:"success"`; Message string `json:"message"` }
