# Compatibility and support

## Versioning scheme

Locke uses **composite versioning**, the same convention as Percona Server and
Amazon Corretto: the Locke version is the upstream Keycloak version it is built
from, plus an independent build number.

```
  26.6.1 - 1
  └──┬──┘   └┬┘
 Keycloak   Locke build number
 version    (resets per Keycloak version)
```

`26.6.1-1` means "this is Keycloak 26.6.1, Locke build 1." A later Locke-only fix
on the same Keycloak base would be `26.6.1-2`. When we rebase onto Keycloak
26.8.4, the next release is `26.8.4-1`.

This makes the upstream version unambiguous from the Locke version alone, which
matters for matching CVE advisories and upstream release notes.

## Compatibility matrix

| Locke | Keycloak base | Container image | Status |
|---|---|---|---|
| `26.8.4-1` | 26.8.4 | `ghcr.io/sky-cloak/locke:26.8.4-1` | current |
| `26.8.1-1` | 26.8.1 | `ghcr.io/sky-cloak/locke:26.8.1-1` | superseded |
| `26.7.1-1` | 26.7.1 | `ghcr.io/sky-cloak/locke:26.7.1-1` | superseded |
| `26.7.0-1` | 26.7.0 | `ghcr.io/sky-cloak/locke:26.7.0-1` | superseded |
| `26.6.4-4` | 26.6.4 | `ghcr.io/sky-cloak/locke:26.6.4-4` | superseded |
| `26.6.3-3` | 26.6.3 | `ghcr.io/sky-cloak/locke:26.6.3-3` | superseded |
| `26.6.2-3` | 26.6.2 | `ghcr.io/sky-cloak/locke:26.6.2-3` | superseded |
| `26.6.1-2` | 26.6.1 | `ghcr.io/sky-cloak/locke:26.6.1-2` | maintained |
| `26.3.5-3` | 26.3.5 | `ghcr.io/sky-cloak/locke:26.3.5-3` | maintained |

## What "compatible" means

When `KC_CACHE=infinispan` (the default), Locke is byte-for-byte the upstream
Keycloak it was built from, plus the inert Redis modules on the classpath. All
upstream behavior, configuration, admin APIs, themes, and SPIs apply unchanged.

When `KC_CACHE=redis`, the cache SPIs are served by the Redis backend. Everything
outside the cache layer (database, tokens, admin REST, theming, federation) is
unchanged.

### Known differences in Redis mode

- Lightweight users (the experimental feature `transient-users`) are not supported.
- Redis has to keep its data: run it with persistence on and with
  `maxmemory-policy noeviction`.

## Support window

- The **current** Locke line tracks the Keycloak version it is built from.
- Security fixes from upstream are rebased into the current line; see
  [SECURITY.md](./SECURITY.md).
- A longer LTS support policy is planned (tracked separately) and will be
  published here when finalized.

## Rebase cadence

A CI job rebases Locke onto upstream Keycloak `main` daily and runs the test
suite, so divergence is caught within hours rather than at release time. The
distribution's patch surface is intentionally small: a handful of upstream files
plus the self-contained `model/redis/` module.
