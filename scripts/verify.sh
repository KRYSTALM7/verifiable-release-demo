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
IMAGE="${REGISTRY}/${REPO}"

# GitHub Actions OIDC identity to verify against
# This restricts verification to images built by THIS repository's workflow
IDENTITY_REGEX="^https://github.com/${REPO}/\\.github/workflows/release\\.yml@refs/tags/v.*"
ISSUER="https://token.actions.githubusercontent.com"

echo "==================================="
echo "Verifiable Release Verification"
echo "==================================="
echo "Version: $VERSION"
echo "Image: $IMAGE"
echo "Repository: $REPO"
echo ""

# Step 1: Check required tools
echo "[1/6] Checking required tools..."
command -v cosign >/dev/null 2>&1 || { echo "ERROR: cosign not found. Install from https://docs.sigstore.dev/cosign/system_config/installation/"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "ERROR: jq not found. Install jq."; exit 1; }
command -v crane >/dev/null 2>&1 || echo "WARN: crane not found (optional). Install from https://github.com/google/go-containerregistry"
echo "✓ Tools available"
echo ""

# Step 2: Get image digest from tag
echo "[2/6] Resolving image digest for tag $VERSION..."
if command -v crane >/dev/null 2>&1; then
  DIGEST=$(crane digest "${IMAGE}:${VERSION}")
else
  # Fallback: use docker or podman
  if command -v docker >/dev/null 2>&1; then
    DIGEST=$(docker inspect --format='{{.RepoDigests}}' "${IMAGE}:${VERSION}" 2>/dev/null | grep -oP 'sha256:[a-f0-9]{64}' | head -1 || echo "")
    if [ -z "$DIGEST" ]; then
      docker pull "${IMAGE}:${VERSION}" >/dev/null 2>&1 || true
      DIGEST=$(docker inspect --format='{{index .RepoDigests 0}}' "${IMAGE}:${VERSION}" | cut -d'@' -f2)
    fi
  else
    echo "ERROR: Neither crane nor docker found. Install one to resolve image digest."
    exit 1
  fi
fi

if [ -z "$DIGEST" ]; then
  echo "ERROR: Could not resolve digest for ${IMAGE}:${VERSION}"
  exit 1
fi

IMAGE_REF="${IMAGE}@${DIGEST}"
echo "✓ Image digest: $DIGEST"
echo "  Full reference: $IMAGE_REF"
echo ""

# Step 3: Verify image signature with Cosign (keyless)
echo "[3/6] Verifying image signature (keyless with OIDC)..."
echo "  Expected identity: $IDENTITY_REGEX"
echo "  Expected issuer: $ISSUER"

cosign verify \
  --certificate-identity-regexp "$IDENTITY_REGEX" \
  --certificate-oidc-issuer "$ISSUER" \
  "$IMAGE_REF" | jq -r '.[0] | "✓ Signature valid\n  Signed by: " + .optional.Subject + "\n  Certificate: " + (.optional.Issuer // "N/A")'

echo ""

# Step 4: Verify SLSA provenance attestation
echo "[4/6] Verifying SLSA provenance attestation..."
cosign verify-attestation \
  --type slsaprovenance \
  --certificate-identity-regexp "$IDENTITY_REGEX" \
  --certificate-oidc-issuer "$ISSUER" \
  "$IMAGE_REF" > /dev/null 2>&1 && echo "✓ SLSA provenance verified" || { echo "ERROR: SLSA provenance verification failed"; exit 1; }

# Extract and display provenance details
PROVENANCE=$(cosign verify-attestation \
  --type slsaprovenance \
  --certificate-identity-regexp "$IDENTITY_REGEX" \
  --certificate-oidc-issuer "$ISSUER" \
  "$IMAGE_REF" 2>/dev/null | jq -r '.[0].payload' | base64 -d | jq -r '.predicate')

echo "  Build type: $(echo "$PROVENANCE" | jq -r '.buildType // "unknown"')"
echo "  Builder: $(echo "$PROVENANCE" | jq -r '.builder.id // "unknown"')"
echo ""

# Step 5: Verify SBOM attestation (SPDX)
echo "[5/6] Verifying SBOM attestation..."
cosign verify-attestation \
  --type spdx \
  --certificate-identity-regexp "$IDENTITY_REGEX" \
  --certificate-oidc-issuer "$ISSUER" \
  "$IMAGE_REF" > /dev/null 2>&1 && echo "✓ SBOM (SPDX) attestation verified" || { echo "ERROR: SBOM verification failed"; exit 1; }

# Display SBOM summary
SBOM=$(cosign verify-attestation \
  --type spdx \
  --certificate-identity-regexp "$IDENTITY_REGEX" \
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
    cosign verify-blob \
      --bundle checksums.txt.bundle \
      --certificate-identity-regexp "$IDENTITY_REGEX" \
      --certificate-oidc-issuer "$ISSUER" \
      checksums.txt > /dev/null 2>&1 && echo "  ✓ Checksums signature verified" || { echo "  ERROR: Checksums signature verification failed"; exit 1; }
  fi
  
  # Verify file checksum
  echo "  Verifying package checksum..."
  grep "$ZARF_PKG" checksums.txt | sha256sum -c - && echo "  ✓ Package checksum valid" || { echo "  ERROR: Package checksum mismatch"; exit 1; }
else
  echo "  ⊘ Zarf package not found locally (skipping)"
  echo "  Download from: https://github.com/${REPO}/releases/tag/${VERSION}"
fi
echo ""

echo "==================================="
echo "✅ ALL VERIFICATIONS PASSED"
echo "==================================="
echo ""
echo "This release is verified as:"
echo "  - Built by: $REPO GitHub Actions workflow"
echo "  - Workflow: .github/workflows/release.yml"
echo "  - Tag: $VERSION"
echo "  - Digest: $DIGEST"
echo ""
echo "You can safely deploy this image."
