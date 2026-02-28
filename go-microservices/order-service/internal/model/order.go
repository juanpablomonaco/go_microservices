package model
import "time"
type OrderStatus string
const (OrderStatusPending OrderStatus = "pending"; OrderStatusConfirmed OrderStatus = "confirmed"; OrderStatusCancelled OrderStatus = "cancelled")
type Order struct {
	ID string `db:"id" json:"id"`; UserID string `db:"user_id" json:"user_id"`; BookID string `db:"book_id" json:"book_id"`
	Quantity int `db:"quantity" json:"quantity"`; TotalPrice float64 `db:"total_price" json:"total_price"`
	Status OrderStatus `db:"status" json:"status"`; CreatedAt time.Time `db:"created_at" json:"created_at"`
}
type CreateOrderRequest struct { BookID string `json:"book_id"`; Quantity int `json:"quantity"` }
type CreateOrderResponse struct { Order *Order `json:"order"`; Message string `json:"message"` }
