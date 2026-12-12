# ArgoCD ApplicationSet

`applicationset.yaml` is the only ApplicationSet. It deploys apps to every cluster the ArgoCD in `devops-tools` manages (hub-and-spoke): a matrix of

- the **clusters** generator: ArgoCD cluster Secrets that carry a `cluster` label, and
- the **git files** generator: `clusters/<cluster>/*.yaml` on `main`, each file a list of apps.

One Application is generated per (cluster, app), named `<cluster>-<app>` (e.g. `hub-jellyfin`). The cluster name is its role, not its environment: the prod cluster runs ArgoCD and is `hub`. There are no spokes yet.

## Layout

```
manifests/devops-tools/argocd/applicationset.yaml   the template (sync policy, retry, namespace + pod-security policy per group)
clusters/<cluster>/<group>.yaml app lists, one file per group
manifests/devops-tools/argocd/cluster-secret.yaml  registers the local cluster (`hub`)
```

## App fields

| Field | Required | Meaning |
|---|---|---|
| `app` | yes | Application name suffix |
| `group` | yes | Group; sets the default namespace, source path and pod-security level |
| `source` | no | Path in the repo; default `manifests/<group>/<app>` (use for env overlays) |
| `namespace` | no | Destination namespace; default `<group>` |
| `clusterScoped` | no | No namespace is targeted or created (used by `crds`) |

Pod-security enforce level is `baseline`, except `network`, `storage`, `gpu`, `monitoring` and `p2p`, which are `privileged` (map in `templatePatch`). Every namespace audits `restricted` unless privileged.

## Adding an app

Add an entry to `clusters/<cluster>/<group>.yaml`:

```yaml
- app: my-app
  group: media
```

## Adding a cluster (spoke)

1. Create `clusters/<spoke>/` with the app lists it should run.
2. Register the cluster in the hub's ArgoCD with a cluster Secret in `devops-tools` carrying `argocd.argoproj.io/secret-type: cluster` and the label `cluster: <spoke>` (credentials should come from an `ExternalSecret`, not git).
3. Bootstrap the spoke's prerequisites (CRDs, Cilium, cert-manager, External Secrets) as `manifests/tooling/bootstrap` does; the hub deploys the rest.

ArgoCD runs only on the hub: a spoke's list must not include `argocd`, and its bootstrap must skip the ArgoCD step.

## Ordering

There are no sync-waves (the ApplicationSet controller does not honor them). Apps retry with backoff (10 attempts, up to 5 min apart), so those that need CRDs, storage or secrets converge once these exist.
