# alpha.38-preview — FCM process-local IPv4 DNS resolver

**Experimental / default OFF / not Latest.** This candidate is not an
overnight outage fix. The native resolver, including the exact JNI hook
integration in Google Play services and coexistence with PowerKeeper, still
requires device startup, GMS lookup, failure rollback and delivery verification.

- Exact domain allowlist: mtalk.google.com and alt1 through alt8-mtalk.google.com.
- GMS owner-user main/persistent process only, with matching app data path.
- Use current physical default network LinkProperties IPv4 DNS servers; explicit
  network binding of the DNS socket; only DNS A/IN questions.
- No hard-coded DNS servers or target addresses. A response must match the
  connected DNS server, random transaction ID, exact question and valid A/CNAME
  chain. No persistent DNS cache; recheck network identity after lookup.
- Unsupported JNI, VPN, Private DNS, different explicit network, unavailable
  app context, timeout, or invalid answers: retain the original Android resolver.
  Existing native GMS TLS/certificate validation stays untouched.
- No system DNS, hosts, APN, IPv6, VPN or firewall changes by this new resolver.
  Existing Box integration is not required. Transparent third-party capture
  can still alter the path; no claim of bypassing arbitrary external routing.
- In enabled mode the guard skips shared DNS/cache, hosts, cellular and Box
  recovery when the external shell DNS check fails; native FCM reconnect stays.
- Existing native PowerKeeper Zygisk code is rebuilt from the pinned earlier
  dependency set. All other alpha37 ZIP payloads remain byte-identical except
  module.prop, guard script, Zygisk library, and this release note.
- Feature opt-in: an empty root-owned non-group/world-writable regular
  fcm_ipv4_resolver.enable file in the module root, only after experimental
  native integration is approved. Removing the marker prevents hook installation
  in newly specialized GMS processes; a running hooked process needs restart.
  Do not enable on a production device without a known rollback package.

Device evidence before integration: independent ARM64 parser self-test (50,000
mutated DNS messages) and real GMS UID direct-network A queries for mtalk,
alt1, alt8, followed by authenticated Google TLS checks on Wi-Fi. These do not
prove actual in-GMS JNI Hook execution, no-Box testing or cellular outage recovery.
