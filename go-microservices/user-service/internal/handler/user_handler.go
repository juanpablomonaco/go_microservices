// Package handler implementa los handlers HTTP del User Service.
package handler
import (
	"encoding/json"; "errors"; "log/slog"; "net/http"
	"github.com/example/go-microservices/user-service/internal/middleware"
	"github.com/example/go-microservices/user-service/internal/model"
	"github.com/example/go-microservices/user-service/internal/service"
)
type UserHandler struct { userService service.UserService; logger *slog.Logger }
func NewUserHandler(userService service.UserService, logger *slog.Logger) *UserHandler { return &UserHandler{userService: userService, logger: logger} }
func (h *UserHandler) Register(w http.ResponseWriter, r *http.Request) {
	var req model.RegisterRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil { writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request body: " + err.Error()}); return }
	user, err := h.userService.Register(r.Context(), &req)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrEmailAlreadyExists): writeJSON(w, http.StatusConflict, map[string]string{"error": "email already registered"})
		case errors.Is(err, service.ErrValidation): writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		default: h.logger.Error("register error", slog.String("error", err.Error())); writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"})
		}
		return
	}
	writeJSON(w, http.StatusCreated, user)
}
func (h *UserHandler) Login(w http.ResponseWriter, r *http.Request) {
	var req model.LoginRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil { writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request body"}); return }
	response, err := h.userService.Login(r.Context(), &req)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrInvalidCredentials): writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "invalid email or password"})
		default: h.logger.Error("login error", slog.String("error", err.Error())); writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"})
		}
		return
	}
	writeJSON(w, http.StatusOK, response)
}
func (h *UserHandler) GetProfile(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.GetUserIDFromContext(r.Context())
	if !ok { writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "unauthorized"}); return }
	user, err := h.userService.GetProfile(r.Context(), userID)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrUserNotFound): writeJSON(w, http.StatusNotFound, map[string]string{"error": "user not found"})
		default: h.logger.Error("get profile error", slog.String("error", err.Error())); writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "internal server error"})
		}
		return
	}
	writeJSON(w, http.StatusOK, user)
}
func (h *UserHandler) HealthCheck(w http.ResponseWriter, r *http.Request) { writeJSON(w, http.StatusOK, map[string]string{"status": "ok", "service": "user-service"}) }
func writeJSON(w http.ResponseWriter, statusCode int, data interface{}) {
	w.Header().Set("Content-Type", "application/json"); w.WriteHeader(statusCode); json.NewEncoder(w).Encode(data)
}
