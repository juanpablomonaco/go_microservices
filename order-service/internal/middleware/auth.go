package middleware
import (
	"context"; "encoding/json"; "net/http"; "strings"
	"github.com/golang-jwt/jwt/v5"
)
type contextKey string
const UserIDKey contextKey = "user_id"
type Claims struct { UserID string `json:"user_id"`; Email string `json:"email"`; jwt.RegisteredClaims }
func AuthMiddleware(jwtSecret string) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			authHeader := r.Header.Get("Authorization")
			if authHeader == "" { writeError(w, http.StatusUnauthorized, "authorization header is required"); return }
			parts := strings.SplitN(authHeader, " ", 2)
			if len(parts) != 2 || strings.ToLower(parts[0]) != "bearer" { writeError(w, http.StatusUnauthorized, "authorization header format must be: Bearer <token>"); return }
			token, err := jwt.ParseWithClaims(parts[1], &Claims{}, func(token *jwt.Token) (interface{}, error) {
				if _, ok := token.Method.(*jwt.SigningMethodHMAC); !ok { return nil, jwt.ErrSignatureInvalid }
				return []byte(jwtSecret), nil
			})
			if err != nil || !token.Valid { writeError(w, http.StatusUnauthorized, "invalid or expired token"); return }
			claims, ok := token.Claims.(*Claims)
			if !ok { writeError(w, http.StatusUnauthorized, "invalid token claims"); return }
			ctx := context.WithValue(r.Context(), UserIDKey, claims.UserID)
			next.ServeHTTP(w, r.WithContext(ctx))
		})
	}
}
func GetUserIDFromContext(ctx context.Context) (string, bool) { userID, ok := ctx.Value(UserIDKey).(string); return userID, ok }
func writeError(w http.ResponseWriter, statusCode int, message string) {
	w.Header().Set("Content-Type", "application/json"); w.WriteHeader(statusCode)
	json.NewEncoder(w).Encode(map[string]string{"error": message})
}
