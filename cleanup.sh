#!/bin/bash

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_status() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

echo "🗑️  Cleaning up Flask + Nginx + Prometheus project..."

print_warning "This will delete all project-related resources. Continue? (y/N)"
read -r response
if [[ ! "$response" =~ ^([yY][eE][sS]|[yY])$ ]]; then
    print_error "Cleanup cancelled"
    exit 1
fi

# Delete Flask app resources
print_status "Deleting Flask application..."
kubectl delete deployment flask-app --ignore-not-found=true
kubectl delete service flask-app-service --ignore-not-found=true
kubectl delete servicemonitor flask-service-monitor --ignore-not-found=true

# Delete Nginx resources  
print_status "Deleting Nginx load balancer..."
kubectl delete deployment nginx-loadbalancer --ignore-not-found=true
kubectl delete service nginx-loadbalancer-service --ignore-not-found=true
kubectl delete configmap nginx-lb-config --ignore-not-found=true

# Delete Prometheus/Grafana via Helm
print_status "Uninstalling Prometheus stack..."
helm uninstall prometheus -n monitoring --ignore-not-found || true

# Delete monitoring namespace
print_status "Deleting monitoring namespace..."
kubectl delete namespace monitoring --ignore-not-found=true

# Delete any remaining ConfigMaps and Secrets in default namespace
print_status "Cleaning up remaining resources in default namespace..."
kubectl delete configmap -l app=flask-app --ignore-not-found=true
kubectl delete configmap -l app=nginx-lb --ignore-not-found=true

# Delete PVCs that might be left behind
print_status "Deleting persistent volume claims..."
kubectl delete pvc --all -n monitoring --ignore-not-found=true

print_success "✅ Project cleanup completed!"
print_status "Remaining resources:"
kubectl get all
