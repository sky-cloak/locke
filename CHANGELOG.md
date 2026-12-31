# Changelog

All notable changes to Locke are documented here.

Locke uses **composite versioning**: the version is the upstream Keycloak version it was
built from, plus a build number. `26.6.2-3` means "Keycloak 26.6.2, Locke build 3." This is
the Percona Server / Amazon Corretto convention.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [26.8.4-1] - 2026-12-22

### Upgrading from 26.8.1
- Back up the database first. Going back to 26.8.1 means restoring that backup.
- This is not a rolling upgrade: stop all nodes before you start the new version. See
  [the upstream changes in 26.8.2](./docs/documentation/upgrading/topics/changes/changes-26_8_2.adoc).
- Leave Redis as it is. Emptying it is safe too, but only while all nodes are down; people
  with an open sign-in page then start again.
- Your own clients that call the Admin REST API need the client scope `kc-admin-api`. See the
  same upstream page.
- The first start updates every realm, so it takes longer with many realms.
- Shortly after the start, a background job fills in the remember-me value of older session
  rows that have none, 512 rows at a time.

### Changed
- Built from Keycloak 26.8.4, which includes security fixes. See the upstream release notes.
  This release also covers 26.8.2 and 26.8.3, which Locke never released.
- The Redis backend rebased onto 26.8.4. The only conflicts were upstream workflow files
  Locke does not ship. One new SPI method to implement:
  `AuthenticationSessionModel.resetAuthentication()`.
- The Redis authentication session now rejects changing the selected user without a reset
  (`AuthenticationSessionUtils.validateUserChange`), as upstream does for Infinispan.
- Persisted revoked tokens are preloaded into Redis using the current time per record, so
  tokens that expire during a long scan are skipped.

### Fixed
- Group membership metadata was dropped when a user joined a group through the Redis user
  cache. The cached adapter now overrides `joinGroup(group, metadata)`.
- `UserAdapter.getGroupsStream` no longer returns a partial result when a group is missing.
- Updating a stored credential with `updateStoredCredential(old, new)` now invalidates the
  Redis user cache.
- Federated-identity cache keys escape `.` and `\`, so an IdP alias or user id containing a
  dot can no longer collide with another key.
- Cached realms fall back to empty default client scope lists when the realm was removed
  from the database after it was cached.
- Expired public keys (JWKS with an expiration time) are no longer returned when a reload
  was throttled by `minTimeBetweenRequests` or the reloaded keys are already expired.
  Ported from upstream 26.8.4's fix to the Infinispan key storage.

## [26.8.1-1] - 2026-10-23

### Changed
- Built from Keycloak 26.8.1. See the upstream release notes.
- Login failures follow upstream's new default, `login-failures:v2`: under `KC_CACHE=redis`
  they are now stored in the database by upstream's JPA provider, as they are with
  Infinispan. The Redis login-failure store is used only when `login-failures:v1` is
  enabled, the same condition upstream now puts on its in-memory Infinispan store.
- The Redis backend rebased onto 26.8.1 with two conflicts in patched upstream files (the
  Infinispan proto-lock check and the Infinispan login-failure provider guard), an import
  upstream dropped from the patched Quarkus build processor, and two new SPI methods to
  implement (`CacheRealmProvider.clearManagedModels` and the user-scoped
  `UserProvider.removeIssuedVerifiableCredential`).

### Fixed
- "Sign out from other devices" on a password, OTP, recovery-code or email update did not
  end the user's other in-progress logins under `KC_CACHE=redis`. Keycloak 26.8 removes them
  through a new authentication-session method whose default does nothing; the Redis
  provider now implements it, finding the sessions through a per-user index instead of a
  keyspace scan.
- A "clear keys cache" or "clear CRL cache" issued on one node was only applied on nodes
  that had served such a clear themselves, because the listener was registered by the
  cache provider. It is now registered by the storage factory, as upstream 26.8 does for
  Infinispan, so the clear reaches every node. Affects all earlier releases.
- Ported upstream 26.8's cache-layer fixes to the Redis caches: objects already loaded in a
  request are no longer returned for a lookup in another realm or resource server (users,
  clients, roles, authorization scopes, resources, policies and permission tickets); the
  user-managed-access flag read the realm's enabled flag after an update; a user-storage
  sync's `lastSync` bookkeeping no longer evicts the realm's user cache; scope mappings to
  a deleted role no longer yield null roles; user lookups by federated identity are
  invalidated with their identity provider; and user updates without a username no longer
  fail.
- Paged read-only session listings applied the page before dropping expired sessions, so
  pages came back short. Expired sessions are now dropped first, as upstream does.
- The session expiration task no longer starts for one-time commands (export, import).

## [26.7.1-1] - 2026-08-18

### Changed
- Built from Keycloak 26.7.1, a security release. It carries upstream fixes for
  fine-grained admin permission bypasses (CVE-2026-14614), a metrics-cardinality
  OOM (CVE-2026-16100), a JWE request-object signature bypass, an authorization
  bypass via mutated paths, and SAML, LDAP and WebAuthn hardening. See the
  upstream release notes for the full list.
- The Redis backend rebased onto 26.7.1 with no conflicts and no SPI changes to absorb.

### Fixed
- Locke failed to start whenever the cache was **not** Redis (the default), with
  `Duplicate definition of keycloak.ResourceUpdatedEvent`. The Redis protostream schema
  was published as a `ServiceLoader` service, so Infinispan's global serialization
  registry loaded it alongside its own schema; the two deliberately share a package and
  type ids. The Redis schema is no longer published as a service — it is registered
  explicitly, as it always was, so stored data is unaffected.
- Refresh-token revocation (RFC 7009) silently did nothing under `KC_CACHE=redis`:
  `/revoke` returned 200 and the token stayed usable until it expired. Revocation works
  by detaching the client session, but the JPA persister only deletes the stored row for
  offline sessions — upstream keeps online sessions in Infinispan, while Locke persists
  them. Detaching an online client session now removes it.
- Revoking a session's last refresh token left the SSO session alive under
  `KC_CACHE=redis`, so the browser could silently obtain new tokens for the revoked client
  without re-authenticating. The endpoint drops the user session once no client sessions
  remain, but the persister latches its client-session map on first read, so the detached
  session was still counted. Detached sessions are now excluded from that view, matching
  upstream: revoking the last token ends SSO. Revoking one client still leaves other
  clients on the same session untouched.

## [26.7.0-1] - 2026-07-10

### Changed
- Built from Keycloak 26.7.0. See the upstream release notes.

### Fixed
- **Token revocation is now durable.** Revoking a token (RFC 7009) wrote only to Redis with a
  TTL. Because a cache is not a durable record, losing the key would silently un-revoke the
  token and it would be accepted again until its natural expiry: an eviction under
  `maxmemory-policy`, a failover that dropped an unreplicated write, or a cache tier without
  persistence. Revocations are now also written to the database and reloaded into an emptied
  keyspace at startup, matching Infinispan mode. Affects all earlier releases.
- **The admin "clear keys cache" and "clear CRL cache" actions work again.** Both SPIs had only
  an Infinispan provider, disabled under `KC_CACHE=redis`, and their callers tolerate a missing
  provider, so the endpoints did nothing and still reported success. For CRLs this mattered:
  clearing the cache is how an operator drops a revoked certificate. Affects all earlier releases.
- User sessions could not be created on Keycloak 26.7.0, so no login succeeded under
  `KC_CACHE=redis`. 26.7.0 added a per-instance negative cache to the JPA session persister that
  Locke's delegating provider did not account for. Never released.
- `SingleUseObjectProvider` now rejects a null key and a non-positive lifespan, as upstream does.

## [26.6.4-4] - 2026-07-03

### Fixed
- Redis session behavioral parity, wave 2 (completes #44): idempotent session/client-session
  creation (no more concurrent PK-violation 500s), load-time expiration (idle + max lifespan,
  online/offline), a per-realm-leased periodic expiration sweep, user-removal session cascade,
  single-use get() empty-notes fix, and L1-only caches answering entrySet() so predicate
  invalidations (e.g. deleted roles in client scopes) actually run. Conformance gate green
  (126 tests, 0 failures); no upstream files touched.

## [26.6.4-3] - 2026-07-03

### Fixed
- Redis session behavioral parity, wave 1: client_credentials (transient) sessions work
  and are never persisted (#43); client sessions created in-transaction are visible on the
  session adapter; client sessions are expiration-checked on load; auth-session TTL now
  follows SessionExpiration (was capped at 60s); auth-session tab removal and limit
  eviction actually delete. Tracked in #44; found by the jpa+redis conformance gate.

## [26.6.4-2] - 2026-07-01

### Fixed
- External identity-provider brokering (OIDC/SAML) and X.509 CRL revocation now work under
  `KC_CACHE=redis`. The Infinispan `PublicKeyStorageProvider` and `CrlStorageProvider` were
  disabled under redis with no replacement, so `getProvider(...)` returned null and external
  token/signature verification failed. Adds Redis-mode providers on a per-node cache.
  Reported in #22 / #40; see `docs/adr/0004`.

## [26.6.4-1] - 2026-06-29

Rebased onto upstream Keycloak 26.6.4 (a patch release). Also lands the Redis cluster
hardening that was pending since 26.6.3-3.

### Added
- Redis cluster: Redisson `readMode`/`subscriptionMode` pinned to `MASTER`, so Locke connects
  to Azure Managed Redis with the OSS clustering policy (which rejects `READONLY`) and any
  strict OSS cluster. Adds a configurable cluster topology-refresh cadence (default 30s) and
  explicit connection-pool sizing.

### Changed
- Built from Keycloak 26.6.4 (was 26.6.3).

## [26.6.3-3] - 2026-06-24

### Fixed
- Single-use object removal no longer requires Redis 6.2. The atomic get-and-delete now runs as a
  Lua `GET`+`DEL` script (`EVAL`, Redis 2.6+) instead of native `GETDEL`, so Locke runs on **Redis
  6.0**, notably classic Azure Cache for Redis. Reported in #22 / #40; see `docs/adr/0003`.

## [26.6.3-2] - 2026-06-16

Resilience hardening across the Sentinel and Cluster deployment modes. The focus is staying
available through a primary loss: recover fast, fail fast when the cache is gone, and never
serve stale cache afterward. No upstream Keycloak change (still built from 26.6.3).

### Changed
- Cluster mode now keeps the in-JVM L1 cache (Caffeine) active, with cross-node
  invalidation over Redis pub/sub, the same as Standalone and Sentinel. It previously ran
  with L1 disabled, paying a Redis round trip on every local-cache read.
- Cluster clients now refresh their slot-to-node topology periodically and on connection
  events, so a shard failover or reshard no longer strands the client on a node that has
  gone away.
- The default Redis command timeout is now 1000ms (was effectively 2000ms). The timeout is
  applied per command and a single request can issue several, so lowering it tightens the
  worst-case tail latency during a Redis outage. Tune with `KC_CACHE_REDIS_TIMEOUT`.

### Fixed
- Cluster mode can now serve traffic. Every distributed-cache write (auth sessions, login
  failures, single-use tokens) previously failed in `redis-cluster://` mode because the
  cache adapters cast the Lettuce connection to the standalone type; on a real cluster that
  threw `ClassCastException` and returned HTTP 500 on the first login or token request.
  Commands now flow through the connection's common command supertype, so the same code path
  works for standalone, sentinel, and cluster. Standalone and sentinel behavior is unchanged.
- `KC_CACHE_REDIS_TIMEOUT` is now honored. The option was exposed and documented but never
  read by the connection factory, so the timeout was hardcoded regardless of the setting. It
  now flows through to both the Lettuce command timeout and the Redisson client.
- L1 caches are flushed when the pub/sub invalidation channel reconnects (for example
  after a failover). A node that missed invalidation messages while disconnected no longer
  serves stale entries once it comes back.
- Sentinel connections no longer fail at connect time with "Host must not be empty." The
  client builds the Sentinel URL from the configured sentinel hosts and master id
  directly, rather than round-tripping through a parsed host.

### Added
- Cache metrics now cover write paths: `keycloak_redis_l2_duration_seconds` is recorded for
  all Redis operations (previously only `hgetall`), and the
  `keycloak_redis_l1_invalidations_published_total` / `_received_total` counters now emit
  real values instead of staying at zero.

### Notes
- Sentinel and Cluster deployment modes are documented in
  [docs/redis-modes.md](./docs/redis-modes.md), including ElastiCache (cluster-mode
  enabled and disabled) and Sentinel-vs-Cluster guidance.
- A runnable failover smoke (`benchmark/compose/failover-smoke.sh`) brings up a real
  Sentinel or Cluster topology, kills the primary, and asserts Locke keeps serving. A
  Redis-HA failover is a brief outage bounded by your Redis failover timers, not a
  zero-downtime event; Locke recovers automatically and fails fast in the meantime.

## [26.6.3-1] - 2026-06-04

### Changed
- Rebased Locke onto Keycloak 26.6.3 (upstream released 2026-06-04). No Locke-side
  functional changes: the Redis cache backend, TLS support (`rediss://`), and runtime
  `KC_CACHE_REDIS_PASSWORD` / `_USERNAME` handling are unchanged from `26.6.2-3`. See the
  upstream [Keycloak 26.6.3 release notes](https://github.com/keycloak/keycloak/releases/tag/26.6.3).

## [26.6.2-3] - 2026-06-03

### Security
- Redis connections can now use TLS via the `rediss://`, `rediss-sentinel://`, and
  `rediss-cluster://` URL schemes. Required for connecting to any of the major
  managed-Redis services (AWS ElastiCache with in-transit encryption, Azure Cache for
  Redis, Upstash, Redis Cloud) without a stunnel sidecar. Closes
  [sky-cloak/locke#22](https://github.com/sky-cloak/locke/issues/22).
- Server certificate chain validation is mandatory when TLS is in use. Hostname
  verification (CN/SAN match) is on by default; opt out via
  `KC_CACHE_REDIS_TLS_VERIFY_HOSTNAME=false`. The fully-insecure "trust any cert" mode is
  not exposed.
- TLS options on a plain `redis://` URL refuse to boot, instead of silently sending
  plaintext. Catches the common "forgot the second `s`" misconfiguration.

### Added
- `KC_CACHE_REDIS_TLS_CA_FILE`: path to a PEM file holding the CA chain that signed the
  Redis server cert. For private CAs and on-prem Redis. Managed services with public CA
  chains do not need this knob.
- `KC_CACHE_REDIS_TLS_VERIFY_HOSTNAME` (default `true`): hostname verification toggle.
- New documentation page: [docs/redis-security.md](./docs/redis-security.md) with a
  managed-Redis matrix and operational guidance.

### Fixed
- `KC_CACHE_REDIS_PASSWORD` and `KC_CACHE_REDIS_USERNAME` are now honored at runtime.
  The Quarkus mappers exposed these options in a prior release, but the factory never
  read them; only URL-embedded userinfo (`redis://user:pass@host`) worked. Connection
  authentication via env var now functions as documented. When both URL userinfo and the
  env var are set with different values, the env var wins and a WARN line is logged so
  the override is auditable.

### Notes
- Phase 2 hardening (mTLS, AWS IAM auth tokens, AWS Secrets Manager credential
  rotation, TLS protocol/cipher controls, cert reload without restart) is a planned
  follow-up release.
- This release ships on the `26.6.2-3` line only. The 26.6.1 and 26.3.5 maintenance
  lines stay on plaintext Redis for now; happy to cherry-pick on request. Open an issue
  with the line you need.

## [26.6.2-2] - earlier
## [26.6.1-2] - earlier
## [26.3.5-3] - earlier

See the [GitHub Releases](https://github.com/sky-cloak/locke/releases) page for earlier
notes.
