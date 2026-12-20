# Apps

`manifests/devops-tools/argocd/applicationset.yaml` is the only ApplicationSet. Its git files generator reads every `apps/*.yaml` on `main`; each file is a list of apps, and each entry becomes one ArgoCD Application named after the app (e.g. `jellyfin`). The ApplicationSet is part of the argocd kustomization, so ArgoCD manages its own install and the ApplicationSet.

## Entry fields

| Field | Required | Meaning |
|---|---|---|
| `app` | yes | Application name |
| `group` | yes | Group; sets the default namespace, source path and pod-security level |
| `source` | no | Path in the repo; default `manifests/<group>/<app>` (only needed for a non-default path, e.g. an overlay) |
| `namespace` | no | Destination namespace; default `<group>` |
| `clusterScoped` | no | No namespace is targeted or created (used by `crds`) |

Pod-security enforce level is `baseline`, except `network`, `storage`, `gpu`, `monitoring` and `backup`, which are `privileged` (map in `templatePatch`). Every namespace audits `restricted` unless privileged.

## Adding an app

Add an entry to `apps/<group>.yaml`:

```yaml
- app: my-app
  group: media
```

## Ordering

There are no sync-waves (the ApplicationSet controller does not honor them). Apps retry with backoff (10 attempts, up to 5 min apart), so those that need CRDs, storage or secrets converge once these exist.

## Pausing auto-sync

New apps get `automated` (`prune` + `selfHeal`) from the template, but the ApplicationSet ignores `/spec/syncPolicy/automated` on existing ones. You can turn auto-sync off for one app in the ArgoCD UI (for a restore or data migration) and it stays off until you turn it back on. Later changes to `automated` in the template do not reach existing apps.
