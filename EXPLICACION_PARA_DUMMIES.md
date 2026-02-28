# Explicacion Para Dummies: Que hice, como funciona y por que tome esas decisiones

## Que construi?

Construi una **tienda de libros online** dividida en 3 programas independientes (microservicios):

1. **User Service** - Maneja usuarios (registro, login, perfil)
2. **Book Service** - Maneja el catalogo de libros y el stock
3. **Order Service** - Maneja los pedidos de los usuarios

Cada uno corre en su propio contenedor Docker y tiene su propia base de datos PostgreSQL.

---

## Por que 3 programas separados y no uno solo?

Imagina que tienes una tienda fisica con 3 departamentos:
- Recursos Humanos (usuarios)
- Almacen (libros)
- Ventas (pedidos)

Si el almacen se incendia, Recursos Humanos sigue funcionando. Lo mismo pasa aqui:
- Si el Book Service se cae, los usuarios todavia pueden hacer login.
- Si el User Service se cae, los libros todavia se pueden ver.
- Cada servicio se puede actualizar sin afectar a los otros.

Esto se llama **arquitectura de microservicios**.

---

## Como funciona cada servicio?

### Dentro de cada servicio hay 4 capas:

```
HTTP Request
    |
    v
[Handler]     <- Recibe la request HTTP, la convierte a structs Go
    |
    v
[Service]     <- Aplica las reglas de negocio (validaciones, calculos)
    |
    v
[Repository]  <- Habla con la base de datos PostgreSQL
    |
    v
[Database]    <- PostgreSQL guarda los datos
```

**Por que 4 capas?**

Porque cada capa tiene UNA sola responsabilidad. Si cambias la base de datos de PostgreSQL a MongoDB, solo cambias el Repository. El Handler y el Service no se enteran.

---

## Como se comunican los servicios entre si?

### Cuando un usuario hace un pedido, pasan 5 cosas:

```
1. Usuario -> POST /orders -> Order Service
              (con JWT en el header)

2. Order Service valida el JWT
   (sin consultar la DB - solo verifica la firma matematica)

3. Order Service -> gRPC GetBook(book_id) -> Book Service
   <- {titulo, precio, stock disponible}

4. Order Service guarda el pedido en orders_db

5. Order Service -> HTTP POST /internal/stock/decrease -> Book Service
   <- { success: true }
```

### Por que dos formas de comunicacion (gRPC y HTTP)?

**gRPC** (paso 3): Es como hablar en codigo binario. Mas rapido, mas eficiente, y el compilador verifica que los mensajes sean correctos. Ideal para comunicacion frecuente entre servicios.

**HTTP** (paso 5): Es como hablar en texto plano (JSON). Mas facil de debuggear con curl o Postman. Ideal para operaciones simples.

---

## Que es JWT y por que lo uso?

JWT (JSON Web Token) es como un **pasaporte digital**.

Cuando haces login:
1. El servidor verifica tu email y password
2. Te da un "pasaporte" firmado matematicamente: `eyJhbGciOiJIUzI1NiJ9.eyJ1c2VyX2lkIjoiMTIzIn0.firma`
3. En cada request siguiente, presentas ese pasaporte
4. El servidor verifica la firma matematica (sin consultar la DB)

**Por que sin consultar la DB?**
Porque la firma matematica garantiza que el pasaporte es autentico. Si alguien lo modifica, la firma no coincide y se rechaza.

**Por que el mismo JWT_SECRET en User Service y Order Service?**
Porque el User Service firma el token con esa clave, y el Order Service necesita la misma clave para verificar la firma. Es como tener el mismo sello oficial.

---

## Que es bcrypt y por que lo uso para las contrasenas?

Nunca guardamos contrasenas en texto plano. En cambio:

```
"password123" -> bcrypt -> "$2a$10$N9qo8uLOickgx2ZMRZoMyeIjZAgcfl7p92ldGxad68LJZdL17lhWy"
```

**Por que bcrypt es especial?**
- Es **lento por diseno** (tarda ~100ms). Si alguien roba la DB, necesitaria anos para descifrar todas las contrasenas.
- Incluye un **salt aleatorio** automaticamente. Dos usuarios con la misma contrasena tienen hashes diferentes.
- Es **resistente a timing attacks**: siempre tarda el mismo tiempo, sin importar si la contrasena es correcta o no.

---

## Que es el Repository Pattern y por que lo uso?

```go
// Interfaz - el Service solo conoce esto
type UserRepository interface {
    Create(ctx context.Context, user *model.User) (*model.User, error)
    FindByEmail(ctx context.Context, email string) (*model.User, error)
}

// Implementacion concreta - usa PostgreSQL
type postgresUserRepository struct { db *pgxpool.Pool }
```

**Por que una interfaz?**
- Si manana quiero cambiar de PostgreSQL a MongoDB, solo cambio la implementacion.
- En tests, puedo crear un "FakeUserRepository" que no usa DB real.
- El Service no sabe (ni le importa) si los datos vienen de PostgreSQL, MongoDB, o un archivo de texto.

---

## Que es Dependency Injection y por que lo uso?

En `main.go`:
```go
// Creo las dependencias en orden
userRepo := repository.NewUserRepository(db)      // 1. Repository necesita DB
jwtManager := jwt.NewManager(secret, duration)    // 2. JWT Manager
userSvc := service.NewUserService(userRepo, jwt)  // 3. Service necesita Repository + JWT
userHandler := handler.NewUserHandler(userSvc)    // 4. Handler necesita Service
```

**Por que no crear las dependencias dentro de cada struct?**
Porque si el Service crea su propio Repository internamente, no puedo reemplazarlo en tests. Con inyeccion de dependencias, puedo pasar un "FakeRepository" en tests y el Service funciona igual.

---

## Que es Graceful Shutdown y por que lo uso?

Cuando Docker detiene un contenedor, envia una senal SIGTERM. Sin graceful shutdown:
- El servidor se cierra inmediatamente
- Las requests en curso se cortan a la mitad
- Los usuarios ven errores

Con graceful shutdown:
```go
signal.Notify(quit, syscall.SIGTERM)
<-quit  // Espera la senal

// Da 30 segundos para terminar las requests en curso
ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
srv.Shutdown(ctx)  // Cierra el servidor limpiamente
```

---

## Por que bases de datos separadas?

Cada servicio tiene su propia base de datos:
- `users_db` - solo para el User Service
- `books_db` - solo para el Book Service
- `orders_db` - solo para el Order Service

**Por que no una sola DB compartida?**

1. **Independencia**: Si cambio el esquema de `users`, no afecto a `books`.
2. **Escalabilidad**: Si `books` recibe mucho trafico, escalo solo esa DB.
3. **Tecnologia**: Podria usar Redis para `users` (sesiones rapidas) y PostgreSQL para `orders` (transacciones).

**El problema**: No puedo usar foreign keys entre bases de datos. La tabla `orders` tiene `user_id` y `book_id`, pero no puede referenciar las tablas de otras DBs. La integridad se mantiene a nivel de aplicacion (el Order Service verifica que el libro existe antes de crear el pedido).

---

## Que es gRPC y por que lo uso?

gRPC es una forma de comunicacion entre servicios que usa:
- **Protobuf** (Protocol Buffers): formato binario, mas compacto que JSON
- **HTTP/2**: mas eficiente que HTTP/1.1
- **Contrato tipado**: si cambias la API, el compilador lo detecta

El archivo `proto/book/book.proto` define el contrato:
```protobuf
service BookService {
  rpc GetBook(GetBookRequest) returns (GetBookResponse);
}
message GetBookRequest { string id = 1; }
message GetBookResponse { string id = 1; string title = 2; double price = 4; int32 stock = 5; }
```

De este archivo se genera automaticamente el codigo Go para cliente y servidor.

**Comparacion REST vs gRPC:**
| | REST/JSON | gRPC/Protobuf |
|--|--|--|
| Formato | Texto (JSON) | Binario |
| Velocidad | Normal | ~5x mas rapido |
| Tipado | Debil | Fuerte |
| Herramientas | curl, Postman | grpcurl |
| Uso ideal | APIs publicas | Comunicacion interna |

---

## Que es Docker y docker-compose?

**Docker**: Empaqueta cada servicio con todas sus dependencias en un "contenedor". Como una caja sellada que funciona igual en cualquier computadora.

**docker-compose**: Orquesta multiples contenedores. Con un solo comando levanta:
- 3 servicios Go
- 3 bases de datos PostgreSQL
- Las redes entre ellos
- Los volumenes para persistir datos

```bash
docker-compose up --build
# Esto hace:
# 1. Compila los 3 servicios Go
# 2. Crea las imagenes Docker
# 3. Levanta 6 contenedores (3 servicios + 3 DBs)
# 4. Ejecuta las migraciones SQL automaticamente
# 5. Conecta todo en una red privada
```

---

## Que es el Context en Go y por que lo paso en todas partes?

```go
func (s *userService) Register(ctx context.Context, req *model.RegisterRequest) {
    user, err := s.repo.Create(ctx, user)  // ctx se pasa al repository
}
```

El `context.Context` sirve para:
1. **Cancelacion**: Si el cliente cierra la conexion, el context se cancela y todas las operaciones en curso se detienen.
2. **Timeout**: Si una operacion tarda demasiado, el context expira automaticamente.
3. **Valores**: Pasamos el `user_id` del JWT a traves del context sin necesidad de parametros adicionales.

---

## Que es Error Wrapping y por que lo uso?

```go
// En el repository
return nil, fmt.Errorf("repository.Create: %w", err)

// En el service
return nil, fmt.Errorf("service.Register: %w", err)

// En el handler
if errors.Is(err, service.ErrEmailAlreadyExists) {
    // Retorna 409 Conflict
}
```

El `%w` "envuelve" el error original. Esto permite:
1. **Contexto**: Saber exactamente donde ocurrio el error (`repository.Create: pq: duplicate key`)
2. **Comparacion**: `errors.Is()` puede detectar el tipo de error aunque este envuelto en multiples capas
3. **Trazabilidad**: En los logs, el error completo muestra toda la cadena

---

## Resumen de decisiones de diseno

| Decision | Por que |
|----------|---------|
| 3 servicios separados | Independencia, escalabilidad, resiliencia |
| Repository Pattern | Desacoplar DB del negocio, facilitar tests |
| Dependency Injection | Testabilidad, flexibilidad |
| JWT stateless | Escala horizontalmente, sin sesiones en DB |
| bcrypt para passwords | Seguridad contra ataques de fuerza bruta |
| gRPC para GetBook | Eficiencia, contrato tipado |
| HTTP para DecreaseStock | Simplicidad, facil de debuggear |
| Bases de datos separadas | Independencia, escalabilidad por servicio |
| Graceful Shutdown | Evitar cortar requests en curso |
| Context propagation | Cancelacion, timeouts, valores compartidos |
| Error wrapping | Trazabilidad, comparacion de tipos de error |
| Structured logging (slog) | Logs en JSON para sistemas centralizados |
| Multi-stage Dockerfile | Imagenes pequenas (~15MB vs ~800MB) |
