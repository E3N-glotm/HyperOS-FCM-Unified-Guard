# HyperOS FCM Unified Guard v0.4.0-alpha.36

Direct-only MCS recovery. Box is optional and never an MCS transport dependency.
- Remove alpha35 proxy escape creation/commit; clean exact legacy owned rules.
- Keep GMS TCP 5228-5230 direct; preserve optional Box compatibility.
- Verify package UID from package manager instead of stale Box state.
- Fix delayed DNS scan when IPv6 entries precede/interleave IPv4.
- Record a recent verified GMS socket peer (no additional active probes).
  Reauthenticate it via direct hostname-verified TLS during recovery; expire after
  24 hours. Never use an unverified address or permanent hosts mapping.
- Deduplicate candidate probes and cap at five per existing readiness attempt.
  Log a compact failure category instead of a TLS transcript.
- Preserve all native Zygisk, PowerKeeper, wakeup, socket helper and installation
  payloads from official alpha35, with no global DNS/IPv6 changes.
- Real overnight mobile outage validation remains pending. This is not proof
  that the carrier/netd failure has been eliminated.
