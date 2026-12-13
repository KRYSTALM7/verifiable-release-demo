#!/usr/bin/env bash
#
# offline-setup.sh - Download everything needed for offline verification and deployment
#
# This script downloads all artifacts while online, so they can be verified
# and deployed later in an airgapped environment.
#
# Usage: ./scripts/offline-setup.sh <version-tag> <output-dir>
# Example: ./scripts/offline-setup.sh v0.1.0 ./offline-bundle
#

set -euo pipefail

VERSION="${1:-}"
OUTPUT_DIR="${2:-./offline-bundle}"

if [ -z "$VERSION" ]; then
  echo "Usage: $0 <version-tag> [output-dir]"
  echo "Example: $0 v0.1.0 ./offline-bundle"
  exit 1
fi

REPO="${GITHUB_REPOSITORY:-example/verifiable-release-demo}"
REGISTRY="ghcr.io"
IMAGE="${REGISTRY}/${REPO}"

echo "==================================="
echo "Offline Setup - Download Bundle"
echo "==================================="
echo "Version: $VERSION"
echo "Repository: $REPO"
echo "Output: $OUTPUT_DIR"
echo ""

# Create output directory
mkdir -p "$OUTPUT_DIR"
cd "$OUTPUT_DIR"

# Step 1: Download GitHub Release assets
echo "[1/5] Downloading GitHub Release assets..."
gh release download "$VERSION" \
  --repo "$REPO" \
  --pattern "zarf-package-*.tar.zst" \
  --pattern "checksums.txt*" \
  --pattern "sbom-spdx.json"
echo "OK Release assets downloaded"
echo ""

# Step 2: Download container image (optional - Zarf package includes it)
echo "[2/5] Pulling container image..."
if command -v crane >/dev/null 2>&1; then
  DIGEST=$(crane digest "${IMAGE}:${VERSION}")
  IMAGE_REF="${IMAGE}@${DIGEST}"
  echo "  Saving image: $IMAGE_REF"
  crane pull "$IMAGE_REF" image.tar
  echo "OK Image saved to image.tar"
else
  echo "  Crane not found, using docker..."
  docker pull "${IMAGE}:${VERSION}"
  docker save "${IMAGE}:${VERSION}" -o image.tar
  echo "OK Image saved to image.tar"
fi
echo ""

# Step 3: Download Sigstore trusted root
echo "[3/5] Downloading Sigstore trusted root..."
curl -sL https://tuf-repo-cdn.sigstore.dev/5.root.json -o trusted_root.json
echo "OK Trusted root downloaded"
echo ""

# Step 4: Download verification tools (if needed)
echo "[4/5] Downloading verification tools..."

# Download cosign
COSIGN_VERSION="v2.4.1"
OS=$(uname -s | tr '[:upper:]' '[:lower:]')
ARCH=$(uname -m)
if [ "$ARCH" = "x86_64" ]; then
  ARCH="amd64"
elif [ "$ARCH" = "aarch64" ]; then
  ARCH="arm64"
fi

echo "  Downloading cosign ${COSIGN_VERSION} for ${OS}/${ARCH}..."
curl -sL "https://github.com/sigstore/cosign/releases/download/${COSIGN_VERSION}/cosign-${OS}-${ARCH}" -o cosign
chmod +x cosign
echo "OK Cosign downloaded"

# Download syft
SYFT_VERSION="v1.17.0"
echo "  Downloading syft ${SYFT_VERSION} for ${OS}/${ARCH}..."
curl -sL "https://github.com/anchore/syft/releases/download/${SYFT_VERSION}/syft_${SYFT_VERSION#v}_${OS}_${ARCH}.tar.gz" -o syft.tar.gz
tar -xzf syft.tar.gz syft
rm syft.tar.gz
chmod +x syft
echo "OK Syft downloaded"

# Download zarf
ZARF_VERSION="v0.42.1"
echo "  Downloading zarf ${ZARF_VERSION} for ${OS}/${ARCH}..."
ZARF_OS=$(echo $OS | sed 's/linux/Linux/;s/darwin/Darwin/')
ZARF_ARCH=$(echo $ARCH | sed 's/amd64/amd64/;s/arm64/arm64/')
curl -sL "https://github.com/zarf-dev/zarf/releases/download/${ZARF_VERSION}/zarf_${ZARF_VERSION#v}_${ZARF_OS}_${ZARF_ARCH}" -o zarf
chmod +x zarf
echo "OK Zarf downloaded"

echo ""

# Step 5: Download Zarf init package
echo "[5/5] Downloading Zarf init package..."
./zarf tools download-init
echo "OK Zarf init package downloaded"
echo ""

# Create verification manifest
cat > MANIFEST.txt << EOF
Offline Bundle - $VERSION
Generated: $(date -u +"%Y-%m-%d %H:%M:%S UTC")
Repository: $REPO
Image: $IMAGE_REF

Contents:
  - zarf-package-*.tar.zst    : Application package
  - checksums.txt             : Package checksums
  - checksums.txt.bundle      : Signed checksum file
  - sbom-spdx.json            : Software Bill of Materials
  - image.tar                 : Container image (optional)
  - trusted_root.json         : Sigstore trusted root
  - cosign                    : Verification tool
  - syft                      : SBOM tool
  - zarf                      : Deployment tool
  - zarf-init-*.tar.zst       : Zarf initialization package

Verification:
  Run: ../verify.sh $VERSION

Deployment:
  1. Initialize cluster: ./zarf init --confirm
  2. Deploy app: ./zarf package deploy zarf-package-*.tar.zst --confirm
EOF

echo "==================================="
echo "OK Offline Bundle Complete"
echo "==================================="
echo ""
echo "Bundle location: $OUTPUT_DIR"
echo "Total size: $(du -sh . | cut -f1)"
echo ""
echo "Transfer this directory to your airgapped environment."
echo "Then run verification and deployment from there."
echo ""
echo "Manifest saved to: MANIFEST.txt"
