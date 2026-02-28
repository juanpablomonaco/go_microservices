// Package middleware provee middlewares HTTP para el User Service.
package middleware
import (
	"context"; "encoding/json"; "net/http"; "strings"
	"github.com/example/go-microservices/user-service/pkg/jwt"
)
type contextKey string
const (UserIDKey contextKey = "user_id"; UserEmailKey contextKey = "user_email")
func AuthMiddleware(jwtManager *jwt.Manager) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			authHeader := r.Header.Get("Authorization")
			if authHeader == "" { writeError(w, http.StatusUnauthorized, "authorization header is required"); return }
			parts := strings.SplitN(authHeader, " ", 2)
			if len(parts) != 2 || strings.ToLower(parts[0]) != "bearer" { writeError(w, http.StatusUnauthorized, "authorization header format must be: Bearer <token>"); return }
			claims, err := jwtManager.Validate(parts[1])
			if err != nil { writeError(w, http.StatusUnauthorized, "invalid or expired token"); return }
			ctx := context.WithValue(r.Context(), UserIDKey, claims.UserID)
			ctx = context.WithValue(ctx, UserEmailKey, claims.Email)
			next.ServeHTTP(w, r.WithContext(ctx))
		})
	}
}
func GetUserIDFromContext(ctx context.Context) (string, bool) { userID, ok := ctx.Value(UserIDKey).(string); return userID, ok }
func writeError(w http.ResponseWriter, statusCode int, message string) {
	w.Header().Set("Content-Type", "application/json"); w.WriteHeader(statusCode)
	json.NewEncoder(w).Encode(map[string]string{"error": message})
}
