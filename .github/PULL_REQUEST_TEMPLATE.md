## Summary

-

## Type Of Change

- [ ] New chart
- [ ] Existing chart change
- [ ] Documentation only
- [ ] CI / repository workflow

## PR Governance

- [ ] If this adds a chart or a major feature, I linked the issue (`Resolves #NNN` or `Related to #NNN`)
- [ ] If this is a new chart PR, labels `enhancement` and `type:feature` are applied

## Checklist

- [ ] I created this branch from updated `main`
- [ ] My PR targets `main`
- [ ] My commit message and PR title follow Conventional Commits
- [ ] I did not edit `version` in `Chart.yaml` manually
- [ ] I updated the root `README.md` if a new chart was added or public chart metadata changed
- [ ] I updated `values.schema.json` for any values changes
- [ ] I updated chart docs for behavior or default changes
- [ ] I added or updated tests for changes to rendered behavior

## Upstream Verification

> Complete this section when adding a chart or changing its upstream version or image.

- [ ] I verified `appVersion` in `Chart.yaml` matches the real upstream release
- [ ] I confirmed the image tag in `values.yaml` corresponds to a published, stable tag
- [ ] I cross-referenced [upstream GitHub Releases](https://github.com) and [Docker Hub tags](https://hub.docker.com)

## Site Sync (GR-007)

> Describe any impact on public docs or the catalog. HelmForge maintains the site updates for external contributions.

## Local Validation

> For documentation-only changes, record which documentation checks you ran under Notes.

- [ ] I confirmed `kubectl config current-context` before local installs/upgrades/uninstalls
- [ ] `helm lint charts/<chart-name> --strict` passed
- [ ] `helm unittest charts/<chart-name>` passed
- [ ] All relevant `ci/*.yaml` scenarios rendered successfully
- [ ] For chart changes, I validated the default install and affected scenarios on local `k3d`
- [ ] I recorded the test commands and outcomes below
- [ ] If backup behavior changed, I validated the flow against local MinIO

## Notes

<!-- Add validation commands, results, and any public documentation impact. -->

-

---

> See the [contribution guide](https://github.com/helmforgedev/charts/blob/main/CONTRIBUTING.md).
