# Secure GitOps demo: Node + DocumentDB on EKS

A sample app and a pipeline with security gates at every stage, built for an AWS test account.

```
commit -> secret scan -> SAST + SCA + IaC scan -> build -> Trivy image scan -> push to ECR
       -> bump staging overlay (Argo CD syncs to EKS) -> DAST (OWASP ZAP)
       -> manual approval -> bump prod overlay (Argo CD syncs) -> Falco runtime monitoring
```

## What's in the repo

| Path | What it is |
|---|---|
| `app/backend` | Express API, talks to DocumentDB over TLS (`/api/items`, `/healthz`, `/readyz`, `/api/version`) |
| `app/frontend` | Static UI served by Express |
| `infra/terraform` | VPC, EKS, DocumentDB, Secrets Manager, ECR, GitHub OIDC role, IRSA roles, SNS topic |
| `gitops/base` + `gitops/overlays/{staging,prod}` | Kustomize manifests Argo CD deploys |
| `gitops/argocd` | Argo CD `Application` objects (one per environment) |
| `gitops/platform` | `ClusterSecretStore` for External Secrets |
| `infra/terraform/domain.tf` | ACM certificate for the staging and prod hostnames, validated via Cloudflare DNS |
| `gitops/platform/external-dns-values.yaml` | ExternalDNS values: creates the Cloudflare record for each ingress hostname |
| `security/falco-values.yaml` | Falco + falcosidekick Helm values (alerts go to SNS) |
| `.github/workflows/ci-cd.yml` | The pipeline |
| `.checkov.yaml` | Checkov config and the list of deliberate skips |
| `scripts/bootstrap.sh` | One-time cluster bootstrap (Helm installs, placeholder rendering) |

## Security gates

| Stage | Tool | Fails the build when |
|---|---|---|
| Secret scan | gitleaks (full history) | any finding |
| SAST | Semgrep (`p/nodejs`, `p/owasp-top-ten`) | any ERROR-severity finding |
| SCA | Trivy `fs` | HIGH/CRITICAL with a fix available |
| IaC | Checkov (Terraform, Kubernetes, Dockerfile) | any failed check not in `.checkov.yaml` |
| Image scan | Trivy image | HIGH/CRITICAL with a fix available (runs before the push to ECR) |
| DAST | OWASP ZAP baseline on staging | FAIL-level alerts or a scan error (warnings are reported only) |
| Approval | GitHub environment `production` | a required reviewer has not approved |
| Runtime | Falco -> falcosidekick -> SNS | alerts only, it does not block |

How the GitOps part works: CI never talks to the cluster. It pushes an image tagged with the git SHA, then commits that tag into `gitops/overlays/<env>/kustomization.yaml`. Argo CD watches the repo and syncs the cluster. Database credentials never touch git: External Secrets reads them from Secrets Manager.

## Prerequisites

AWS CLI with test-account credentials, Terraform >= 1.6, kubectl, Helm, git, and a GitHub repository for this code (private or public).

For the domain: a Cloudflare API token limited to your zone with **Zone -> DNS -> Edit** and **Zone -> Zone -> Read**, exported as `CLOUDFLARE_API_TOKEN`. Terraform uses it to create the certificate validation records, and the bootstrap script gives it to ExternalDNS. By default the hostnames are `staging.devopsninja.space` and `app.devopsninja.space`; change them with the `staging_hostname`, `prod_hostname` and `cloudflare_zone_name` variables.

## Setup

1. **Push the code** to a new GitHub repo (do not push yet if you want to follow the order below exactly; the first push is in step 5).

2. **Create the infrastructure** (about 15-20 minutes, EKS and DocumentDB are slow):

   ```bash
   export CLOUDFLARE_API_TOKEN=<token>
   cd infra/terraform
   terraform init
   terraform apply -var github_repo=<org>/<repo> -var alert_email=you@example.com
   cd ../..
   ```

   Set `-var create_github_oidc_provider=false` if the account already has a GitHub OIDC provider. `cluster_version` defaults to 1.37: confirm it is in standard support with `aws eks describe-cluster-versions --region ap-south-1` and override with `-var cluster_version=...` if not. The apply also waits for the ACM certificate to validate, which takes a few minutes after Terraform writes the Cloudflare records.

3. **Bootstrap the cluster**:

   ```bash
   REPO_URL=https://github.com/Kumar-Gaurav30/terrformwitheks.git GITHUB_TOKEN=<token-if-private> ./scripts/bootstrap.sh
   ```

   It installs the AWS Load Balancer Controller, External Secrets, ExternalDNS, Argo CD and Falco, and replaces the `*_PLACEHOLDER` values in the repo (including the certificate ARN and hostnames). It then pauses and prints the GitHub settings below.

4. **GitHub settings**
   - Variable `AWS_ROLE_ARN`: the `github_ci_role_arn` Terraform output.
   - Environment `production` with yourself as a required reviewer (this is the approval gate).
   - If `main` is a protected branch, allow `github-actions[bot]` to push, because the pipeline commits image tags to it.

5. **Push to `main`** and press Enter in the bootstrap script. The first pipeline run builds and scans both images, pushes them to ECR and bumps the staging overlay.

6. **Set `STAGING_URL`** to `https://staging.devopsninja.space` (or your `staging_hostname`) as a repository variable. The `deploy-staging` job polls `/api/version` on that URL and DAST scans it. ExternalDNS creates the Cloudflare record a minute or two after the staging ALB is provisioned, so the first run may time out waiting: re-run the workflow once the record resolves (`kubectl -n external-dns logs deploy/external-dns` shows what it created).

7. **Try it**: open `https://staging.devopsninja.space` and `https://app.devopsninja.space`, add an item, then change something in `app/` and push to watch it flow through every gate.

## Things to know

- **Staging and prod share one cluster and one DocumentDB cluster** (separate namespaces and databases `appdb_staging` / `appdb_prod`). That is a test-account shortcut. Use separate clusters or accounts for real environments.
- **DNS records are DNS-only (grey cloud) in Cloudflare.** Proxying through Cloudflare would put its bot checks in front of the ZAP scan and hide the ALB. The ALB terminates TLS with the ACM certificate and redirects HTTP to HTTPS.
- **ExternalDNS runs with `policy: upsert-only`**, so it never deletes records. Remove the leftover `staging` and `app` records in Cloudflare yourself after teardown (Terraform removes only the certificate validation records).
- **Terraform state is local** and contains the DocumentDB password. Use an encrypted S3 backend beyond a test.
- **The skips in `.checkov.yaml`** (customer-managed KMS keys, secret rotation, image digests and so on) are deliberate test-account trade-offs, each with a comment.
- **Network policy** in `gitops/base/networkpolicy.yaml` hardcodes the VPC CIDR `10.20.0.0/16` from `main.tf`. Change both together.
- **Pin the GitHub Actions** to commit SHAs before using this in a real repo.
- **Expect noise on real code.** If you adapt this to an existing app, start with the Trivy and Semgrep gates on CRITICAL/ERROR only, then tighten.

## Cost and teardown

Fixed costs while it runs: the EKS control plane, two EC2 nodes, one NAT gateway, one DocumentDB instance and two ALBs. ACM certificates are free. Check current Mumbai prices in the AWS Pricing Calculator, and destroy it when you are done.

Delete the ALBs before Terraform, otherwise VPC deletion hangs on the load balancer ENIs:

```bash
kubectl delete -f gitops/argocd/          # removes both apps and their ingresses/ALBs
helm uninstall falco -n falco
helm uninstall external-dns -n external-dns
cd infra/terraform && terraform destroy -var github_repo=<org>/<repo>
```
