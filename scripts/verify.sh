#!/usr/bin/env bash
# Verify a release of verifiable-release-demo before deploying it.
# Usage: ./scripts/verify.sh v0.1.2
set -euo pipefail

VERSION="${1:?usage: verify.sh <version tag, for example v0.1.2>}"
REPO="${GITHUB_REPOSITORY:-KRYSTALM7/verifiable-release-demo}"
IMAGE="ghcr.io/${REPO,,}"
ID="https://github.com/${REPO}/.github/workflows/release.yml@refs/tags/${VERSION}"
ISSUER="https://token.actions.githubusercontent.com"

fail() { echo "FAIL: $*" >&2; exit 1; }

for tool in cosign gh docker sha256sum; do
  command -v "$tool" >/dev/null || fail "$tool is not installed"
done

echo "[1/5] Resolving image digest"
docker pull -q "${IMAGE}:${VERSION#v}" >/dev/null || fail "cannot pull image"
REF=$(docker image inspect --format '{{index .RepoDigests 0}}' "${IMAGE}:${VERSION#v}")
[[ "$REF" == "${IMAGE}@sha256:"* ]] || fail "unexpected digest reference: $REF"
echo "      $REF"

# The workflow signs with Cosign 2.x, which uses the older storage format.
echo "[2/5] Image signature"
cosign verify --new-bundle-format=false \
  --certificate-identity "$ID" --certificate-oidc-issuer "$ISSUER" \
  "$REF" >/dev/null || fail "image signature"

echo "[3/5] SBOM attestation"
cosign verify-attestation --new-bundle-format=false --type spdxjson \
  --certificate-identity "$ID" --certificate-oidc-issuer "$ISSUER" \
  "$REF" >/dev/null || fail "SBOM attestation"

echo "[4/5] Build provenance"
gh attestation verify "oci://${REF}" --repo "$REPO" \
  --cert-identity "$ID" --cert-oidc-issuer "$ISSUER" \
  >/dev/null || fail "build provenance"

echo "[5/5] Zarf package"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
gh release download "$VERSION" --repo "$REPO" --dir "$TMP" \
  --pattern 'zarf-package-*.tar.zst' --pattern 'checksums.txt*' || fail "cannot download release"
cosign verify-blob --bundle "$TMP/checksums.txt.bundle" \
  --certificate-identity "$ID" --certificate-oidc-issuer "$ISSUER" \
  "$TMP/checksums.txt" || fail "checksum signature"
(cd "$TMP" && sha256sum -c checksums.txt) || fail "package hash"

echo "OK: ${VERSION} verified"
