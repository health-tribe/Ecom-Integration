# Health Tribe integration — Phase 2A
Target v1.1.0; candidate only until all baseline tests pass on Mac. Baseline v1.0.0: reported 255 passing; archive contained 33 Python files and 7/20 allowlisted test modules. All archive SHA-256 hashes matched. Existing backend and Flutter untouched. No live provider calls or mutations performed. Shopify adapter stays test_mode=True. No Uniware implementation.

Reuse existing PartnerRepository, RegistrationService, IntegrationRouter, AdminPrincipal, create_admin_router, MerchantOAuth, ShopifyCommerce and transaction trail. Phase2AService coordinates lifecycle, catalogue and mappings. LocalPhase2ARepository is a dummy SQLite reference implementation, not an authoritative production registry. Same connection and data persistence transaction domain required. Existing backend supplies master data and authentication.

Mount opt-in via create_admin_router(..., phase2a=service). Example:
```python
from connector.phase2a import Phase2AService
from connector.phase2a_shopify import ShopifyReadProvider
# partners, connections, data, masters, oauth, incidents, recovery, admin_dependency
# supplied by the existing application, not created by this extension.
service = Phase2AService(partners, connections, data, masters,
    {'SHOPIFY': lambda connection: ShopifyReadProvider(connection, oauth)})
router = create_admin_router(partners, connections, oauth, incidents, recovery,
    admin_dependency=admin_dependency, phase2a=service)
# Mount TrailMiddleware(trail=existing_trail) on the application.
```
For local offline testing use test_phase2a.py; no live configuration is loaded. Never run unrestricted pytest. Use python run_regression.py.
