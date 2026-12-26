-- Remove a household member (Epic 10.4, KAN-22).
--
-- Decisions: docs/HOUSEHOLD_SHARING_DESIGN.md, 10.4 "Decisions" (2026-12-20).
--   Confirmed member   → moved to a fresh household of their own (defaults +
--                        onboarding again). Their transactions stay behind,
--                        still attributed via user_id.
--   Unconfirmed member → auth user deleted (same rule as EXPIRED in 10.3).
--   Self-removal       → refused. That is "Leave household" (spec 10.7). It
--                        also means the last owner can never be removed.
--
-- SECURITY DEFINER because it writes profiles.household_id and role (no
-- client grant since 10.1) and may delete from auth.users.
CREATE OR REPLACE FUNCTION remove_household_member(p_member_id UUID)
RETURNS VOID AS $$
DECLARE
    v_household_id   UUID := get_user_household_id();
    v_confirmed_at   TIMESTAMPTZ;
    v_new_household  UUID;
BEGIN
    IF NOT is_household_owner() THEN
        RAISE EXCEPTION 'Only the household owner can remove members'
            USING ERRCODE = '42501';
    END IF;

    IF p_member_id = auth.uid() THEN
        RAISE EXCEPTION 'You can''t remove yourself'
            USING ERRCODE = 'P0001';
    END IF;

 -- Only people in the CALLER'S household. Lock the row so two removals
    -- of the same person can't both run.
    SELECT u.email_confirmed_at
    INTO v_confirmed_at
    FROM profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE p.id = p_member_id
      AND p.household_id = v_household_id
    FOR UPDATE OF p;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'That person isn''t in your household'
            USING ERRCODE = 'P0002';
    END IF;

    -- Unconfirmed: never signed in, so no data to keep. Cascades to profiles.
    IF v_confirmed_at IS NULL THEN
        DELETE FROM auth.users WHERE id = p_member_id;
        RETURN;
    END IF;
-- Confirmed: a fresh-signup household, owned by them.
    INSERT INTO households (name)
    VALUES ('My Finances')
    RETURNING id INTO v_new_household;

    UPDATE profiles
    SET household_id         = v_new_household,
        role                 = 'owner',
        onboarding_completed = FALSE
    WHERE id = p_member_id;

    PERFORM create_default_categories(v_new_household);
    PERFORM create_default_payment_methods(v_new_household);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, auth;

REVOKE EXECUTE ON FUNCTION remove_household_member(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION remove_household_member(UUID) TO authenticated;

COMMENT ON FUNCTION remove_household_member(UUID) IS
    'Owner-only. Moves a confirmed member to a fresh household of their own (defaults + onboarding); deletes an unconfirmed one. Refuses self-removal. SECURITY DEFINER + search_path pinned.';