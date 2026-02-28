package handler
import (
	"encoding/json"; "errors"; "log/slog"; "net/http"
	"github.com/gorilla/mux"
	"github.com/example/go-microservices/order-service/internal/middleware"
	"github.com/example/go-microservices/order-service/internal/model"
	"github.com/example/go-microservices/order-service/internal/service"
)
type OrderHandler struct { orderService service.OrderService; logger *slog.Logger }
func NewOrderHandler(orderService service.OrderService, logger *slog.Logger) *OrderHandler { return &OrderHandler{orderService: orderService, logger: logger} }
func (h *OrderHandler) CreateOrder(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.GetUserIDFromContext(r.Context())
	if !ok { writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "unauthorized"}); return }
	var req model.CreateOrderRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil { writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request body"}); return }
	response, err := h.orderService.CreateOrder(r.Context(), userID, &req)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrBookNotFound): writeJSON(w, http.StatusNotFound, map[string]string{"error": "book not found"})
		case errors.Is(err, service.ErrInsufficientStock): writeJSON(w, http.StatusConflict, map[string]string{"error": "insufficient stock"})
		case errors.Is(err, service.ErrValidation): writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		default: h.logger.Error("create order error", slog.String("error", err.Error())); writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"})
		}
		return
	}
	writeJSON(w, http.StatusCreated, response)
}
func (h *OrderHandler) GetOrder(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.GetUserIDFromContext(r.Context())
	if !ok { writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "unauthorized"}); return }
	order, err := h.orderService.GetOrder(r.Context(), userID, mux.Vars(r)["id"])
	if err != nil {
		switch {
		case errors.Is(err, service.ErrOrderNotFound): writeJSON(w, http.StatusNotFound, map[string]string{"error": "order not found"})
		case errors.Is(err, service.ErrUnauthorized): writeJSON(w, http.StatusForbidden, map[string]string{"error": "access denied"})
		default: writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"})
		}
		return
	}
	writeJSON(w, http.StatusOK, order)
}
func (h *OrderHandler) GetUserOrders(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.GetUserIDFromContext(r.Context())
	if !ok { writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "unauthorized"}); return }
	orders, err := h.orderService.GetUserOrders(r.Context(), userID)
	if err != nil { h.logger.Error("get user orders error", slog.String("error", err.Error())); writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"}); return }
	writeJSON(w, http.StatusOK, orders)
}
func (h *OrderHandler) HealthCheck(w http.ResponseWriter, r *http.Request) { writeJSON(w, http.StatusOK, map[string]string{"status": "ok", "service": "order-service"}) }
func writeJSON(w http.ResponseWriter, statusCode int, data interface{}) {
	w.Header().Set("Content-Type", "application/json"); w.WriteHeader(statusCode); json.NewEncoder(w).Encode(data)
}
