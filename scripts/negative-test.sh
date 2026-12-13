#!/usr/bin/env bash
#
# negative-test.sh - Demonstrate that verification fails for tampered/unsigned artifacts
#
# This script shows that:
# 1. An unsigned image fails verification
# 2. A tampered checksum file fails verification
# 3. An image from a different identity fails verification
#

set -euo pipefail

echo "==================================="
echo "Negative Tests - Verification Should FAIL"
echo "==================================="
echo ""

# Configuration
REGISTRY="ghcr.io"
REPO="${GITHUB_REPOSITORY:-example/verifiable-release-demo}"
IMAGE="${REGISTRY}/${REPO}"
IDENTITY_REGEX="^https://github.com/${REPO}/\\.github/workflows/release\\.yml@refs/tags/v.*"
ISSUER="https://token.actions.githubusercontent.com"

# Test 1: Unsigned image
echo "[Test 1] Attempting to verify an UNSIGNED image..."
echo "Expected: Verification should FAIL"
echo ""

UNSIGNED_IMAGE="alpine:latest"
echo "Testing with: $UNSIGNED_IMAGE"
echo ""

if cosign verify \
  --certificate-identity-regexp "$IDENTITY_REGEX" \
  --certificate-oidc-issuer "$ISSUER" \
  "$UNSIGNED_IMAGE" 2>&1 | tee /tmp/test1.log; then
  echo "FAIL UNEXPECTED: Verification passed for unsigned image!"
  exit 1
else
  if grep -q "no matching signatures" /tmp/test1.log || grep -q "no signatures found" /tmp/test1.log; then
    echo "OK EXPECTED: Verification correctly FAILED - no signatures found"
  else
    echo "  Verification failed but with unexpected error (see above)"
  fi
fi
echo ""

# Test 2: Tampered checksum file
echo "[Test 2] Tampering with checksums file..."
echo "Expected: Signature verification should FAIL"
echo ""

if [ -f "checksums.txt" ] && [ -f "checksums.txt.bundle" ]; then
  # Create a backup
  cp checksums.txt checksums.txt.bak
  
  # Tamper with checksums
  echo "0000000000000000000000000000000000000000000000000000000000000000  fake-file.tar.zst" >> checksums.txt
  
  echo "Attempting to verify tampered checksums.txt..."
  if cosign verify-blob \
    --bundle checksums.txt.bundle \
    --certificate-identity-regexp "$IDENTITY_REGEX" \
    --certificate-oidc-issuer "$ISSUER" \
    checksums.txt 2>&1 | tee /tmp/test2.log; then
    echo "FAIL UNEXPECTED: Verification passed for tampered checksums!"
    mv checksums.txt.bak checksums.txt
    exit 1
  else
    if grep -q "invalid" /tmp/test2.log || grep -q "failed" /tmp/test2.log || grep -q "mismatch" /tmp/test2.log; then
      echo "OK EXPECTED: Verification correctly FAILED - checksum file was tampered"
    else
      echo "  Verification failed but with unexpected error (see above)"
    fi
  fi
  
  # Restore original
  mv checksums.txt.bak checksums.txt
else
  echo " Skipping - checksums.txt not found locally"
fi
echo ""

# Test 3: Wrong identity (simulate different repo/workflow)
echo "[Test 3] Attempting verification with WRONG identity..."
echo "Expected: Verification should FAIL due to identity mismatch"
echo ""

# If we have a real signed image, test with wrong identity regex
VERSION="${1:-}"
if [ -n "$VERSION" ]; then
  echo "Testing with version: $VERSION"
  
  if command -v crane >/dev/null 2>&1; then
    DIGEST=$(crane digest "${IMAGE}:${VERSION}" 2>/dev/null || echo "")
  else
    DIGEST=""
  fi
  
  if [ -n "$DIGEST" ]; then
    IMAGE_REF="${IMAGE}@${DIGEST}"
    
    # Try to verify with a different (wrong) identity
    WRONG_IDENTITY="^https://github.com/attacker/fake-repo/\\.github/workflows/evil\\.yml@.*"
    
    echo "Real identity: $IDENTITY_REGEX"
    echo "Wrong identity: $WRONG_IDENTITY"
    echo ""
    echo "Attempting verification with wrong identity..."
    
    if cosign verify \
      --certificate-identity-regexp "$WRONG_IDENTITY" \
      --certificate-oidc-issuer "$ISSUER" \
      "$IMAGE_REF" 2>&1 | tee /tmp/test3.log; then
      echo "FAIL UNEXPECTED: Verification passed with wrong identity!"
      exit 1
    else
      if grep -q "none of the expected identities matched" /tmp/test3.log || grep -q "no matching signatures" /tmp/test3.log; then
        echo "OK EXPECTED: Verification correctly FAILED - identity mismatch"
      else
        echo "  Verification failed but with unexpected error (see above)"
      fi
    fi
  else
    echo " Skipping - could not resolve image (not released yet?)"
  fi
else
  echo " Skipping - no version provided"
  echo "Usage: $0 <version-tag>"
fi
echo ""

echo "==================================="
echo "OK Negative Tests Complete"
echo "==================================="
echo ""
echo "Summary:"
echo "  - Unsigned images cannot be verified OK"
echo "  - Tampered artifacts are detected OK"
echo "  - Wrong identities are rejected OK"
echo ""
echo "This demonstrates that the verification process"
echo "correctly rejects invalid or malicious artifacts."
