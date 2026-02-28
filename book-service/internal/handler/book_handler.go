package handler
import (
	"encoding/json"; "errors"; "log/slog"; "net/http"
	"github.com/gorilla/mux"
	"github.com/example/go-microservices/book-service/internal/model"
	"github.com/example/go-microservices/book-service/internal/service"
)
type BookHandler struct { bookService service.BookService; logger *slog.Logger }
func NewBookHandler(bookService service.BookService, logger *slog.Logger) *BookHandler { return &BookHandler{bookService: bookService, logger: logger} }
func (h *BookHandler) CreateBook(w http.ResponseWriter, r *http.Request) {
	var req model.CreateBookRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil { writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request body"}); return }
	book, err := h.bookService.Create(r.Context(), &req)
	if err != nil {
		if errors.Is(err, service.ErrValidation) { writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()}); return }
		h.logger.Error("create book error", slog.String("error", err.Error()))
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"}); return
	}
	writeJSON(w, http.StatusCreated, book)
}
func (h *BookHandler) GetAllBooks(w http.ResponseWriter, r *http.Request) {
	books, err := h.bookService.GetAll(r.Context())
	if err != nil { h.logger.Error("get all books error", slog.String("error", err.Error())); writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"}); return }
	writeJSON(w, http.StatusOK, books)
}
func (h *BookHandler) GetBook(w http.ResponseWriter, r *http.Request) {
	book, err := h.bookService.GetByID(r.Context(), mux.Vars(r)["id"])
	if err != nil {
		if errors.Is(err, service.ErrBookNotFound) { writeJSON(w, http.StatusNotFound, map[string]string{"error": "book not found"}); return }
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"}); return
	}
	writeJSON(w, http.StatusOK, book)
}
func (h *BookHandler) UpdateBook(w http.ResponseWriter, r *http.Request) {
	var req model.UpdateBookRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil { writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request body"}); return }
	book, err := h.bookService.Update(r.Context(), mux.Vars(r)["id"], &req)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrBookNotFound): writeJSON(w, http.StatusNotFound, map[string]string{"error": "book not found"})
		case errors.Is(err, service.ErrValidation): writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		default: writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"})
		}
		return
	}
	writeJSON(w, http.StatusOK, book)
}
func (h *BookHandler) DeleteBook(w http.ResponseWriter, r *http.Request) {
	if err := h.bookService.Delete(r.Context(), mux.Vars(r)["id"]); err != nil {
		if errors.Is(err, service.ErrBookNotFound) { writeJSON(w, http.StatusNotFound, map[string]string{"error": "book not found"}); return }
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"}); return
	}
	w.WriteHeader(http.StatusNoContent)
}
func (h *BookHandler) DecreaseStock(w http.ResponseWriter, r *http.Request) {
	var req model.DecreaseStockRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil { writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request body"}); return }
	if err := h.bookService.DecreaseStock(r.Context(), req.BookID, req.Quantity); err != nil {
		if errors.Is(err, service.ErrInsufficientStock) { writeJSON(w, http.StatusConflict, model.DecreaseStockResponse{Success: false, Message: "insufficient stock"}); return }
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"}); return
	}
	writeJSON(w, http.StatusOK, model.DecreaseStockResponse{Success: true, Message: "stock updated successfully"})
}
func (h *BookHandler) HealthCheck(w http.ResponseWriter, r *http.Request) { writeJSON(w, http.StatusOK, map[string]string{"status": "ok", "service": "book-service"}) }
func writeJSON(w http.ResponseWriter, statusCode int, data interface{}) {
	w.Header().Set("Content-Type", "application/json"); w.WriteHeader(statusCode); json.NewEncoder(w).Encode(data)
}
