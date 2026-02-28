// Package service implementa la logica de negocio del User Service.
package service
import (
	"context"; "errors"; "fmt"; "log/slog"; "strings"
	"golang.org/x/crypto/bcrypt"
	"github.com/example/go-microservices/user-service/internal/model"
	"github.com/example/go-microservices/user-service/internal/repository"
	"github.com/example/go-microservices/user-service/pkg/jwt"
)
var (
	ErrEmailAlreadyExists = errors.New("email already exists")
	ErrInvalidCredentials = errors.New("invalid email or password")
	ErrUserNotFound       = errors.New("user not found")
	ErrValidation         = errors.New("validation error")
)
type UserService interface {
	Register(ctx context.Context, req *model.RegisterRequest) (*model.UserResponse, error)
	Login(ctx context.Context, req *model.LoginRequest) (*model.LoginResponse, error)
	GetProfile(ctx context.Context, userID string) (*model.UserResponse, error)
}
type userService struct { repo repository.UserRepository; jwtManager *jwt.Manager; logger *slog.Logger }
func NewUserService(repo repository.UserRepository, jwtManager *jwt.Manager, logger *slog.Logger) UserService {
	return &userService{repo: repo, jwtManager: jwtManager, logger: logger}
}
func (s *userService) Register(ctx context.Context, req *model.RegisterRequest) (*model.UserResponse, error) {
	if strings.TrimSpace(req.Email) == "" || !strings.Contains(req.Email, "@") { return nil, fmt.Errorf("%w: email is invalid", ErrValidation) }
	if len(req.Password) < 8 { return nil, fmt.Errorf("%w: password must be at least 8 characters", ErrValidation) }
	if strings.TrimSpace(req.Name) == "" { return nil, fmt.Errorf("%w: name is required", ErrValidation) }
	existing, err := s.repo.FindByEmail(ctx, strings.ToLower(req.Email))
	if err == nil && existing != nil { return nil, ErrEmailAlreadyExists }
	passwordHash, err := bcrypt.GenerateFromPassword([]byte(req.Password), bcrypt.DefaultCost)
	if err != nil { return nil, fmt.Errorf("service.Register: %w", err) }
	created, err := s.repo.Create(ctx, &model.User{Email: strings.ToLower(req.Email), PasswordHash: string(passwordHash), Name: req.Name})
	if err != nil { return nil, fmt.Errorf("service.Register: %w", err) }
	s.logger.Info("user registered", slog.String("user_id", created.ID))
	response := created.ToResponse()
	return &response, nil
}
func (s *userService) Login(ctx context.Context, req *model.LoginRequest) (*model.LoginResponse, error) {
	user, err := s.repo.FindByEmail(ctx, strings.ToLower(req.Email))
	if err != nil { return nil, ErrInvalidCredentials }
	if err := bcrypt.CompareHashAndPassword([]byte(user.PasswordHash), []byte(req.Password)); err != nil { return nil, ErrInvalidCredentials }
	token, err := s.jwtManager.Generate(user.ID, user.Email)
	if err != nil { return nil, fmt.Errorf("service.Login: %w", err) }
	s.logger.Info("user logged in", slog.String("user_id", user.ID))
	return &model.LoginResponse{Token: token, User: user.ToResponse()}, nil
}
func (s *userService) GetProfile(ctx context.Context, userID string) (*model.UserResponse, error) {
	user, err := s.repo.FindByID(ctx, userID)
	if err != nil { return nil, ErrUserNotFound }
	response := user.ToResponse()
	return &response, nil
}
