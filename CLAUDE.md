# Claude Code Project Instructions

This file provides context for Claude Code AI assistant when working on this project.

## Project Overview

**Ledger** is a family budget application for UK households. The core value proposition is:

> "Know what's coming, control what goes out, track what happened"

Key differentiator: **Recurring-aware monthly tracking with user control**

## Tech Stack

- **Framework**: Next.js 14 with App Router
- **Language**: TypeScript with strict mode
- **Styling**: Tailwind CSS + shadcn/ui (Default preset)
- **State**: React Query + React Context
- **Database**: Supabase (PostgreSQL)
- **Auth**: Supabase Auth (Email + Google OAuth)
- **Monorepo**: pnpm workspaces + Turborepo

## Project Structure

```
apps/web/           → Next.js app
packages/ui/        → Shared shadcn components
packages/database/  → Supabase client & types
packages/config/    → Shared ESLint & TS configs
supabase/           → Migrations & edge functions
```

## Coding Conventions

### TypeScript

- Strict mode enabled
- Prefer `type` over `interface` unless extending
- Use explicit return types on exported functions
- Avoid `any` - use `unknown` with type guards

### React/Next.js

- Use App Router patterns (not Pages Router)
- Server Components by default, 'use client' only when needed
- Prefer Server Actions for mutations
- Use React Query for client-side data fetching

### Styling

- Use Tailwind utility classes
- Use `cn()` utility for conditional classes (from @ledger/ui)
- Follow shadcn/ui patterns for component styling
- CSS variables for theme colors (defined in globals.css)

### File Naming

- Components: PascalCase (e.g., `TransactionList.tsx`)
- Utilities: camelCase (e.g., `formatCurrency.ts`)
- Types: PascalCase with `.types.ts` suffix when needed

### Imports

- Use path aliases: `@/*` for app, `@ledger/ui` for shared components
- Group imports: React → External → Internal → Styles

## Database

- Multi-tenant via `household_id` on all data tables
- Row Level Security (RLS) enabled
- Soft delete with `deleted_at` column on transactions
- Generate types: `pnpm --filter @ledger/database generate-types` (reads schema from the linked remote Supabase project; no Docker required). Use `generate-types:local` if you're running the full local Supabase stack via Docker.

### Migration template for new tables

**Required.** Supabase is removing automatic Data API exposure for `public` tables (rollout completes Oct 30, 2026 — see [discussion #45329](https://github.com/orgs/supabase/discussions/45329)). Every new table created in a migration MUST include explicit `GRANT` statements or it will be invisible to `supabase-js`.

Use this template for any new table in `public`:

```sql
CREATE TABLE public.your_table (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  household_id UUID NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  -- ...your columns...
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL,
  updated_at TIMESTAMPTZ DEFAULT now() NOT NULL
);

-- 1. Grants — required for Data API (supabase-js) access
GRANT SELECT, INSERT, UPDATE, DELETE ON public.your_table TO authenticated;

-- 2. Enable RLS
ALTER TABLE public.your_table ENABLE ROW LEVEL SECURITY;

-- 3. Policies (household-scoped via get_user_household_id())
CREATE POLICY "Users view own household rows" ON public.your_table
  FOR SELECT TO authenticated
  USING (household_id = get_user_household_id());
-- ...repeat for INSERT / UPDATE / DELETE as needed...
```

Notes:

- This app uses `authenticated` only — never grant to `anon` unless the table is intentionally public.
- Never grant to `service_role` from app migrations; that role bypasses RLS and is reserved for server-only contexts.
- If a Data API call returns `42501 permission denied for table`, the grant is missing.

## Key Files

- `PRODUCT_SPEC.md` - Full product specification
- `apps/web/src/app/` - Next.js App Router pages
- `packages/database/src/database.types.ts` - Supabase generated types
- `docs/DATABASE_BASICS.md` - Beginner's guide to the DB concepts used here (keys, RLS, triggers, NULL, migrations)
- `docs/DATABASE.md` - ER diagram, signup trigger flow, security layers (update when a migration changes the schema)

## JIRA Integration

Stories are tracked in JIRA (project key: KAN).
Script: `./scripts/create-jira-ticket.sh "Title" "Description" "Epic|Story|Task|Bug|Subtask|Feature" [PARENT-KEY]`

Credentials live in `.env.jira` at the repo root (gitignored). `JIRA_URL` must be
the **bare host** — the script prepends `https://` itself.

### ⚠️ Board reset — 2026-09-13

The Atlassian site was deactivated and reactivated, which **lost every issue**
(old KAN-16 … KAN-75). Numbering restarted from KAN-1, so old KAN references in
git history, branch names and PR titles **no longer resolve** — and new tickets
will eventually reuse those numbers with different meanings.

**This file and the git log are the system of record for anything before that
date.** Delivered scope was reconstructed from them into KAN-2 (epic, closed).
If JIRA is ever lost again, rebuild it from here.

## Development Workflow

1. Each epic is refined before building
2. Stories are built one at a time with user review
3. JIRA tickets created for each story
4. PR naming: `[KAN-X] Short description`

### How we work

- Juti builds; Claude explains, hands over the command or code, then checks the result.
- One step at a time. No step is done until the pick-up note below is updated.
- Every story has a JIRA ticket (KAN) before work starts.
- Design docs live in `docs/`; the reviewer summary lives on Confluence (repo wins if they differ).

### Pick up here

- 2026-10-24: KAN-21 (10.5) DB half done — `get_invite_preview()` migration
  pushed to remote (recorded in migration history); SQL tests 1–8 pass.
- 2026-11-14: KAN-21 page built at
  `apps/web/src/app/(auth)/invite/[token]/page.tsx` — all five states checked
  in the browser, plus one real end-to-end invite → signup → confirm →
  dashboard (skipped onboarding; link then shows "used"). Lint + tsc clean.
- 2026-12-13: KAN-21 merged to main (#54, #55, #56). Both `feat/KAN-21-*`
  branches are fully contained in main and can be deleted.
- 2026-12-17: `gh` installed and logged in (jbuican14). Plan below agreed.

### Plan (agreed 2026-12-17) — in order

1. **KAN-21 close-out** — ✅ done 2026-12-18 (PR #57)
   - [x] DB check (2026-12-17): invite accepted 2026-11-14 10:37 UTC; member
         is in the owner's household with role `member`; 0 orphan households;
         0 duplicate categories. 27 categories = 10 defaults + 17 the owner
         added. The invite path returns before `create_default_categories`.
   - [x] UI check (2026-12-17): invite no longer in the owner's pending list
   - [x] Branches: both `feat/KAN-21-*` were already auto-deleted on merge
         (the repo has "delete branch on merge" on); local refs pruned
   - [x] JIRA KAN-21 → Done (checked 2026-12-18)
   - [ ] Optional: delete `KAN-21-fix-triple-auth-check`. It's the pre-reset
         KAN-21 (PR #9, merged May 2026), with no commits that aren't in main
   - [x] Marked 10.5 done here and in `docs/HOUSEHOLD_SHARING_DESIGN.md`
2. **KAN-22 (10.4) members list and removal** — 🔨 now, branch
   `feat/KAN-22-members-removal`. Closes Epic 10.
   - [x] Decisions recorded (2026-12-20) in `docs/HOUSEHOLD_SHARING_DESIGN.md`
         10.4: fresh-signup household + onboarding; transactions stay; an
         unconfirmed member is deleted; no self-removal
   - [x] SQL tests written: `supabase/tests/remove_household_member.sql`
         (9 cases). They fail until the migration exists.
   - [x] Migration `20261220000001_remove_household_member.sql` applied to
         remote via the SQL editor; all 9 SQL test cases pass (2026-12-26)
   - [x] Recorded in remote migration history (2026-12-26): `supabase
         migration repair --status applied 20261220000001`. `migration list`
         now shows it in both Local and Remote
   - [x] Decision 6 (2026-12-26): everyone in the household sees the list,
         emails included; only Remove is owner-only
   - [x] SQL tests written: `supabase/tests/list_household_members.sql` (8 cases)
   - [x] Migration `20261226000001_list_household_members.sql` applied via the
         SQL editor; all 8 test cases pass (2026-12-26)
   - [x] `migration repair --status applied 20261226000001` (done by Juti
         2026-12-26; not re-checked, since `migration list` needs the DB password)
   - **Stopped here 2026-12-26.** Next: commit the list files, then step 5,
         the hook (`useHouseholdMembers`: list + remove, following
         `use-household-invites.ts`), then the Settings UI, then an e2e test.
   - [ ] Settings UI: members list + owner-only Remove (hook + component)
   - Repetition log (for the `/kan-closeout` skill):
     - Migration applied in the SQL editor → must also be recorded in history
       (`migration list`, then `migration repair --status applied <version>`).
       Same as KAN-21. The how was never written down until now.
     - Supabase SQL editor hides `RAISE NOTICE`: "Success. No rows returned"
       means the tests passed.
3. **Import Assistant** — first agent feature, on the `/import` page (Epic 15).
   It streams proposed transactions from pasted bank rows. A person approves,
   edits or rejects each one, and every step records who asked, what the agent
   proposed (and with which model), and who decided. Start with
   `docs/IMPORT_ASSISTANT_DESIGN.md` and a JIRA epic. Goal: learn agent skills
   (streaming, approval, audit trail, working in the open), not only ship.

### Later — automate what we repeat (do it by hand first)

Rule: do a workflow manually at least twice, then turn it into a skill or agent.

- **Skill `/kan-closeout`**: the close-out checklist above (DB checks, JIRA
  transition, pick-up note, branch cleanup). Candidate after KAN-22 close-out.
- **Review agent for migrations**: checks every new table follows the
  grant + RLS template and that SQL tests exist. Candidate after KAN-22.
- **Import Assistant itself** is the product agent (step 3).

- Previous next step (done): open the KAN-21 PR. KAN-26 stays parked.
- Confluence: Epic 10 design summary, linked from the header of
  `docs/HOUSEHOLD_SHARING_DESIGN.md`.
  - Parked: unmerged branches to resolve — see Confluence "Ledger — Unmerged branches to resolve (2026-10-01)".
- Parked: KAN-26 — transaction rows: payment method under the amount (option B,
  11px) + soft category icons. Mockup: https://claude.ai/artifact/9ew8UGNr2kWcrBFWMc2n6G

## Current Phase

Ticket numbers below are **post-reset** (see JIRA Integration above).

**Phase 1: Core MVP** — ✅ Complete (Epics 1–8)

**Phase 2: Engagement** — in progress

- ✅ Epic 9: Recurring Transactions
- ✅ Epic 11: Savings Goals
- ✅ Epic 12: Budget (Simple)
- ✅ Epic 13: Dashboard Enhanced
- 🔨 Epic 10: Household Sharing (KAN-17) — in progress
  - ✅ 10.1 Schema (KAN-18)
  - 🔨 10.2 Consume invite at signup (KAN-19) — built, SQL tests pass; migration
    applied to remote 2026-09-27
  - ✅ 10.3 Create and revoke invites (KAN-20) — built, SQL + unit + e2e tests pass;
    migration applied to remote 2026-09-27
  - ✅ 10.5 Invite landing page (KAN-21) — merged 2026-12-13 (#54–#56);
    end-to-end invite verified in the DB and UI 2026-12-17. Mockup + decision: https://claude.ai/artifact/2uZpGZhTiCRsHkigYthiSM
  - ⏳ 10.4 Members list and removal (KAN-22)
  - Design: `docs/HOUSEHOLD_SHARING_DESIGN.md` (reviewer summary on Confluence,
    linked from its header — the repo file wins if they disagree)
- ⏳ Epic 14: Feedback & Insights — not refined

**Maintenance-FY27Q1** (KAN-23) — backlog

- ⏳ Clean up orphaned households with no members (KAN-24)

All Phase 1 and completed Phase 2 work is recorded under **KAN-2** (closed epic).

### Open defects

- **KAN-1** — any signed-in user can reach `/reset-password` without
  re-authenticating. Accepted for MVP; see `docs/PASSWORD_RESET_SECURITY.md`.

### Auth notes

Email + Google OAuth are both live. Identity linking merges a Google sign-in
into an existing password account when the email matches and is verified —
which depends on `mailer_autoconfirm` staying **false**. See
`docs/AUTH_PATTERNS.md` — which is only on the unmerged
`feat/google-oauth-shared-handler` branch (commit `6caed9b`) until that merges.

## UX Principles

1. Speed over completeness - log expense in <60 seconds
2. Progressive disclosure - simple first, complexity when needed
3. Empty states are first impressions
4. Feedback builds habits
5. Polish signals quality (optimistic UI, skeletons, undo)
