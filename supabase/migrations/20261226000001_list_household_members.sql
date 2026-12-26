-- List household members (Epic 10.4, KAN-22).
--
-- Decision 6 in docs/HOUSEHOLD_SHARING_DESIGN.md: everyone in the household
-- sees the list, emails included. Only removal is owner-only.
--
-- SECURITY DEFINER because email and confirmation live in auth.users, which
-- the client can't read. Scoped to the caller's household, so nothing outside
-- it is ever returned.
--
-- Status uses the same derived lifecycle as 10.3 (no state column):
--   ACTIVE   email confirmed
--   PENDING  unconfirmed, claimed < 7 days ago (claim time = profiles.created_at)
--   EXPIRED  unconfirmed, claimed >= 7 days ago

CREATE OR REPLACE FUNCTION list_household_members()
RETURNS TABLE (
    id           UUID,
    display_name TEXT,
    email        TEXT,
    role         TEXT,
    status       TEXT,
    joined_at    TIMESTAMPTZ
) AS $$
    SELECT
        p.id,
        p.display_name,
        u.email::TEXT,
        p.role,
        CASE
            WHEN u.email_confirmed_at IS NOT NULL               THEN 'ACTIVE'
            WHEN p.created_at > NOW() - INTERVAL '7 days'       THEN 'PENDING'
            ELSE                                                     'EXPIRED'
        END,
        p.created_at
    FROM profiles p

     JOIN auth.users u ON u.id = p.id
    WHERE p.household_id = get_user_household_id()
    ORDER BY (p.role = 'owner') DESC, p.created_at, p.id;
$$ LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, auth;

REVOKE EXECUTE ON FUNCTION list_household_members() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION list_household_members() TO authenticated;

COMMENT ON FUNCTION list_household_members() IS
    'Members of the caller''s household with email, role and derived status (ACTIVE/PENDING/EXPIRED). Any member may call it. SECURITY DEFINER + search_path pinned.';