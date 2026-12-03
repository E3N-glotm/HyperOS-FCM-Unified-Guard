# HyperOS FCM Unified Guard v0.4.0-alpha.37

IPv4-compatible direct-only recovery, without changing the user's IPv6 configuration or APN.
- Permit bounded DNS cache recovery for at most two distinct verified default NetIds per outage; never flush a previous NetId again within the same outage.
- Re-arm late native resolver evidence only on a successfully refreshed new scope.
- Accept an observed active-SIM-only mobile data transition, verify actual old network teardown, and restore original data preferences. Bound asynchronous waits and classify transaction failures.
- Do not fall through to ordinary soft reconnect or unproved GMS process restart while native DNS is still unresolved.
- Classify IPv4 TCP connect, TLS handshake, and post-TLS timeouts separately using curl timings; preserve Google certificate and hostname verification.
- Keep compact bounded resolver snapshots instead of full dumps.
- No IPv6 enablement, APN writes, system DNS replacement, global route changes, new workers or mandatory Box dependencies.
- Real overnight cellular recovery remains unverified.
