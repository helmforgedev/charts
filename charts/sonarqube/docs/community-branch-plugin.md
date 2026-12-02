<!-- SPDX-License-Identifier: Apache-2.0 -->

# Community Branch Plugin

The chart can install the community branch plugin during pod initialization.

```yaml
communityBranchPlugin:
  enabled: true
  version: "26.11.0"
```

When enabled, the chart:

- downloads the plugin JAR to `/opt/sonarqube/extensions/plugins`
- downloads and unpacks `sonarqube-webapp.zip`
- mounts the patched web application at `/opt/sonarqube/web`
- writes the required web and compute engine Java agent properties

The default URLs are derived from the configured plugin version. Override them when mirroring artifacts internally:

```yaml
communityBranchPlugin:
  enabled: true
  version: "26.11.0"
  jarUrl: https://artifacts.example.com/sonarqube-community-branch-plugin-26.11.0.jar
  jarSha256: 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
  webappUrl: https://artifacts.example.com/sonarqube-webapp.zip
  webappSha256: abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789
```

The chart validates plugin `26.11.0` with its default SonarQube 26.11 image. When
changing either version, consult the plugin compatibility notes and rerun the
`ci/plugins.yaml` scenario before deployment.

The default 26.11.0 artifacts use checksums pinned by the chart. Any other
plugin version requires both `jarSha256` and `webappSha256`. Existing releases
that override checksums must remove stale overrides when adopting the default
26.11.0 artifacts or update both values together with the version.

## Additional Plugins

Use `plugins.install` for extra plugin JARs:

```yaml
plugins:
  enabled: true
  install:
    - name: sonar-auth-oidc
      url: https://example.com/sonar-auth-oidc.jar
      sha256: 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
```

URLs are passed to the installer through environment variables so shell characters
are not evaluated. When a checksum is set, the init container verifies it before
SonarQube starts. Use an internal artifact repository and checksums for production
so startup does not depend on public internet availability or unverified content.
