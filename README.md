# dot-zero-infra

Infrastructure for the DotZero AlphaZero-style Dots-and-Boxes training pipeline.
Manages local development (Docker Compose) and GCP production (Terraform + Helm).

## Architecture

```
┌────────────────────────────────────────────────────────────┐
│                        GKE cluster                         │
│                                                            │
│  ┌──────────────┐   games    ┌─────────────────────────┐   │
│  │   selfplay   │ ─────────► │        Bigtable         │   │
│  │  (CPU pool)  │            │  (game_queue / metrics) │   │
│  │  2–32 pods   │ ◄────────  └────────────┬────────────┘   │
│  │   HPA + PDB  │  weights                │                │
│  └──────────────┘                         │ positions      │
│                                           ▼                │
│  ┌──────────────┐  checkpoint  ┌──────────────────────┐    │
│  │    train     │ ────────────►│         GCS          │    │
│  │  (CPU pool)  │              │  models/ checkpoints/│    │
│  │   1 pod      │ ◄──────────  │  eval-requests/      │    │
│  └──────────────┘  best model  │  logs/               │    │
│                                └──────────────────────┘    │
│  ┌──────────────┐                          ▲               │
│  │     eval     │  eval request ───────────┘               │
│  │  (CPU pool)  │                                          │
│  │  1–8 pods    │                                          │
│  │    HPA       │                                          │
│  └──────────────┘                                          │
│                                                            │
│  ┌──────────────┐                                          │
│  │ tensorboard  │ ◄── gs://bucket/logs/run_id              │
│  │  (ClusterIP) │                                          │
│  └──────────────┘                                          │
└────────────────────────────────────────────────────────────┘
```

The loop: selfplay workers generate games → trainer consumes from Bigtable, trains, publishes weights to GCS → selfplay workers hot-swap weights → trainer writes eval requests → eval workers score each checkpoint.

## Repository structure

```
helm/dot-zero/
  Chart.yaml
  values.yaml               Shared defaults (all runs)
  values-prototype.yaml     Smoke-test overrides (~15 min, < $1)
  values-run.yaml           12-hour production overrides (~$12 on spot)
  templates/
    namespace.yaml          dot-zero namespace
    configmap.yaml          Shared env vars (board size, net arch, GCS, Bigtable)
    serviceaccount.yaml     KSA with Workload Identity annotation
    selfplay-deployment.yaml + HPA
    selfplay-pdb.yaml       PodDisruptionBudget — keeps ≥ 2 workers alive
    train-deployment.yaml   CPU deployment (runs on shared CPU pool)
    eval-deployment.yaml    + HPA
    tensorboard.yaml        Deployment + ClusterIP Service

local/
  docker-compose.yaml       Full pipeline locally using LOCAL_DEV mode

terraform/
  main.tf                   GCS bucket, Bigtable tables, Artifact Registry
  gke.tf                    GKE cluster, CPU node pool (trainer runs on CPU)
  iam.tf                    Workload Identity — GCP SA → KSA binding
  variables.tf
  terraform.tfvars.example
```

## Prerequisites

| Tool | Purpose |
|---|---|
| `terraform` ≥ 1.5 | Provision GCP infrastructure |
| `helm` ≥ 3.12 | Deploy to GKE |
| `kubectl` | Interact with the cluster |
| `gcloud` | Authenticate and configure GCP |
| `docker` + `docker compose` | Local dev |

Install on macOS:

```bash
brew install terraform helm kubectl google-cloud-sdk docker
gcloud components install gke-gcloud-auth-plugin
```

---

## Local dev (no GCP required)

Runs all three services in `LOCAL_DEV` mode on a shared volume. The trainer writes
eval requests automatically — no manual steps needed.

```bash
cp .env.example .env
# edit .env — set RUN_ID, BOARD_SIZE, etc.

# Run from repo root so Docker Compose picks up .env
docker compose -f local/docker-compose.yaml up
```

All data is stored under a named Docker volume (`local-data`) mapped to `/app/.local`
inside each container. Inspect results:

```bash
docker compose -f local/docker-compose.yaml exec train ls /app/.local/
# checkpoints/   eval-requests/   eval-results/   games/   models/
```

---

## GCP deployment

### 0. Set your project variables

Set these once — every command below uses them:

```bash
export PROJECT=your-chosen-project-id   # e.g. dot-zero-research-2
export BUCKET=dot-zero-training-unique  # GCS names are globally unique
export ZONE=us-central1-b
export RUN_ID=dotzero_run_001
```

### 1. Authenticate

```bash
gcloud auth login
gcloud auth application-default login
```

Both commands open a browser — sign in with your Google account.

### 2. Create a GCP project

GCP project IDs are globally unique (lowercase, letters/digits/hyphens, 6–30 chars).

```bash
gcloud projects create $PROJECT --name="DotZero"
gcloud config set project $PROJECT
gcloud auth application-default set-quota-project $PROJECT
```

### 3. Link billing

A billing account is required for GKE and GCS.

```bash
gcloud billing accounts list
```

Copy the `ACCOUNT_ID` (format `XXXXXX-XXXXXX-XXXXXX`), then:

```bash
gcloud billing projects link $PROJECT \
  --billing-account=YOUR_BILLING_ACCOUNT_ID
```

If you don't have a billing account, create one at console.cloud.google.com → Billing.

### 4. Enable required APIs

```bash
gcloud services enable \
  container.googleapis.com \
  storage.googleapis.com \
  bigtable.googleapis.com \
  bigtableadmin.googleapis.com \
  artifactregistry.googleapis.com \
  iam.googleapis.com \
  --project=$PROJECT
```

This takes ~1 minute.

### 5. Provision infrastructure

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars`:

```hcl
project_id           = "your-chosen-project-id"   # same as $PROJECT
region               = "us-central1"
zone                 = "us-central1-b"             # b/c have better T4 availability than a
gcs_bucket_name      = "dot-zero-training-unique"  # same as $BUCKET
bigtable_instance_id = "dot-zero-metrics"
gke_cluster_name     = "dot-zero-cluster"
cpu_node_count       = 3
spot                 = true
```

```bash
terraform init
terraform apply
```

Review the plan and type `yes`. Takes ~5–10 minutes. Creates: GCS bucket, Bigtable instance
(3 tables), GKE cluster (CPU node pool), Artifact Registry, Workload Identity binding.

**Wait for `terraform apply` to complete fully before proceeding.** The Workload Identity
binding must exist before Helm creates the Kubernetes service account.

### 6. Configure kubectl

```bash
gcloud container clusters get-credentials dot-zero-cluster \
  --zone $ZONE \
  --project $PROJECT
```

Verify:

```bash
kubectl get nodes
```

You should see 3+ nodes listed as `Ready`.

### 7. Configure Helm values

The images are public on GHCR — no build or push needed.

Edit `helm/dot-zero/values.yaml` — set at minimum:

```yaml
project: your-chosen-project-id    # same as $PROJECT
gcsBucket: dot-zero-training-unique # same as $BUCKET
registry: ghcr.io/mwensr-final-year-project
runId: dotzero_run_001              # same as $RUN_ID
```

### 8. Deploy — prototype smoke-test first

Always run the prototype before a full run to verify the pipeline end-to-end.

```bash
helm upgrade --install dot-zero helm/dot-zero \
  -f helm/dot-zero/values.yaml \
  -f helm/dot-zero/values-prototype.yaml
```

Runs 5 training iterations with 2 games each (~15 min, <$1). Verifies the full loop:
selfplay → Bigtable → trainer → GCS → selfplay hot-swap → eval.

Watch it run:

```bash
kubectl get pods -n dot-zero -w
kubectl logs -n dot-zero -l app=dot-zero-train -f
```

If pods show GCS permission errors on first deploy, the Workload Identity binding may
still be propagating. Wait 1–2 minutes then:

```bash
kubectl rollout restart deployment -n dot-zero
```

### 9. 12-hour production run

Once the prototype completes cleanly (trainer logs show "Training complete"):

```bash
helm upgrade --install dot-zero helm/dot-zero \
  -f helm/dot-zero/values.yaml \
  -f helm/dot-zero/values-run.yaml
```

300 iterations, 8 selfplay workers, cosine LR decay, eval every 5 iterations.
Estimated ~$12 on spot CPU nodes.

### 10. Monitor

**TensorBoard** (loss, policy entropy, value accuracy):

```bash
kubectl port-forward -n dot-zero svc/dot-zero-tensorboard 6006:6006
# open http://localhost:6006
```

**Logs:**

```bash
kubectl logs -n dot-zero -l app=dot-zero-train -f
kubectl logs -n dot-zero -l app=dot-zero-selfplay -f
kubectl logs -n dot-zero -l app=dot-zero-eval -f
```

**Eval results:**

```bash
# Elo ratings over time
gsutil cat gs://$BUCKET/eval-results/elo/$RUN_ID.jsonl

# Arena win rates vs all baselines
gsutil cat gs://$BUCKET/eval-results/arena/$RUN_ID.jsonl

# Endgame accuracy (double-cross, parity, etc.)
gsutil cat gs://$BUCKET/eval-results/endgame/$RUN_ID.jsonl

# NG-MCTS vs pure MCTS simulation budget sweep (every 10th eval)
gsutil cat gs://$BUCKET/eval-results/tournament/$RUN_ID.jsonl
```

### 11. Tear down

```bash
helm uninstall dot-zero
cd terraform && terraform destroy
```

Always destroy after a run — Bigtable charges per node-hour regardless of load.

---

## Troubleshooting

| Error                                 | Fix                                                                                                    |
|---------------------------------------|--------------------------------------------------------------------------------------------------------|
| `quota project` warning on ADC        | Run `gcloud auth application-default set-quota-project $PROJECT`                                       |
| `does not have permission` on project | Project doesn't exist yet — complete step 2 first                                                      |
| `billing account not found`           | Go to console.cloud.google.com → Billing                                                               |
| `API not enabled`                     | Re-run step 4                                                                                          |
| GCS bucket name conflict              | Bucket names are globally unique — change `gcs_bucket_name` in `terraform.tfvars`                      |
| GCS 403 on pod start                  | Workload Identity still propagating — wait 2 min then `kubectl rollout restart deployment -n dot-zero` |
| Pods stuck `Pending`                  | Run `kubectl describe pod <name> -n dot-zero` and check the Events section                             |
| Trainer completes too fast            | Old game data in Bigtable from a previous run — expected, pipeline is working                          |

---

## Configuration

All tuneable parameters live in `values.yaml` (defaults) and are overridden by the
run-specific values files. The `ConfigMap` (`dot-zero-config`) distributes shared
parameters (board size, network architecture, GCS/Bigtable coordinates) to all pods
automatically — only service-specific values appear in each deployment's `env:` block.
