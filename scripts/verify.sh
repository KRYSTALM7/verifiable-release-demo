#!/usr/bin/env bash
#
# verify.sh - Verify signatures and attestations for a verifiable release
#
# Usage: ./scripts/verify.sh <version-tag>
# Example: ./scripts/verify.sh v0.1.0
#

set -euo pipefail

VERSION="${1:-}"
if [ -z "$VERSION" ]; then
  echo "Usage: $0 <version-tag>"
  echo "Example: $0 v0.1.0"
  exit 1
fi

# Configuration
REGISTRY="ghcr.io"
REPO="${GITHUB_REPOSITORY:-example/verifiable-release-demo}"
IMAGE="${REGISTRY}/${REPO,,}"

# GitHub Actions OIDC identity to verify against
# This restricts verification to images built by THIS repository's workflow
IDENTITY="https://github.com/${REPO}/.github/workflows/release.yml@refs/tags/${VERSION}"
ISSUER="https://token.actions.githubusercontent.com"

echo "==================================="
echo "Verifiable Release Verification"
echo "==================================="
echo "Version: $VERSION"
echo "Image: $IMAGE"
echo "Repository: $REPO"
echo "Expected identity: $IDENTITY"
echo ""

# Step 1: Check required tools
echo "[1/6] Checking required tools..."
command -v cosign >/dev/null 2>&1 || { echo "ERROR: cosign not found. Install from https://docs.sigstore.dev/cosign/system_config/installation/"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "ERROR: jq not found. Install jq."; exit 1; }
command -v crane >/dev/null 2>&1 || echo "WARN: crane not found (optional). Install from https://github.com/google/go-containerregistry"
echo "OK Tools available"
echo ""

# Step 2: Get image digest from tag
echo "[2/6] Resolving image digest for tag $VERSION..."
if command -v crane >/dev/null 2>&1; then
  DIGEST=$(crane digest "${IMAGE}:${VERSION#v}")
else
  # Fallback: use docker or podman
  if command -v docker >/dev/null 2>&1; then
    docker pull "${IMAGE}:${VERSION#v}" >/dev/null 2>&1 || { echo "ERROR: Failed to pull image"; exit 1; }
    DIGEST=$(docker inspect --format='{{index .RepoDigests 0}}' "${IMAGE}:${VERSION#v}" | cut -d'@' -f2)
  else
    echo "ERROR: Neither crane nor docker found. Install one to resolve image digest."
    exit 1
  fi
fi

if [ -z "$DIGEST" ]; then
  echo "ERROR: Could not resolve digest for ${IMAGE}:${VERSION#v}"
  exit 1
fi

IMAGE_REF="${IMAGE}@${DIGEST}"
echo "OK Image digest: $DIGEST"
echo "  Full reference: $IMAGE_REF"
echo ""

# Step 3: Verify image signature with Cosign (keyless)
echo "[3/6] Verifying image signature (keyless with OIDC)..."
echo "  Expected identity: $IDENTITY"
echo "  Expected issuer: $ISSUER"

if ! cosign verify \
  --certificate-identity "$IDENTITY" \
  --certificate-oidc-issuer "$ISSUER" \
  "$IMAGE_REF" >/dev/null 2>&1; then
  echo "ERROR: Image signature verification failed"
  exit 1
fi

cosign verify \
  --certificate-identity "$IDENTITY" \
  --certificate-oidc-issuer "$ISSUER" \
  "$IMAGE_REF" | jq -r '.[0] | "OK Signature valid\n  Signed by: " + .optional.Subject'

echo ""

# Step 4: Verify SLSA provenance attestation
echo "[4/6] Verifying SLSA provenance attestation..."
if ! cosign verify-attestation \
  --type slsaprovenance1 \
  --certificate-identity "$IDENTITY" \
  --certificate-oidc-issuer "$ISSUER" \
  "$IMAGE_REF" >/dev/null 2>&1; then
  echo "ERROR: SLSA provenance verification failed"
  exit 1
fi
echo "OK SLSA provenance verified"

# Extract and display provenance details
PROVENANCE=$(cosign verify-attestation \
  --type slsaprovenance1 \
  --certificate-identity "$IDENTITY" \
  --certificate-oidc-issuer "$ISSUER" \
  "$IMAGE_REF" 2>/dev/null | jq -r '.[0].payload' | base64 -d | jq -r '.predicate')

echo "  Build type: $(echo "$PROVENANCE" | jq -r '.buildDefinition.buildType // "unknown"')"
echo "  Builder: $(echo "$PROVENANCE" | jq -r '.runDetails.builder.id // "unknown"')"
echo ""

# Step 5: Verify SBOM attestation (SPDX JSON)
echo "[5/6] Verifying SBOM attestation..."
if ! cosign verify-attestation \
  --type spdxjson \
  --certificate-identity "$IDENTITY" \
  --certificate-oidc-issuer "$ISSUER" \
  "$IMAGE_REF" >/dev/null 2>&1; then
  echo "ERROR: SBOM verification failed"
  exit 1
fi
echo "OK SBOM (SPDX JSON) attestation verified"

# Display SBOM summary
SBOM=$(cosign verify-attestation \
  --type spdxjson \
  --certificate-identity "$IDENTITY" \
  --certificate-oidc-issuer "$ISSUER" \
  "$IMAGE_REF" 2>/dev/null | jq -r '.[0].payload' | base64 -d | jq -r '.predicate')

PACKAGE_COUNT=$(echo "$SBOM" | jq -r '.packages | length')
echo "  SBOM contains $PACKAGE_COUNT packages"
echo ""

# Step 6: Verify Zarf package checksums (if available locally)
echo "[6/6] Verifying Zarf package checksums..."
ZARF_PKG="zarf-package-verifiable-release-demo-amd64-${VERSION}.tar.zst"
if [ -f "$ZARF_PKG" ] && [ -f "checksums.txt" ]; then
  echo "  Verifying package: $ZARF_PKG"
  
  # Verify checksum file signature
  if [ -f "checksums.txt.bundle" ]; then
    echo "  Verifying checksums signature..."
    if ! cosign verify-blob \
      --bundle checksums.txt.bundle \
      --certificate-identity "$IDENTITY" \
      --certificate-oidc-issuer "$ISSUER" \
      checksums.txt >/dev/null 2>&1; then
      echo "  ERROR: Checksums signature verification failed"
      exit 1
    fi
    echo "  OK Checksums signature verified"
  fi
  
  # Verify file checksum
  echo "  Verifying package checksum..."
  if ! grep "$ZARF_PKG" checksums.txt | sha256sum -c - >/dev/null 2>&1; then
    echo "  ERROR: Package checksum mismatch"
    exit 1
  fi
  echo "  OK Package checksum valid"
else
  echo "   Zarf package not found locally (skipping)"
  echo "  Download from: https://github.com/${REPO}/releases/tag/${VERSION}"
fi
echo ""

echo "==================================="
echo "OK ALL VERIFICATIONS PASSED"
echo "==================================="
echo ""
echo "This release is verified as:"
echo "  - Built by: $REPO GitHub Actions workflow"
echo "  - Workflow: .github/workflows/release.yml"
echo "  - Tag: $VERSION"
echo "  - Digest: $DIGEST"
echo ""
echo "You can safely deploy this image."
