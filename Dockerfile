FROM golang:1.27.4-alpine3.23 AS build
WORKDIR /src

COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/entra-expiry .

FROM alpine:3.23
LABEL org.opencontainers.image.source=https://github.com/rijojohn85/entra-expiry
RUN adduser -D -u 10001 app
WORKDIR /app
COPY --from=build /out/entra-expiry .
COPY config.yaml .
USER app

EXPOSE 8081
CMD ["./entra-expiry", "serve"]
