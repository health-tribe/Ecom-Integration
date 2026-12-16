# Updated Known Limitations — V0.4

See [UPDATED_KNOWN_LIMITATIONS.md](UPDATED_KNOWN_LIMITATIONS.md) for the complete V0.4 limitation register.

Summary:
- Core Dart tests (`68/68`), Flutter bridge tests (`4/4`), and example widget tests (`1/1`) pass with zero analyzer issues.
- Physical Android/iOS notification delivery remains unexecuted (no Android SDK or iOS Simulator available on host).
- Unknown support status suppresses cart/checkout promotional recovery by default (`suppressCommerceOnUnknownSupport: true`).
- Observational attribution tracks temporal correlation only and never claims causal impact or OS delivery.
- Main Flutter app, backend, PostgreSQL, and AWS remain completely untouched.
