#!/usr/bin/env bash
# One-time cluster bootstrap. Run AFTER `terraform apply` in infra/terraform.
#
# Needs: aws, terraform, kubectl, helm, git, and AWS credentials for the test account.
# Usage: REPO_URL=https://github.com/<org>/<repo>.git CLOUDFLARE_API_TOKEN=<token> ./scripts/bootstrap.sh
#        (set GITHUB_TOKEN as well if the repository is private)
set -euo pipefail
cd "$(dirname "$0")/.."

: "${REPO_URL:?Set REPO_URL, e.g. https://github.com/<org>/<repo>.git}"
: "${CLOUDFLARE_API_TOKEN:?Set CLOUDFLARE_API_TOKEN (Zone:DNS:Edit + Zone:Read on the zone) for ExternalDNS}"

tf_out() { terraform -chdir=infra/terraform output -raw "$1"; }

REGION=$(tf_out region)
CLUSTER=$(tf_out cluster_name)
VPC_ID=$(tf_out vpc_id)
REGISTRY=$(tf_out ecr_registry)
ESO_ROLE=$(tf_out external_secrets_role_arn)
LBC_ROLE=$(tf_out lb_controller_role_arn)
FALCO_ROLE=$(tf_out falcosidekick_role_arn)
SNS_ARN=$(tf_out falco_sns_topic_arn)
CI_ROLE=$(tf_out github_ci_role_arn)
CERT_ARN=$(tf_out acm_certificate_arn)
STAGING_HOST=$(tf_out staging_hostname)
PROD_HOST=$(tf_out prod_hostname)
ZONE=$(tf_out cloudflare_zone_name)

echo ">> Connecting kubectl to $CLUSTER"
aws eks update-kubeconfig --region "$REGION" --name "$CLUSTER"

echo ">> Rendering placeholders in the repo"
sed -i.bak "s|ECR_REGISTRY_PLACEHOLDER|$REGISTRY|g" gitops/overlays/*/kustomization.yaml
sed -i.bak "s|REPO_URL_PLACEHOLDER|$REPO_URL|g" gitops/argocd/*.yaml
sed -i.bak "s|ACM_CERT_ARN_PLACEHOLDER|$CERT_ARN|g" gitops/base/ingress.yaml
sed -i.bak "s|STAGING_HOST_PLACEHOLDER|$STAGING_HOST|g" gitops/overlays/staging/kustomization.yaml
sed -i.bak "s|PROD_HOST_PLACEHOLDER|$PROD_HOST|g" gitops/overlays/prod/kustomization.yaml
sed -i.bak "s|ZONE_PLACEHOLDER|$ZONE|g" gitops/platform/external-dns-values.yaml
sed -i.bak "s|REGION_PLACEHOLDER|$REGION|g" gitops/platform/cluster-secret-store.yaml security/falco-values.yaml
sed -i.bak "s|FALCO_ROLE_ARN_PLACEHOLDER|$FALCO_ROLE|g; s|SNS_TOPIC_ARN_PLACEHOLDER|$SNS_ARN|g" security/falco-values.yaml
find gitops security -name '*.bak' -delete

echo ">> Installing platform components with Helm"
helm repo add eks https://aws.github.io/eks-charts >/dev/null
helm repo add external-secrets https://charts.external-secrets.io >/dev/null
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null
helm repo add falcosecurity https://falcosecurity.github.io/charts >/dev/null
helm repo add external-dns https://kubernetes-sigs.github.io/external-dns/ >/dev/null
helm repo update >/dev/null

helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  --namespace kube-system \
  --set clusterName="$CLUSTER" \
  --set region="$REGION" \
  --set vpcId="$VPC_ID" \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set "serviceAccount.annotations.eks\.amazonaws\.com/role-arn=$LBC_ROLE" \
  --wait

helm upgrade --install external-secrets external-secrets/external-secrets \
  --namespace external-secrets --create-namespace \
  --set installCRDs=true \
  --set serviceAccount.name=external-secrets \
  --set "serviceAccount.annotations.eks\.amazonaws\.com/role-arn=$ESO_ROLE" \
  --wait

echo ">> Installing ExternalDNS (Cloudflare)"
kubectl create namespace external-dns --dry-run=client -o yaml | kubectl apply -f -
kubectl -n external-dns create secret generic cloudflare-api-token \
  --from-literal=api-token="$CLOUDFLARE_API_TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f -
helm upgrade --install external-dns external-dns/external-dns \
  --namespace external-dns \
  -f gitops/platform/external-dns-values.yaml \
  --wait

helm upgrade --install argocd argo/argo-cd \
  --namespace argocd --create-namespace \
  --wait

helm upgrade --install falco falcosecurity/falco \
  --namespace falco --create-namespace \
  -f security/falco-values.yaml

echo ">> Applying the ClusterSecretStore (retrying until the webhook is ready)"
kubectl wait --for=condition=established --timeout=120s crd/clustersecretstores.external-secrets.io
for i in $(seq 1 12); do
  kubectl apply -f gitops/platform/cluster-secret-store.yaml && break
  sleep 10
done

if [ -n "${GITHUB_TOKEN:-}" ]; then
  echo ">> Registering the private repo with Argo CD"
  kubectl -n argocd create secret generic repo-demo \
    --from-literal=type=git \
    --from-literal=url="$REPO_URL" \
    --from-literal=username=git \
    --from-literal=password="$GITHUB_TOKEN" \
    --dry-run=client -o yaml | kubectl apply -f -
  kubectl -n argocd label secret repo-demo argocd.argoproj.io/secret-type=repository --overwrite
fi

cat <<EOF

The repo files now contain your account's values. Before continuing:

  1. In GitHub (Settings -> Secrets and variables -> Actions -> Variables) add:
       AWS_ROLE_ARN = $CI_ROLE
       STAGING_URL  = https://$STAGING_HOST
  2. In GitHub (Settings -> Environments) create "production" and add yourself
     as a required reviewer. This is the approval gate.
  3. Commit and push the rendered files to main:
       git add -A && git commit -m "chore: render environment values" && git push origin main
     The pipeline runs, pushes images to ECR and bumps the staging overlay.

Press Enter once the push is done and I'll create the Argo CD applications.
EOF
read -r

kubectl apply -f gitops/argocd/

cat <<EOF

Done. Next:
  4. ExternalDNS creates the DNS records a minute or two after each ALB is provisioned:
       https://$STAGING_HOST   (staging)
       https://$PROD_HOST   (prod, after the first approval)
     Check with: kubectl -n external-dns logs deploy/external-dns
     Then re-run the workflow if the staging wait job timed out.
  5. Argo CD UI:
       kubectl -n argocd port-forward svc/argocd-server 8080:443
       kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
EOF
