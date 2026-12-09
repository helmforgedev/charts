# Contributing

Thanks for contributing to HelmForge Charts.

This repository has stricter rules than a typical Helm charts repo because chart publishing, semantic versioning, security checks, and release notes are automated.

## Before You Start

- Write all repository documentation in English.
- Use `main` as the only PR target.
- Link an existing GitHub issue for new charts and major features. For other
  changes, link an issue if one exists. Use `Resolves #NNN` when the PR completes
  the issue or `Related to #NNN` when it contributes part of the work.
- Never edit `version` in `Chart.yaml` manually.
- Use [Conventional Commits](https://www.conventionalcommits.org/) for commits and PR titles.
- For chart changes, use the exact chart directory name as the scope.
  Good examples are `feat(redis): add replication topology`, `fix(mongodb): correct readiness probe`, and `docs(repo): refine contribution guidance`.

## Branch And PR Flow

If you do not have write access, [fork the repository](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/working-with-forks/fork-a-repo)
and clone your fork. Set `upstream` to `https://github.com/helmforgedev/charts.git`
and keep `origin` pointed at your fork. If you clone the HelmForge repository
directly, use `origin` as the upstream remote.

1. Fetch the upstream remote and create a topic branch from its current `main`.
2. Make the change, validate locally, and commit with a Conventional Commit.
3. Push the topic branch to your fork or to the HelmForge repository if you have
   write access.
4. Open a PR against `helmforgedev/charts:main`. Link the issue when required and
   include the test commands, affected scenarios, and results.
5. Wait for CI to finish and respond to review feedback. Rerun the relevant
   checks after changes.

Rules:

- Never open branch-to-branch PRs.
- Do not continue new work from an old merged feature branch.
- After a PR is merged, return to `main` and start a fresh branch.
- Do not leave unresolved review comments or unanswered requested changes.
- Do not use `kubeconform --ignore-missing-schema`; install missing CRDs or provide schema coverage instead.

Recommended branch names:

- `feat/<chart>-<description>`
- `fix/<chart>-<description>`
- `refactor/<chart>-<description>`
- `docs/<scope>-<description>`
- `ci/<description>`

## Adding A New Chart

When adding a new chart:

1. Research official product docs and mature public charts.
2. Confirm the latest release in both official GitHub Releases and official image registry tags.
3. Only pin a version when both sources match.
4. Create `Chart.yaml`, `values.yaml`, `values.schema.json`, `templates/`, `tests/`, `ci/`, `examples/`, `docs/`, `README.md`, and `DESIGN.md`.
5. Add official chart icons using the repository icon standard.
6. Update the root [README.md](README.md) when the catalog overview changes.
7. Identify the affected public docs, listings, icons, and maturity metadata.
   See [Site Sync](#site-sync) for who updates them.
8. Validate locally on `k3d` before pushing the PR.

## Modifying An Existing Chart

When changing an existing chart:

- Follow [Required Local Validation](#required-local-validation).
- Update tests when template behavior changes.
- Update `values.schema.json` when values change.
- Update chart docs when behavior or defaults change.
- Describe public documentation or catalog changes in the PR. See [Site Sync](#site-sync).
- Keep `README.md`, `DESIGN.md`, `docs/`, `examples/`, `ci/`, `tests/`, and `templates/NOTES.txt` aligned with the established chart standard.
- Prefer HelmForge subcharts for databases, caches, queues, and coordination services when the catalog already provides that dependency.
- Use the latest compatible HelmForge dependency versions in `Chart.yaml`.

## Required Local Validation

Before any local runtime validation:

- Run `kubectl config current-context`.
- Confirm the active context is the intended local `k3d-helmforge-tests-wsl` cluster or another clearly local `k3d-` context.
- Never install, upgrade, or uninstall against a non-local or unclear context.

Run the static checks first.

```bash
./test.sh <chart-name>
```

The helper runs the current local equivalent of the PR gates:

- `helm dependency build`
- `helm lint --strict`
- `helm template` with default values
- `helm template` for every `ci/*.yaml` scenario
- `kubeconform -strict` with Kubernetes schemas and CRD schemas from the Datree CRDs catalog
- `helm unittest --with-subchart=false` when `tests/` exists
- `ah lint -p`
- `kubescape scan framework "MITRE,NSA,SOC2"`

Every chart change requires local k3d validation. Run the default install and
rerun with each affected values file. Run affected examples and feature paths as
well.

```bash
./test.sh <chart-name> --runtime
./test.sh <chart-name> --runtime --values charts/<chart-name>/ci/<scenario>.yaml
```

The helper checks workloads, recent events, and pod logs and cleans up the
namespace by default. Verify the behavior the change affects. For example,
exercise the Service or application endpoint, verify restart behavior when
startup or persistence changes, and test against local MinIO when backup
behavior changes. Record the commands, scenarios, and outcomes in the PR.

See [Local Testing with k3d](docs/local-testing-k3d.md) for setup and evidence.
HelmForge maintainers also run the complete `make validate-chart CHART=<chart>`
gate from their operations workspace.

## Chart Standards

Every chart must:

- Include Artifact Hub annotations in `Chart.yaml`.
- Include `helmforge.dev/maturity` in `Chart.yaml`.
- Include `values.schema.json` using JSON Schema draft-07.
- Document `values.yaml` keys using `# --` comments.
- Use product-oriented values and templates rather than generic abstraction.
- Use `ingress.ingressClassName`, Gateway API HTTPRoute values, service dual-stack values, and External Secrets patterns consistently with established charts when those features make sense for the workload.
- Keep `templates/NOTES.txt` useful for operators, including access paths, credentials guidance, health checks, and next steps adapted to the chart.
- Avoid committing `Chart.lock` for charts that use dependencies; dependency resolution is handled during validation and release.

## Site Sync

Changes to public chart metadata or user-visible behavior may require updates
to the HelmForge site. Include the affected pages or examples in the chart PR
and update chart documentation in the same PR. HelmForge maintainers handle
companion site changes for external contributions.

Common site updates affect these areas.

- New chart pages
- Chart cards or listings
- Sidebar entries
- Maturity changes
- Icons and hosted logo assets
- Documentation examples

## Releases

Releases are automated by GitHub Actions.

Do not:

- Create git tags manually.
- Create GitHub Releases manually.
- Edit `version` in `Chart.yaml`.

Conventional Commits drive semantic versioning and release notes.

## PR Review And CI Completion

Before considering a PR complete:

- The PR title must pass the semantic PR title workflow.
- All CI, code quality, security, and governance checks must be green.
- Every review comment must be fixed or answered.
- Every requested change must be resolved in the PR conversation.
- New charts and major features must reference the linked issue in the PR body.
- Local validation evidence must be listed in the PR body or a follow-up comment.
- Runtime namespaces created during validation must be removed from the local cluster.

## Related Docs

- [README.md](README.md)
- [Local Testing with k3d](docs/local-testing-k3d.md)
- [Testing Strategy](docs/testing-strategy.md)
- [SECURITY.md](SECURITY.md)
- [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)
- [GOVERNANCE.md](GOVERNANCE.md)
- [MAINTAINERS.md](MAINTAINERS.md)
- [ADOPTERS.md](ADOPTERS.md)

<!-- @AI-METADATA
type: guide
title: Contributing
description: Contribution guide for HelmForge Charts covering git flow, validation, PR review, and chart-specific standards

keywords: contributing, pull requests, git flow, helm, charts, validation, k3d, kubeconform, kubescape

purpose: Explain how humans and agents should contribute to the HelmForge Charts repository
scope: Repository

relations:
  - README.md
  - docs/local-testing-k3d.md
  - docs/testing-strategy.md
  - SECURITY.md
  - CODE_OF_CONDUCT.md
  - GOVERNANCE.md
  - MAINTAINERS.md
  - ADOPTERS.md
path: CONTRIBUTING.md
version: 1.4
date: 2026-12-08
-->
