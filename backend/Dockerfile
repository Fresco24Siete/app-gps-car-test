# Stage 1: Build Go binary
FROM golang:1.22-alpine AS builder

WORKDIR /app

COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -o /server .

# Stage 2: Minimal Alpine runtime
FROM alpine:3.20

RUN apk add --no-cache ca-certificates wget

COPY --from=builder /server /server

EXPOSE 8080
ENV PORT=8080

CMD ["/server"]
