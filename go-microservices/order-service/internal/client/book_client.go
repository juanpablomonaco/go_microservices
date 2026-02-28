package client
import (
	"bytes"; "context"; "encoding/json"; "fmt"; "net/http"; "time"
	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"
	bookpb "github.com/example/go-microservices/proto/book"
)
type BookInfo struct { ID string; Title string; Author string; Price float64; Stock int }
type BookClient interface {
	GetBook(ctx context.Context, bookID string) (*BookInfo, error)
	DecreaseStock(ctx context.Context, bookID string, quantity int) error
}
type bookClient struct { grpcClient bookpb.BookServiceClient; httpClient *http.Client; bookServiceURL string }
func NewBookClient(bookServiceURL, bookServiceGRPCAddr string) (BookClient, func(), error) {
	conn, err := grpc.Dial(bookServiceGRPCAddr, grpc.WithTransportCredentials(insecure.NewCredentials()))
	if err != nil { return nil, nil, fmt.Errorf("failed to connect to book service gRPC: %w", err) }
	return &bookClient{grpcClient: bookpb.NewBookServiceClient(conn), httpClient: &http.Client{Timeout: 10 * time.Second}, bookServiceURL: bookServiceURL}, func() { conn.Close() }, nil
}
func (c *bookClient) GetBook(ctx context.Context, bookID string) (*BookInfo, error) {
	resp, err := c.grpcClient.GetBook(ctx, &bookpb.GetBookRequest{Id: bookID})
	if err != nil { return nil, fmt.Errorf("book client GetBook gRPC: %w", err) }
	return &BookInfo{ID: resp.GetId(), Title: resp.GetTitle(), Author: resp.GetAuthor(), Price: resp.GetPrice(), Stock: int(resp.GetStock())}, nil
}
func (c *bookClient) DecreaseStock(ctx context.Context, bookID string, quantity int) error {
	body, _ := json.Marshal(map[string]interface{}{"book_id": bookID, "quantity": quantity})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, fmt.Sprintf("%s/internal/stock/decrease", c.bookServiceURL), bytes.NewBuffer(body))
	if err != nil { return fmt.Errorf("book client DecreaseStock: %w", err) }
	req.Header.Set("Content-Type", "application/json")
	resp, err := c.httpClient.Do(req)
	if err != nil { return fmt.Errorf("book client DecreaseStock HTTP: %w", err) }
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusConflict { return fmt.Errorf("insufficient stock for book %s", bookID) }
	if resp.StatusCode != http.StatusOK { return fmt.Errorf("book service returned status %d", resp.StatusCode) }
	return nil
}
