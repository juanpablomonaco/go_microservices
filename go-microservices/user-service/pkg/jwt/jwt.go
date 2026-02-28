// Package jwt provee utilidades para generar y validar tokens JWT.
package jwt
import (
	"fmt"; "time"
	"github.com/golang-jwt/jwt/v5"
)
type Claims struct {
	UserID string `json:"user_id"`
	Email  string `json:"email"`
	jwt.RegisteredClaims
}
type Manager struct { secretKey string; tokenDuration time.Duration }
func NewManager(secretKey string, tokenDuration time.Duration) *Manager { return &Manager{secretKey: secretKey, tokenDuration: tokenDuration} }
func (m *Manager) Generate(userID, email string) (string, error) {
	claims := &Claims{UserID: userID, Email: email, RegisteredClaims: jwt.RegisteredClaims{ExpiresAt: jwt.NewNumericDate(time.Now().Add(m.tokenDuration)), IssuedAt: jwt.NewNumericDate(time.Now()), Issuer: "user-service"}}
	token := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	signed, err := token.SignedString([]byte(m.secretKey))
	if err != nil { return "", fmt.Errorf("jwt.Generate: %w", err) }
	return signed, nil
}
func (m *Manager) Validate(tokenString string) (*Claims, error) {
	token, err := jwt.ParseWithClaims(tokenString, &Claims{}, func(token *jwt.Token) (interface{}, error) {
		if _, ok := token.Method.(*jwt.SigningMethodHMAC); !ok { return nil, fmt.Errorf("unexpected signing method: %v", token.Header["alg"]) }
		return []byte(m.secretKey), nil
	})
	if err != nil { return nil, fmt.Errorf("jwt.Validate: %w", err) }
	claims, ok := token.Claims.(*Claims)
	if !ok || !token.Valid { return nil, fmt.Errorf("jwt.Validate: invalid token claims") }
	return claims, nil
}
