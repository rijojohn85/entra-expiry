FROM golang:1.27-alpine3.22 AS build
WORKDIR /app
COPY . .
RUN CGO_ENABLED=0 go build  -o entra-expiry .

FROM alpine:3.22
WORKDIR /app
COPY --from=build /app/entra-expiry .
CMD ["./entra-expiry", "serve"]