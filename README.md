# Verifiable Release Demo

**STATUS**: Only the Go service and container build are tested. The GitHub Actions release workflow, verification scripts, and offline deployment are UNTESTED.

A proof-of-concept demonstrating software release verification including offline environments.

## Project Status

**Phase 1: TESTED** ✅
- Go HTTP server with /healthz and /version endpoints
- Unit tests pass
- Multi-stage Dockerfile with distroless base (~17MB)
- Non-root user (UID 65532)

**Phase 2: UNTESTED**
- GitHub Actions release workflow
- Signing and attestations

**Phase 3: UNTESTED**
- Verification scripts

**Phase 4: UNTESTED**
- Offline deployment

## Phase 1: Application & Container (TESTED)

### Local Testing

```bash
# Run tests
go test -v

# Build and run
go run main.go
# In another terminal: curl http://localhost:8080/healthz

# Build Docker image
docker build -t verifiable-demo:test --build-arg VERSION=v0.1.0-test .

# Run container
docker run -p 8081:8080 verifiable-demo:test
# In another terminal: curl http://localhost:8081/healthz
```

## Phase 2-4: UNTESTED

The workflow, verification, and deployment scripts exist but have not been tested.

---

## Architecture

### Application
- **Language**: Go 1.21
- **Endpoints**: `/healthz`, `/version`
- **Configuration**: Port via `PORT` env var (default: 8080)

### Container
- **Base**: `gcr.io/distroless/static-debian12:nonroot`
- **User**: 65532:65532 (non-root)
- **Size**: ~17MB

---

## Development

### Prerequisites
- Go 1.21+
- Docker
- Git

### Project Structure
```
.
├── main.go           # HTTP server implementation
├── main_test.go      # Unit tests
├── go.mod            # Go module definition
├── Dockerfile        # Multi-stage container build
├── .dockerignore     # Docker build exclusions
├── .github/workflows/release.yml  # Release automation
├── k8s/              # Kubernetes manifests
├── scripts/          # Verification and deployment scripts
└── README.md         # This file
```

---

## License

MIT
