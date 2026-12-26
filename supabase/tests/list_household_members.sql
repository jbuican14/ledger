-- Exercises list_household_members() (Epic 10.4, KAN-22).
--
-- Run in the Supabase SQL editor after applying the migration. Everything is
-- ROLLED BACK. The editor hides RAISE NOTICE: "Success. No rows returned"
-- means every case passed; a failure raises an error naming its case.
--
-- Decision 6 in docs/HOUSEHOLD_SHARING_DESIGN.md (10.4): everyone in the
-- household sees the list, emails included.

BEGIN;

DO $$
DECLARE
    owner_id    UUID := gen_random_uuid();
    active_id   UUID := gen_random_uuid();
    pending_id  UUID := gen_random_uuid();
    expired_id  UUID := gen_random_uuid();
    outsider_id UUID := gen_random_uuid();
    hh          UUID;
    r           RECORD;
    n           INT;
    first_id    UUID;
BEGIN
    -- ---------- Setup: owner + three invitees in different states ----------
    INSERT INTO auth.users (id, email, email_confirmed_at)
    VALUES (owner_id, 'owner@test.local', NOW());
    SELECT household_id INTO hh FROM profiles WHERE id = owner_id;

    INSERT INTO household_invites (household_id, email, invited_by)
    VALUES (hh, 'active@test.local', owner_id),
           (hh, 'pending@test.local', owner_id),
           (hh, 'expired@test.local', owner_id);

    INSERT INTO auth.users (id, email, email_confirmed_at)
    VALUES (active_id, 'active@test.local', NOW());
    INSERT INTO auth.users (id, email) VALUES (pending_id, 'pending@test.local');
    INSERT INTO auth.users (id, email) VALUES (expired_id, 'expired@test.local');
    -- Claim time is profiles.created_at (same rule as 10.3).
    UPDATE profiles SET created_at = NOW() - INTERVAL '8 days' WHERE id = expired_id;

    INSERT INTO auth.users (id, email, email_confirmed_at)
    VALUES (outsider_id, 'outsider@test.local', NOW());

    -- ---------- Case 1: owner sees all four, with email, role and status ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', owner_id)::text, true);
    SELECT count(*) INTO n FROM list_household_members();
    ASSERT n = 4, format('case 1: expected 4 members, got %s', n);

    SELECT * INTO r FROM list_household_members() WHERE id = owner_id;
    ASSERT r.email = 'owner@test.local' AND r.role = 'owner' AND r.status = 'ACTIVE',
        format('case 1: owner row wrong (%s, %s, %s)', r.email, r.role, r.status);
    ASSERT r.joined_at IS NOT NULL, 'case 1: joined_at missing';

    -- ---------- Case 2: status is derived correctly ----------
    SELECT * INTO r FROM list_household_members() WHERE id = active_id;
    ASSERT r.status = 'ACTIVE' AND r.role = 'member',
        format('case 2: active row wrong (%s, %s)', r.role, r.status);
    SELECT * INTO r FROM list_household_members() WHERE id = pending_id;
    ASSERT r.status = 'PENDING', format('case 2: pending shows as %s', r.status);
    SELECT * INTO r FROM list_household_members() WHERE id = expired_id;
    ASSERT r.status = 'EXPIRED', format('case 2: expired shows as %s', r.status);

    -- ---------- Case 3: owner is listed first ----------
    SELECT id INTO first_id FROM list_household_members() LIMIT 1;
    ASSERT first_id = owner_id, 'case 3: owner should be listed first';

    -- ---------- Case 4: outsider never appears ----------
    ASSERT NOT EXISTS (SELECT 1 FROM list_household_members() WHERE id = outsider_id),
        'case 4: outsider listed in another household';

    -- ---------- Case 5: a member (not owner) sees the same list, emails included ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', active_id)::text, true);
    SELECT count(*) INTO n FROM list_household_members();
    ASSERT n = 4, format('case 5: member sees %s members, expected 4', n);
    SELECT * INTO r FROM list_household_members() WHERE id = owner_id;
    ASSERT r.email = 'owner@test.local', 'case 5: member should see the owner''s email';

    -- ---------- Case 6: outsider sees only themselves ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', outsider_id)::text, true);
    SELECT count(*) INTO n FROM list_household_members();
    ASSERT n = 1, format('case 6: outsider sees %s members, expected 1', n);

    -- ---------- Case 7: a removed member drops off the list ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', owner_id)::text, true);
    PERFORM remove_household_member(active_id);
    ASSERT NOT EXISTS (SELECT 1 FROM list_household_members() WHERE id = active_id),
        'case 7: removed member still listed';
    SELECT count(*) INTO n FROM list_household_members();
    ASSERT n = 3, format('case 7: expected 3 members after removal, got %s', n);

    -- ---------- Case 8: signed-out visitor can't call it. Must be last ----------
    SET LOCAL ROLE anon;
    BEGIN
        PERFORM list_household_members();
        RAISE EXCEPTION 'case 8: anon was allowed to call it';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RESET ROLE;

    RAISE NOTICE 'All list_household_members() cases passed';
END $$;

ROLLBACK;
