# Miracle Collections V3 release procedure

Starting point is integration/version3 at c403a9b, PR #3 into main. This is an approval checklist. No release action has been authorized yet. Use PowerShell 7 and a private operator machine with GitHub CLI, PostgreSQL 17 tools and authenticated Vercel access.

## 1. Mandatory gates

- Confirm the previously exposed administrator password has been replaced, reused credentials rotated and every session revoked. Secure the mailbox and review Auth and administrator activity. Allow old access tokens to expire. Confirm the intended admin accounts and that their profiles have active status. Keep release blocked until the incident owner records completion.
- In Vercel settings check production and preview scopes and overrides for integration/version3. Confirm NEXT_PUBLIC_SUPABASE_URL, NEXT_PUBLIC_SUPABASE_ANON_KEY and server-only SUPABASE_SERVICE_ROLE_KEY identify the correct project in each scope. Use separate preview Auth, data and storage. Do not submit forms or run write tests on a preview connected to production. Check that the canonical production domain is www.miraclecollection.co.in and the apex forwards there. Use NEXT_PUBLIC_SITE_URL only where it matches the intended origin. A preview override pointing at production can break recovery.
- Verify Supabase Auth Site URL and the exact /reset-password callback on each intended origin. Check the email template, provider and delivery in isolation. Check DNS, TLS, production branch main, deployment protection and previous healthy Vercel deployment ID. Save that ID privately.
- Verify the site has no external direct create_order consumers. The V1 and V3 UPI path submits verification and approval creates the order. Older direct-order clients require review. Check all non-application consumers of public tables, including exports and reporting jobs. Do not replay migrations 00–16 or push the whole migration folder. Earlier migration versions share prefixes.
- Resolve or explicitly accept outstanding lint and dependency findings. Review the complete source diff, fixes and failures. Ensure the only migrations in this change are 17 and 18. Confirm the prior development artifacts are still absent.
- Use a protected staging project with production-equivalent permissions. Test both versions with 17, then V3 with 18. Retain the compatible V3 build as the rollback target for 18. Keep Preview isolated throughout.

## 2. Source approval and staging

After explicit authorization to commit and push, run these from the repository. Stop if any check fails or the branch or remote has moved unexpectedly.

```powershell
git switch integration/version3
if ((git branch --show-current) -ne "integration/version3") { throw "Unexpected branch" }
git fetch origin
if ((git rev-parse HEAD) -ne (git rev-parse origin/integration/version3)) { throw "Review divergence" }
git status -sb
git diff --check
git diff --stat
npm ci
npm run build
npx tsc --noEmit
npm run lint
# Stop for review of any failures before continuing.
npm audit
git add -- package.json package-lock.json RELEASE.md
git add -- src/app/actions/admin/inventory.ts src/app/actions/admin/orders.ts src/app/actions/admin/products.ts src/app/actions/auth.ts
git add -- src/app/admin/layout.tsx src/app/api/banners/route.ts src/app/api/homepage/route.ts src/app/api/videos/route.ts
git add -- src/components/product/ShopClient.tsx src/components/auth/LoginForm.tsx src/components/admin/AdminShell.tsx src/components/layout/Navbar.tsx src/components/layout/MobileNav.tsx
git add -- src/context/AdminContext.tsx src/context/StoreContext.tsx src/data/products.ts
git add -- src/lib/supabase/auth.ts src/lib/supabase/adminProductMapper.ts src/lib/supabase/auth-server.ts src/lib/supabase/cart.ts src/lib/supabase/productMapper.ts src/lib/supabase/products-server.ts src/lib/supabase/products.ts
git add -- supabase/migrations/20240101000017_authorization.sql supabase/migrations/20240101000018_product_cost.sql supabase/rollback/capture_before_17.sql supabase/verify/release_access.sql
git diff --cached --check
git diff --cached --stat
git commit -m "Harden storefront authorization and inventory writes and isolate product costs"
git push origin integration/version3
gh pr view 3 --json baseRefName,headRefName,headRefOid,isDraft,url
gh pr checks 3 --watch
```

Run the build in an environment explicitly configured for staging. A branch push can trigger Vercel Preview. Check the resulting deployment SHA and configuration before testing. A preview of c403a9b does not contain these local changes.

## 3. Production backup and authorization migration

Require separate production database approval. Confirm a recent managed Supabase backup and recovery point with a rehearsed isolated restore. Back up Storage objects separately if needed. Use a protected, encrypted backup directory outside Git. Configure PostgreSQL service mc_prod with verified TLS and a private password file. Never put secrets into commands or output. Use a direct connection or session pooler with adequate backup and object-owner privileges. Stop on any backup error.

```powershell
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$backup = Join-Path $HOME ("private-mc-backups/" + (Get-Date -Format yyyyMMdd-HHmmss))
New-Item -ItemType Directory -Path $backup
pg_dump --dbname=service=mc_prod -Fc -f "$backup/database.dump"
pg_restore --list "$backup/database.dump" > "$backup/manifest.txt"
pg_dump --dbname=service=mc_prod --schema-only -n public -f "$backup/public-schema-and-grants.sql"
psql "service=mc_prod" -X -qAt -v ON_ERROR_STOP=1 -f supabase/rollback/capture_before_17.sql -o "$backup/rollback.sql"
Get-FileHash "$backup/database.dump","$backup/public-schema-and-grants.sql","$backup/rollback.sql"
```

Review the private rollback SQL and split at the section comments into rollback18.sql and rollback17.sql, retaining each complete BEGIN/COMMIT block. Verify owners, grantors and any column grants. Rehearse on a disposable clone. Confirm all production application tables are represented. Managed roles and external storage need separate platform backup coverage. If permission limitations prevent complete backup, stop.

```powershell
psql "service=mc_prod" -X -v ON_ERROR_STOP=1 -f supabase/migrations/20240101000017_authorization.sql
psql "service=mc_prod" -X -v ON_ERROR_STOP=1 -f supabase/verify/release_access.sql
```

Review that only the cost check is pending. Existing V1 still needs wildcard product SELECT. Verify real storefront reads, cart and Auth availability through safe checks and monitor normal payment traffic. No synthetic writes or real payment tests on production. Do not run 18 yet.

## 4. Application release

After PR approval, verify the approved SHA and checks. If Git integration automatically deploys main, the merge is also production deployment approval.

```powershell
$approved = git rev-parse HEAD
if ((gh pr view 3 --json headRefOid --jq .headRefOid) -ne $approved) { throw "PR head changed" }
gh pr ready 3
gh pr checks 3 --watch
gh pr merge 3 --merge --match-head-commit $approved
git fetch origin main
git rev-parse origin/main
```

Check Vercel Deployments for the matching main SHA. Wait for Ready and verify production domains, environment scope, deployment logs and live version. If Git deployment is disabled, use the Vercel dashboard to create a production deployment from that exact merged main SHA with production settings. Do not promote a staging build containing preview public variables. Do not deploy twice.

Verify regular listings, detail pages, Boutique share links, login redirects, address and order history, public product responses, admin cost displays and reports. Ensure no confidential fields in public HTML, JSON, RSC responses or storage. Refresh CDN/application caches and allow cached V1 clients to drain. Monitor requests for wildcard product or cart embeds. Do not proceed if incompatible consumers remain. Keep a known-good explicit-projection application deployment available.

## 5. Cost restriction and verification

After separate approval, apply 18 only after all readers are compatible.

```powershell
psql "service=mc_prod" -X -v ON_ERROR_STOP=1 -f supabase/migrations/20240101000018_product_cost.sql
psql "service=mc_prod" -X -v ON_ERROR_STOP=1 -f supabase/verify/release_access.sql
```

All checks should be true. Record migration filenames, checksums and completion in the operator release ledger. Verify access using metadata and safe read-only requests. Check admin reports, storefront and PostgREST logs for 42501 errors. Monitor existing order creation, stock and payment processing for anomalies without making test orders. Do not expose customer records in logs.

## 6. Rollback

Before 18, roll back an application regression to the saved healthy Vercel deployment using Deployments → Instant Rollback. Keep 17 if compatible. After 18 prefer rolling forward a missing field or rolling back to a compatible explicit-projection build. Unmodified V1 cannot work with 18. An emergency reversal reopens confidential access and requires explicit security approval. Apply the privately captured section for 18 before reverting to a wildcard client. Revert 17 only as a separate approved last resort. It restores the previous profile and inventory risks. Review drift first and never run both sections indiscriminately.

```powershell
psql "service=mc_prod" -X -v ON_ERROR_STOP=1 -f "$backup/rollback18.sql"
# Only if separately approved and necessary
psql "service=mc_prod" -X -v ON_ERROR_STOP=1 -f "$backup/rollback17.sql"
```

Reconcile metadata, logs and new orders after each action. Do not replace production with an old dump during a permissions incident. Restore to an isolated database first if data recovery is needed.

## 7. Separate historical Git cleanup

After rotation, inventory all branches, tags, PR references, forks, build logs, caches and screenshot history privately. If approved, freeze pushes, secure a restricted mirror and rehearse git-filter-repo sensitive-data removal in a separate disposable mirror with protected replacement inputs. Rescan, compare trees and coordinate replacement of affected refs, fresh clones, PRs and deployment references. Contact GitHub Support about cached views. Never assume a history rewrite removes external copies. No rewrite or backup-branch change belongs to this release.

References include [Supabase backups](https://supabase.com/docs/guides/platform/backups), [PostgreSQL pg_dump](https://www.postgresql.org/docs/17/app-pgdump.html), [Vercel rollback](https://vercel.com/docs/deployments/instant-rollback) and [GitHub sensitive-data removal](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository).
