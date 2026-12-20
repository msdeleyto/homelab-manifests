# AGENTS.md

Guidance for AI coding agents working in this repository. Derived from the code itself; if something here contradicts the code, the code wins — fix this file.

## What this repo is

GitOps source of truth for a homelab: Kubernetes/Helm manifests deployed by ArgoCD, plus the Terraform/Ansible that builds the Talos-on-Proxmox clusters underneath. One cluster for now, `prod`: 1 Talos control-plane node and 2 workers on a bare-metal Proxmox host, with the Kubernetes API on the VIP `192.168.10.20`. The control plane keeps the default Talos taint, so only pods that tolerate it run there.

Git remote is `msdeleyto/homelab-manifests`. ArgoCD tracks `main`, so **anything merged to `main` is deployed automatically** (`prune` + `selfHeal` on; the ApplicationSet ignores `/spec/syncPolicy/automated` on existing apps, so auto-sync can be paused per app from the UI, e.g. for a restore or data migration, and must be re-enabled by hand). Renovate opens dependency PRs and auto-merges minor/patch (non-`0.x`) updates once they are 5 days old (`minimumReleaseAge`), except under `manifests/{crds,network,storage,gpu,monitoring,devops-tools/argocd}`, which need manual review (privileged or cluster-wide components). A render error on `main` still reaches the cluster quickly.

## Layout

| Path | Contents |
|---|---|
| `manifests/devops-tools/argocd/applicationset.yaml` | The single ArgoCD `ApplicationSet` (git files generator over `apps/*.yaml`). Holds the shared template and the per-group namespace/pod-security policy. |
| `apps/*.yaml` | App lists, one file per group (`crds`, `external-secrets`, `data`, `devops-tools`, `network`, `storage`, `backup`, ...); see `apps/README.md`. |
| `manifests/<group>/<app>/` | One kustomization per deployed app. Groups: `backup`, `crds`, `data`, `devops-tools`, `external-secrets`, `gpu`, `media`, `monitoring`, `network`, `sec`, `storage`. |
| `manifests/charts/base-app/` | Local generic Helm chart (Deployment, Service, PVC, HTTPRoute, HPA, ServiceAccount). |
| `manifests/tooling/bootstrap` | Bash script that bootstraps a cluster from nothing. |
| `infra/terraform/` | `modules/{talos-image,talos-vm,talos-cluster}` shared by the root config (`main.tf`, one cluster for now). |
| `infra/ansible/pve-config.yaml` | Prepares the Proxmox host (repos, SSH hardening, Terraform user/token, monitoring, GPU passthrough). Single inventory (`inventory.ini`); Python deps in `requirements.in`, compiled to `requirements.txt`. |
| `.github/workflows/` | `ci_gate.yaml` (change detection, then gitleaks, manifest rendering/Helm lint, Terraform fmt/validate and ansible-lint; the `ci-gate-passed` job is the single required check) with its steps as composite actions in `.github/actions/`, and `tf_renovate.yaml`. |

Not all of `manifests/` is deployed: an app is live only if listed in an `apps/` file. Currently *not* wired up: `monitoring/{crowdsec,loki,tempo,timescale}`, `sec/*`, `data/litellm`, `devops-tools/renovate`. Check `apps/` before assuming something runs.

## How deployment works

1. **Bootstrap** (`BITWARDEN_ACCESS_TOKEN=… ./manifests/tooling/bootstrap`, needs `DOMAIN`, `BITWARDEN_ORG_ID`, `BITWARDEN_PROJECT_ID` exported, e.g. `set -a; source .env; set +a`; requires kubectl, helm, envsubst, yq): CRDs → Cilium (helm, version read from its kustomization via `yq`, then its kustomization) → cert-manager → External Secrets Operator + Bitwarden SDK server → ArgoCD. After that ArgoCD takes over.
2. **Self-managing ArgoCD.** The argocd kustomization includes the one ApplicationSet (`applicationset.yaml`), which generates the `argocd` Application itself, so ArgoCD manages its own install and the ApplicationSet. Adding/editing a file under `apps/` is the whole deploy step.
3. **One ApplicationSet.** `applicationset.yaml` uses a git `files` generator over `apps/*.yaml`, producing one Application per entry, named after the app. Entry fields: `app`, `group` (required), `source` (default `manifests/<group>/<app>`), `namespace` (default `<group>`), `clusterScoped`. The template sets `CreateNamespace=true`, `ServerSideApply=true`, a retry policy and `managedNamespaceMetadata` — **namespace policy lives in `applicationset.yaml`** (the `$psa` map in `templatePatch`: `baseline` by default, `privileged` for network/storage/gpu/monitoring/backup; `audit: restricted` otherwise).
4. **No sync waves.** The ApplicationSet controller ignores them; apps retry with backoff until CRDs/storage/secrets exist (bootstrap installs CRDs, Cilium, cert-manager, ESO and ArgoCD first).
5. **Variable substitution in ArgoCD** is done by a Config Management Plugin (`infra-envsubst`, defined in `devops-tools/argocd/values.yaml`): for any directory with a `kustomization.yaml` it runs `kustomize build . --enable-helm | envsubst` over every variable present in the `infra-config` ConfigMap environment (`DOMAIN`, Bitwarden IDs, `GOOGLE_ALLOWED_EMAILS`, `GOOGLE_ADMIN_EMAILS`, ...; the ConfigMap is built from Bitwarden by `devops-tools/argocd/external-secret.yaml`, so a new variable needs a key there). So `${DOMAIN}` etc. in manifests (e.g. `"yubal.${DOMAIN}"`) is resolved at sync time. Consequence: **every deployed app directory must have a `kustomization.yaml`**, and literal `${VAR}` text matching one of those env vars will be replaced.

## Adding or changing an app

- New app = create `manifests/<group>/<app>/kustomization.yaml` (+ files) **and** add an entry to the right `apps/<group>.yaml`. A new group needs a new file there; add it to the `$psa` map in `devops-tools/argocd/applicationset.yaml` if it needs `privileged`.
- Typical app dir: a `kustomization.yaml` with `helmCharts` (+ `valuesFile: values.yaml`) and extra plain resources (`external-secret.yaml`, `http-route.yaml`, `pvc.yaml`, `cronjob.yaml`). Remote chart versions are pinned in `kustomization.yaml` and bumped by Renovate.
- Simple self-hosted containers use the local `base-app` chart: `helmGlobals.chartHome: ../../charts`, `helmCharts: [{name: base-app, releaseName: <app>, valuesFile: values.yaml}]`. One app dir can hold several releases (see `media/yubal`, with `values-*.yaml`). Chart values worth knowing: `image`, `ports`, `service`, `storage` (creates a PVC), `httpRoute`, `env`/`envFrom`, `volumes`/`volumeMounts`, `initContainers`, `resources`, `strategy` (default `Recreate`). Prefer it over hand-written Deployments. PVCs it creates are annotated `argocd.argoproj.io/sync-options: Prune=false,Delete=false` (piraeus volumes use `reclaimPolicy: Delete`, so a pruned PVC loses its data); give hand-written PVCs the same annotation, and delete an unused one by hand.
- If an app ever needs overlays, use kustomize `base/` + `overlays/<name>/` and select the overlay with the app's `source:` in `apps/`.
- **Secrets**: never commit secret values. Use `ExternalSecret` (`external-secrets.io/v1`) with `secretStoreRef: {name: bitwarden-secretsmanager, kind: ClusterSecretStore}`; `remoteRef.key` is the secret name in Bitwarden Secrets Manager.
- **Exposure**: `HTTPRoute` (Gateway API) with `parentRefs: [{name: cluster-gateway, namespace: network, sectionName: https}]` and hostname `<app>.${DOMAIN}`. (`base-app`'s `httpRoute` defaults use a different placeholder gateway name — override them.) Gateway/Envoy config is in `manifests/network/envoy`; LB pool/L2 announcement in `network/cilium`.
- **Authentication**: `network/envoy/security-policy.yaml` puts Google OIDC (Envoy Gateway `SecurityPolicy`) in front of every route on the `https` listener, with an email allow-list (`GOOGLE_ALLOWED_EMAILS`, Bitwarden key `google-allowed-emails`, value is a YAML list, e.g. `["a@gmail.com","b@gmail.com"]`); the redirect host `auth.${DOMAIN}` needs its own HTTPRoute (`network/envoy/auth-route.yaml`) because the OIDC filter is attached per route; credentials come from `network/envoy/external-secret.yaml` (Bitwarden keys `google-oidc-client-id`, `google-oidc-client-secret`). Argo CD and Grafana do their own Google OIDC with the same Google client (redirect URIs `https://cd.${DOMAIN}/auth/callback` and `https://grafana.${DOMAIN}/login/generic_oauth`) and are opted out of the gateway policy; roles come from `google-admin-emails` (Bitwarden, JSON list → Argo CD `argocd-rbac-cm` via `argocd-rbac-external-secret`, Grafana via `GOOGLE_ADMIN_EMAILS`/`GOOGLE_ALLOWED_EMAILS` in `role_attribute_path`). An app that must not sit behind the browser login (non-browser clients) opts out with an empty `SecurityPolicy` targeting its HTTPRoute, as `media/jellyfin`, `devops-tools/argocd` and `monitoring/grafana` do. `media/yubal` picks its instance per user by matching `X-Auth-Email` (set by the gateway JWT provider with `recomputeRoute`); such a route needs a header-less fallback rule, because the OIDC filter only runs on a route that already matched. Calls between in-cluster services must use `<svc>.<ns>.svc.cluster.local`, never the gateway hostname.
- **Network isolation**: `network/cilium/untrusted-apps-policy.yaml` (a `CiliumClusterwideNetworkPolicy`) covers every pod in the `media` namespace: ingress only from the gateway's Envoy pods and each other; egress only to cluster DNS, each other and public internet addresses (private/link-local ranges, nodes and the API server are denied). Put new internet-facing apps in that group or add their namespace there. NFS volumes are mounted by the kubelet and are unaffected. Check drops with `hubble observe --verdict DROPPED --namespace <ns>` from a `cilium-agent` container.
- Pods must satisfy `pod-security.kubernetes.io/audit: restricted`; groups that need more are set `privileged` in the `$psa` map of `devops-tools/argocd/applicationset.yaml` (storage, network, gpu, monitoring, backup) — don't loosen further without reason.

## Backups

`backup/velero` (Helm chart, namespace `backup`) backs up all API objects cluster-wide plus Piraeus PVC data to the `velero` bucket on RustFS on the NAS (endpoint `http://nas.homelab:9000` set in `values.yaml`; Bitwarden keys `rustfs-velero-access-key-id`, `rustfs-velero-secret-access-key`). Volumes use CSI snapshots with data movement (node agent); `storage/snapshot-controller` provides the snapshot CRDs/controller and the `piraeus` `VolumeSnapshotClass` (label `velero.io/csi-volumesnapshot-class`). NFS volumes are inline pod volumes, not PVCs, so their data is not copied. A daily `Schedule` keeps backups 30 days; Grafana alerts `VeleroBackupStale`/`VeleroBackupFailed`. Velero's CRDs come from the chart (`includeCRDs`), not `crds/`. Create the two Bitwarden keys before merging, or the credentials ExternalSecret stays unsynced. Etcd/Talos state is not covered. `piraeus` is the default StorageClass (so unclassed PVCs get backed-up storage); `local-path` stays available by naming it explicitly, but Velero's CSI snapshots do not cover it.

## CRDs

`manifests/crds/kustomization.yaml` pulls CRDs from remote release URLs (Gateway API, ArgoCD, External Secrets, cert-manager, Envoy Gateway, Piraeus) so ArgoCD manages their upgrades; charts are installed with CRD install disabled. Renovate tracks those URLs via a custom regex manager, so keep the URL forms `…/releases/download/<ver>/…` or `raw.githubusercontent.com/<org>/<repo>/<ver>/…`. When bumping a chart that ships CRDs (cert-manager, external-secrets, envoy gateway, piraeus), keep the matching CRD URL version in sync (Renovate groups these packages).

## Commands

There is no test suite; validation is rendering.

```bash
# Render one app (never apply raw manifests; always render through kustomize)
kubectl kustomize --enable-helm manifests/<group>/<app>

# Render as ArgoCD would (with variables substituted)
set -a; source .env; set +a
kubectl kustomize --enable-helm manifests/<group>/<app> | envsubst

# Manual apply path (what bootstrap does)
kubectl kustomize --enable-helm <dir> | envsubst '${DOMAIN}' | kubectl apply --server-side --force-conflicts -f -
```

`--enable-helm` downloads charts into `<app>/charts/`, which is gitignored (`**/charts`); `manifests/charts/` is tracked despite that pattern, so new files there need `git add -f`. After any change, render every app you touched and confirm it succeeds.

`.env.example` is the template for `.env`; `.env*` files are gitignored — don't commit or echo them.

### Terraform (`infra/terraform`)

Standard `terraform init/plan/apply` in `infra/terraform`, with `terraform.tfvars` copied from `terraform.tfvars.example` (gitignored; holds the Proxmox API token). `main.tf` chains `talos-image` → `talos-vm` → `talos-cluster` and writes `kubeconfig`/`talosconfig` next to it (gitignored, sensitive). State is stored in S3 (`homelab-infra` bucket, key `prod/terraform.tfstate`) and holds the cluster secrets.

Each entry in `nodes` sets its role with `controlplane` and requires a `hostname`, which on a running cluster must match the name in `kubectl get nodes`. `talos-cluster` has separate machine config and apply resources for control-plane and worker nodes, sharing `local.common_patches`. Changing the role of a running node needs the node reset first, one node at a time; don't do it with a plain `terraform apply`.

### Ansible (`infra/ansible`)

`ansible-playbook -i inventory.ini pve-config.yaml` (add `--ask-pass` on the very first run before the SSH key is installed). `.tool-versions` pins Python for this directory (CI's ansible-lint job reads it too). Edit direct deps in `requirements.in`, never `requirements.txt`, then regenerate it there with `pip-compile --output-file=requirements.txt --strip-extras requirements.in` (Renovate's `pip-compile` manager does the same); `.ansible/` is local tooling and gitignored.

## Conventions

- YAML, 2-space indent; plain commit messages (short imperative/lowercase is the norm here).
- **Keep documentation in sync.** After making changes, check whether any docs are now stale or incomplete and update them in the same change. This includes this file (e.g. new/removed apps or groups, the "not wired up" list, layout, deployment or bootstrap behavior, commands, conventions), READMEs, `.env.example`, and any comments describing the changed behavior. Skip it only when nothing documented is affected.
- Don't touch pinned image digests/chart versions without being asked — Renovate owns version bumps.
- Don't run `kubectl apply`, `terraform apply`, `ansible-playbook` or the bootstrap script against a real cluster/host unless explicitly asked; rendering (`kubectl kustomize`) and `terraform validate/plan` are the safe checks.
