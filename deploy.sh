#!/bin/bash

set -e  # Exit on any error

echo "🚀 Starting Kubernetes deployment setup..."

# Colors for output (sama seperti sebelumnya)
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

# Function to wait for resources to exist first, then wait for condition
wait_for_pods() {
    local namespace=$1
    local label_selector=$2
    local timeout_seconds=$3
    local optional=${4:-false}  # New parameter for optional pods
    
    print_status "Waiting for pods to be created with label: $label_selector"
    
    # First wait for pods to exist (max 2 minutes)
    local max_wait=120
    local wait_interval=5
    local elapsed=0
    
    while [ $elapsed -lt $max_wait ]; do
        if kubectl get pods -n "$namespace" -l "$label_selector" --no-headers 2>/dev/null | grep -q .; then
            print_success "Pods found with label: $label_selector"
            break
        fi
        print_status "Pods not found yet, waiting... ($elapsed/$max_wait seconds)"
        sleep $wait_interval
        elapsed=$((elapsed + wait_interval))
    done
    
    if [ $elapsed -ge $max_wait ]; then
        if [ "$optional" = "true" ]; then
            print_warning "Optional pods not found: $label_selector (skipping)"
            return 0  # Continue without error
        else
            print_error "Timeout waiting for pods to be created"
            return 1
        fi
    fi
    
    # Then wait for pods to be ready
    print_status "Now waiting for pods to be ready..."
    kubectl wait --namespace "$namespace" \
        --for=condition=ready pod \
        -l "$label_selector" \
        --timeout="${timeout_seconds}s"
}

# Check prerequisites (kubectl, cluster access)
if ! command -v kubectl &> /dev/null; then
    print_error "kubectl is not installed. Please install kubectl first."
    exit 1
fi

if ! kubectl cluster-info &> /dev/null; then
    print_error "Cannot access Kubernetes cluster. Please check your kubeconfig."
    exit 1
fi

print_success "Kubernetes cluster is accessible"

# Install Helm
print_status "Installing Helm..."
if ! command -v helm &> /dev/null; then
    curl -fsSL -o get_helm.sh https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3
    chmod 700 get_helm.sh
    ./get_helm.sh
    rm get_helm.sh
    print_success "Helm installed successfully"
else
    print_success "Helm already installed"
fi

# Add Prometheus Helm repository
print_status "Adding Prometheus Helm repository..."
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update
print_success "Helm repository added"

# Create monitoring namespace
print_status "Creating monitoring namespace..."
kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -
print_success "Monitoring namespace ready"

# Install Prometheus Operator
print_status "Installing Prometheus Operator..."
if helm list -n monitoring | grep -q prometheus; then
    print_warning "Prometheus already installed, upgrading..."
    helm upgrade prometheus prometheus-community/kube-prometheus-stack -f ./k8s/monitoring/value.yml -n monitoring
else
    helm install prometheus prometheus-community/kube-prometheus-stack -f ./k8s/monitoring/value.yml -n monitoring
fi

# Wait for Prometheus components (skipping Alertmanager if not found)
print_status "Waiting for Prometheus components to be ready..."

# Wait for Prometheus server pods (using release=prometheus label)
wait_for_pods "monitoring" "release=prometheus" 180

# Wait for Grafana pods  
wait_for_pods "monitoring" "app.kubernetes.io/name=grafana,app.kubernetes.io/instance=prometheus" 180

# Wait for Alertmanager (OPTIONAL - won't fail if not found)
print_warning "Checking for Alertmanager pods (optional component)..."
wait_for_pods "monitoring" "app.kubernetes.io/name=alertmanager,app.kubernetes.io/instance=prometheus" 60 true

print_success "Prometheus stack deployed successfully"

# Deploy Flask application
print_status "Deploying Flask application..."
kubectl apply -f k8s/app/app-deploy.yaml
kubectl apply -f k8s/app/app-service.yaml

# Wait for Flask pods
wait_for_pods "default" "app=flask-app" 120
print_success "Flask application deployed"

# Deploy ServiceMonitor
print_status "Deploying ServiceMonitor for monitoring..."
kubectl apply -f k8s/monitoring/prometheus.yaml
print_success "ServiceMonitor deployed"

# Deploy Nginx Load Balancer
print_status "Deploying Nginx Load Balancer..."
kubectl apply -f k8s/nginx/configmap.yaml
kubectl apply -f k8s/nginx/deployment.yaml
kubectl apply -f k8s/nginx/services.yaml

# Wait for Nginx pods
wait_for_pods "default" "app=nginx-lb" 120
print_success "Nginx Load Balancer deployed"

# Display deployment status
print_status "Checking deployment status..."
echo ""
echo "📊 DEPLOYMENT STATUS:"
echo "===================="

echo ""
echo "🔸 Flask Application Pods:"
kubectl get pods -l app=flask-app -o wide

echo ""
echo "🔸 Nginx Load Balancer Pods:"
kubectl get pods -l app=nginx-lb -o wide

echo ""
echo "🔸 Prometheus Monitoring Pods:"
kubectl get pods -n monitoring -l release=prometheus -o wide

echo ""
echo "🔸 All Monitoring Pods:"
kubectl get pods -n monitoring

echo ""
echo "🔸 Services:"
kubectl get services

echo ""
echo "🔸 ServiceMonitor:"
kubectl get servicemonitor

# Check if Alertmanager actually exists
ALERTMANAGER_PODS=$(kubectl get pods -n monitoring -l app.kubernetes.io/name=alertmanager --no-headers 2>/dev/null | wc -l)
if [ "$ALERTMANAGER_PODS" -eq 0 ]; then
    print_warning "⚠️  Alertmanager pods not found - this is OK for basic monitoring"
    print_warning "    Your Flask app monitoring will still work via Prometheus + Grafana"
else
    print_success "✅ Alertmanager pods found: $ALERTMANAGER_PODS"
fi

echo ""
echo "🎉 DEPLOYMENT COMPLETED SUCCESSFULLY!"
echo "====================================="

# Get actual Grafana password
echo ""
echo "📋 ACCESS INSTRUCTIONS:"
echo "======================"

print_status "Getting Grafana admin password..."
GRAFANA_PASSWORD=$(kubectl get secret -n monitoring prometheus-grafana -o jsonpath="{.data.admin-password}" | base64 -d)

echo ""
echo "🔸 Test Flask App directly:"
echo "   kubectl port-forward svc/flask-app-service 8080:80"
echo "   curl http://localhost:8080/health"
echo "   curl http://localhost:8080/metrics"

echo ""
echo "🔸 Test Nginx Load Balancer:"
echo "   kubectl port-forward svc/nginx-loadbalancer-service 8090:80"
echo "   curl http://localhost:8090"

echo ""
echo "🔸 Access Prometheus UI:"
echo "   kubectl port-forward svc/prometheus-kube-prometheus-prometheus -n monitoring 9090:9090"
echo "   Open: http://localhost:9090"

echo ""
echo "🔸 Access Grafana UI:"
echo "   kubectl port-forward svc/prometheus-grafana -n monitoring 3000:80"
echo "   Open: http://localhost:3000"
echo "   Username: admin"
echo "   Password: $GRAFANA_PASSWORD"

print_success "Setup completed! Flask monitoring works even without Alertmanager."
