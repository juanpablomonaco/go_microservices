CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE TABLE IF NOT EXISTS books (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title VARCHAR(255) NOT NULL,
    author VARCHAR(255) NOT NULL,
    price DECIMAL(10, 2) NOT NULL CHECK (price >= 0),
    stock INTEGER NOT NULL DEFAULT 0 CHECK (stock >= 0),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_books_title ON books(title);
INSERT INTO books (title, author, price, stock) VALUES
    ('Clean Code', 'Robert C. Martin', 29.99, 50),
    ('The Pragmatic Programmer', 'David Thomas, Andrew Hunt', 34.99, 30),
    ('Design Patterns', 'Gang of Four', 44.99, 20),
    ('Go Programming Language', 'Alan Donovan, Brian Kernighan', 39.99, 40),
    ('Microservices Patterns', 'Chris Richardson', 49.99, 25)
ON CONFLICT DO NOTHING;
