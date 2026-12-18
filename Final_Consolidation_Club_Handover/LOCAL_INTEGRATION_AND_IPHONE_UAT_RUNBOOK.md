# Local Integration, Verification & Physical iPhone UAT Runbook

## 1. Restore Repositories From Handover Bundles (Optional Clean Clone)
```bash
git clone patches/backend_integrate_unified_social_identity.bundle backend
git clone patches/admin_integrate_unified_social_identity.bundle admin
git clone patches/app_integrate_unified_social_identity.bundle app
```
Expected HEADs:
- `backend`: `integrate/unified-social-identity` @ `23f2134`
- `admin`: `integrate/unified-social-identity` @ `89399b6`
- `app`: `integrate/unified-social-identity` @ `c3721ef`

## 2. Apply Migrations to Local Test PostgreSQL DB
Target test DB: `healthtribe_phase6_final_integration_test`
```bash
DB="postgresql://nirmalapanchole@localhost:5432/healthtribe_phase6_final_integration_test"
psql "$DB" -f canonical_repositories/backend/migrations/sql/20261218_07_unified_social_identity.sql
psql "$DB" -f canonical_repositories/backend/migrations/sql/20261218_08_trek_admin_media_and_routes.sql
psql "$DB" -f canonical_repositories/backend/migrations/sql/20261218_09_club_ecosystem_admin_config.sql
```
*(Do not run `_down.sql` migrations on any database containing user data.)*

## 3. Start Local Backend (:8892) & Web Admin (:4177)
**Backend (bind `0.0.0.0` so physical iPhone on LAN can reach Mac IP):**
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/backend
DB="postgresql://nirmalapanchole@localhost:5432/healthtribe_phase6_final_integration_test"
PYTHONPATH=".:/Users/nirmalapanchole/health-tribe-integrations:/Users/nirmalapanchole/health-tribe-integrations/shopify" \
DATABASE_URL="$DB" DIRECT_URL="$DB" APP_ENV=local LOCAL_AUTH_ENABLED=true LOCAL_STORAGE_ENABLED=true \
/Users/nirmalapanchole/health-tribe-stage3-backend/.venv/bin/uvicorn main:app --host 0.0.0.0 --port 8892
```

**Web Admin (:4177):**
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/admin
npm run dev -- --host 127.0.0.1 --port 4177
```

## 4. Physical iPhone UAT Checks (`Admin’s iPhone` — Only With Founder Approval)
1. **LAN connectivity:** Check Mac LAN IP (`ipconfig getifaddr en0`) and build Flutter pointing `API_BASE_URL=http://<MAC_LAN_IP>:8892`.
2. **KliK Interactive Wheel Guide:** Trigger replay -> verify scrim dims dashboard, coachmark sits beside wheel, wheel cycles **Run -> Poke -> Gulp -> Ping -> Trek**, `Back`/`Next`/`Skip`/`Done` work, and tapping the active orb opens Trek/Run/Gulp/Ping/Poke directly.
3. **Trek Character & Admin Media:** Verify SVG Trek/Hike character (`trek_hike_character.svg`) renders cleanly on KliK guide, Trek Discovery tip sheet, Discovery cards, and Trek completion.
4. **Club Ecosystem Dynamic Sync:** Open Web Admin -> `Club Ecosystem` (`tab=club`), update a tier title or task Silver reward, click `Publish Snapshot`, pull-to-refresh `HealthTribeClubPage` in Flutter -> verify updated tier/reward copy and locked `1 Gold = 1,000 Silver = INR 1` rate without rebuilding the mobile app.
5. **Social Identity & Privacy:** Verify Follow vs Buddy separation, `@public_user_id` display without exposing UUID/phone/email, and Trek `FRIENDS`/`PRIVATE` visibility gates.
6. **Official Run Rewards:** Confirm Run V2 works without challenge enrollment and official running rewards remain disabled.
