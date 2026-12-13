# verifiable-release-demo

A small proof of concept for publishing a software release that a consumer can check before deploying it. The application is a minimal Go HTTP server; the focus is the release process around it.

## Status

| Part | State |
|---|---|
| Go service, unit tests and container | Tested locally |
| Release workflow (build, SBOM, signing, attestations, Zarf package) | Passing for v0.1.2 |
| Consumer verification (`scripts/verify.sh`) | Passing for v0.1.2 with Cosign 3.1.6 |
| Modified package and wrong identity are rejected | Tested manually |
| Offline deployment | Written|

## What a release contains

Pushing a `v*` tag runs `.github/workflows/release.yml`, which:

1. Builds the image and pushes it to `ghcr.io/krystalm7/verifiable-release-demo`
2. Generates an SPDX SBOM with Syft
3. Signs the image with Cosign (keyless, GitHub OIDC)
4. Attests the SBOM with Cosign and build provenance with GitHub attestations
5. Builds a Zarf package that references the image by digest
6. Signs the package checksum and publishes a GitHub Release

| Release asset | Purpose |
|---|---|
| `zarf-package-*.tar.zst` | Image and Kubernetes manifests |
| `checksums.txt` | SHA-256 of the package |
| `checksums.txt.bundle` | Signature over `checksums.txt` |
| `sbom-spdx.json` | Readable copy of the SBOM |

## Application

| Endpoint | Purpose |
|---|---|
| `/healthz` | Health check |
| `/version` | Build version |

```bash
go test -v ./...
docker build -t verifiable-release-demo .
```

## Verifying a release

With Docker running, one script runs every check below:

```bash
./scripts/verify.sh v0.1.2
```

The manual steps require Cosign and the GitHub CLI. Download the release assets into one folder, and copy the image digest from the release notes. The commands below use Bash.

```bash
VERSION=v0.1.2
IMAGE=ghcr.io/krystalm7/verifiable-release-demo@sha256:<digest>
ID=https://github.com/KRYSTALM7/verifiable-release-demo/.github/workflows/release.yml@refs/tags/$VERSION
ISSUER=https://token.actions.githubusercontent.com
```

Image signature:

```bash
cosign verify --new-bundle-format=false --certificate-identity "$ID" --certificate-oidc-issuer "$ISSUER" "$IMAGE"
```

SBOM attestation:

```bash
cosign verify-attestation --new-bundle-format=false --type spdxjson \
  --certificate-identity "$ID" --certificate-oidc-issuer "$ISSUER" "$IMAGE"
```

Build provenance:

```bash
gh attestation verify "oci://$IMAGE" --repo KRYSTALM7/verifiable-release-demo
```

Zarf package:

```bash
cosign verify-blob --bundle checksums.txt.bundle \
  --certificate-identity "$ID" --certificate-oidc-issuer "$ISSUER" checksums.txt
sha256sum -c checksums.txt
```

Stop if any command fails.

## Deploying

Requires a Kubernetes cluster that has been initialised with `zarf init`.

```bash
zarf package deploy zarf-package-verifiable-release-demo-*.tar.zst --confirm
```

## Known limitations

- The workflow signs with Cosign 2.4.1, so newer clients need `--new-bundle-format=false`, which is deprecated. The workflow should move to Cosign 3.