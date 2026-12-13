#!/usr/bin/env bash
#
# offline-deploy.sh - Deploy to airgapped cluster with verification
#
# This script verifies and deploys in an offline/airgapped environment.
# Assumes you've already run offline-setup.sh and transferred the bundle.
#
# Usage: Run from within the offline bundle directory
#

set -euo pipefail

echo "==================================="
echo "Offline Deployment - Airgapped Mode"
echo "==================================="
echo ""

# Check we're in a bundle directory
if [ ! -f "MANIFEST.txt" ]; then
  echo "ERROR: MANIFEST.txt not found"
  echo "Are you running this from the offline bundle directory?"
  echo "Expected structure:"
  echo "  - MANIFEST.txt"
  echo "  - zarf-package-*.tar.zst"
  echo "  - checksums.txt"
  echo "  - cosign, zarf, etc."
  exit 1
fi

echo "Bundle manifest:"
cat MANIFEST.txt
echo ""

# Extract version from manifest
VERSION=$(grep "Offline Bundle" MANIFEST.txt | awk '{print $NF}')
REPO=$(grep "^Repository:" MANIFEST.txt | awk '{print $NF}')
ZARF_PKG=$(ls zarf-package-*.tar.zst 2>/dev/null | head -1)

if [ -z "$ZARF_PKG" ]; then
  echo "ERROR: No Zarf package found"
  exit 1
fi

echo "Version: $VERSION"
echo "Package: $ZARF_PKG"
echo ""

# Step 1: Verify checksums signature (offline)
echo "[1/4] Verifying package checksums..."
if [ ! -f "checksums.txt.bundle" ]; then
  echo "ERROR: checksums.txt.bundle not found"
  exit 1
fi

# Note: Offline verification requires the trusted_root.json
export SIGSTORE_ROOT_FILE="./trusted_root.json"

IDENTITY_REGEX="^https://github.com/${REPO}/\\.github/workflows/release\\.yml@refs/tags/v.*"
ISSUER="https://token.actions.githubusercontent.com"

echo "  Verifying checksums signature (using local trusted root)..."
./cosign verify-blob \
  --bundle checksums.txt.bundle \
  --certificate-identity-regexp "$IDENTITY_REGEX" \
  --certificate-oidc-issuer "$ISSUER" \
  checksums.txt > /dev/null 2>&1 && echo "  OK Checksums signature verified" || { echo "  ERROR: Signature verification failed"; exit 1; }

echo "  Verifying package checksum..."
grep "$ZARF_PKG" checksums.txt | sha256sum -c - && echo "  OK Package checksum valid" || { echo "  ERROR: Checksum mismatch"; exit 1; }
echo ""

# Step 2: Check for existing kind cluster or create one
echo "[2/4] Setting up Kubernetes cluster..."
if command -v kind >/dev/null 2>&1; then
  if ! kind get clusters 2>/dev/null | grep -q "^airgap-test$"; then
    echo "  Creating kind cluster 'airgap-test'..."
    cat > kind-config.yaml << EOF
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
name: airgap-test
nodes:
  - role: control-plane
  - role: worker
EOF
    kind create cluster --config kind-config.yaml
    echo "  OK Kind cluster created"
  else
    echo "  OK Using existing kind cluster 'airgap-test'"
  fi
  
  # Set kubectl context
  kubectl config use-context kind-airgap-test
else
  echo "    Kind not found - using current kubectl context"
  CURRENT_CTX=$(kubectl config current-context)
  echo "  Current context: $CURRENT_CTX"
  read -p "  Continue with this cluster? (yes/no) " -r
  if [[ ! $REPLY =~ ^[Yy]es$ ]]; then
    echo "  Deployment cancelled"
    exit 1
  fi
fi
echo ""

# Step 3: Initialize Zarf (if not already done)
echo "[3/4] Initializing Zarf..."
if kubectl get namespace zarf 2>/dev/null; then
  echo "  OK Zarf already initialized"
else
  INIT_PKG=$(ls zarf-init-*.tar.zst 2>/dev/null | head -1)
  if [ -z "$INIT_PKG" ]; then
    echo "  ERROR: Zarf init package not found"
    echo "  Run: ./zarf tools download-init"
    exit 1
  fi
  
  echo "  Initializing with: $INIT_PKG"
  ./zarf init --components=git-server --confirm --package="$INIT_PKG"
  echo "  OK Zarf initialized"
fi
echo ""

# Step 4: Deploy the application
echo "[4/4] Deploying application..."
echo "  Deploying: $ZARF_PKG"
./zarf package deploy "$ZARF_PKG" --confirm

echo ""
echo "  Waiting for deployment to be ready..."
kubectl wait --for=condition=available --timeout=120s \
  deployment/verifiable-demo -n verifiable-demo || echo "    Deployment not ready within timeout"

echo ""
echo "  Deployment status:"
kubectl get pods -n verifiable-demo
echo ""

# Get the deployed image
DEPLOYED_IMAGE=$(kubectl get deployment verifiable-demo -n verifiable-demo -o jsonpath='{.spec.template.spec.containers[0].image}')
echo "  Deployed image: $DEPLOYED_IMAGE"
echo ""

echo "==================================="
echo "OK Offline Deployment Complete"
echo "==================================="
echo ""
echo "Application deployed to namespace: verifiable-demo"
echo ""
echo "Test the application:"
echo "  kubectl port-forward -n verifiable-demo svc/verifiable-demo 8080:80"
echo "  curl http://localhost:8080/healthz"
echo "  curl http://localhost:8080/version"
echo ""
echo "View logs:"
echo "  kubectl logs -n verifiable-demo -l app=verifiable-demo"
echo ""
echo "Clean up:"
echo "  kubectl delete namespace verifiable-demo"
echo "  kind delete cluster --name airgap-test  # if using kind"
