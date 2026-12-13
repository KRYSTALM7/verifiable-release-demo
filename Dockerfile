# Build stage
FROM golang:1.21-alpine AS builder

WORKDIR /build

# Copy go mod files
COPY go.mod ./

# Download dependencies
RUN go mod download

# Copy source code
COPY *.go ./

# Build the application
# CGO_ENABLED=0 for static binary
# -ldflags sets version at build time
ARG VERSION=dev
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-X main.version=${VERSION}" -o app .

# Final stage - minimal distroless image
FROM gcr.io/distroless/static-debian12:nonroot

# Copy binary from builder
COPY --from=builder /build/app /app

# Use non-root user (distroless nonroot is UID 65532)
USER 65532:65532

# Expose port
EXPOSE 8080

# Run the application
ENTRYPOINT ["/app"]
