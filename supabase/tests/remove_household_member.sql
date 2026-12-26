-- Exercises remove_household_member() (Epic 10.4, KAN-22).
--
-- Run in the Supabase SQL editor after applying the KAN-22 migration.
-- Everything is ROLLED BACK.
--
-- Decisions under test: docs/HOUSEHOLD_SHARING_DESIGN.md, 10.4 "Decisions".
-- auth.uid() reads the JWT claims setting, so set_config('request.jwt.claims')
-- is how we "sign in" as a given user inside the test.

BEGIN;

DO $$
DECLARE
    owner_id    UUID := gen_random_uuid();
    active_id   UUID := gen_random_uuid();   -- confirmed member
    pending_id  UUID := gen_random_uuid();   -- claimed invite, never confirmed
    outsider_id UUID := gen_random_uuid();   -- has their own household
    hh          UUID;
    new_hh      UUID;
    outsider_hh UUID;
    tx_id       UUID;
    n           INT;
    n_before    INT;
    msg         TEXT;
BEGIN
    -- ---------- Setup ----------
    -- Owner signs up → own household with defaults.
    INSERT INTO auth.users (id, email, email_confirmed_at)
    VALUES (owner_id, 'owner@test.local', NOW());
    SELECT household_id INTO hh FROM profiles WHERE id = owner_id;

    -- Two invites, both claimed. Only `active` confirms their email.
    INSERT INTO household_invites (household_id, email, invited_by)
    VALUES (hh, 'active@test.local', owner_id),
           (hh, 'pending@test.local', owner_id);
    INSERT INTO auth.users (id, email, email_confirmed_at)
    VALUES (active_id, 'active@test.local', NOW());
    INSERT INTO auth.users (id, email) VALUES (pending_id, 'pending@test.local');
    ASSERT (SELECT count(*) FROM profiles WHERE household_id = hh) = 3,
        'setup: both invitees should have joined';

    -- Someone in an unrelated household.
    INSERT INTO auth.users (id, email, email_confirmed_at)
    VALUES (outsider_id, 'outsider@test.local', NOW());
    SELECT household_id INTO outsider_hh FROM profiles WHERE id = outsider_id;

    -- The active member has added a transaction to the shared household.
    INSERT INTO transactions (household_id, user_id, amount, description)
    VALUES (hh, active_id, -12.50, 'Shared lunch')
    RETURNING id INTO tx_id;

    -- ---------- Case 1: member (non-owner) → 42501, nothing changes ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', active_id)::text, true);
    BEGIN
        PERFORM remove_household_member(pending_id);
        RAISE EXCEPTION 'case 1: member was allowed to remove someone';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    ASSERT (SELECT household_id FROM profiles WHERE id = pending_id) = hh,
        'case 1: pending member was moved anyway';

    -- Everything from here runs as the owner.
    PERFORM set_config('request.jwt.claims', json_build_object('sub', owner_id)::text, true);

    -- ---------- Case 2: owner removes self → refused (also the last owner) ----------
    BEGIN
        PERFORM remove_household_member(owner_id);
        RAISE EXCEPTION 'case 2: owner was allowed to remove themselves';
    EXCEPTION WHEN raise_exception THEN
        GET STACKED DIAGNOSTICS msg = MESSAGE_TEXT;
        ASSERT msg = 'You can''t remove yourself', format('case 2: wrong error (%s)', msg);
    END;
    ASSERT (SELECT role FROM profiles WHERE id = owner_id) = 'owner'
       AND (SELECT household_id FROM profiles WHERE id = owner_id) = hh,
        'case 2: owner changed';

    -- ---------- Case 3: someone in another household → P0002, untouched ----------
    BEGIN
        PERFORM remove_household_member(outsider_id);
        RAISE EXCEPTION 'case 3: removed someone from another household';
    EXCEPTION WHEN no_data_found THEN
        GET STACKED DIAGNOSTICS msg = MESSAGE_TEXT;
        ASSERT msg = 'That person isn''t in your household', format('case 3: wrong error (%s)', msg);
    END;
    ASSERT (SELECT household_id FROM profiles WHERE id = outsider_id) = outsider_hh,
        'case 3: outsider was moved';

    -- ---------- Case 4: unknown id → P0002 ----------
    BEGIN
        PERFORM remove_household_member(gen_random_uuid());
        RAISE EXCEPTION 'case 4: unknown id did not raise';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;

    -- ---------- Case 5: remove ACTIVE member → fresh household of their own ----------
    PERFORM remove_household_member(active_id);

    SELECT household_id INTO new_hh FROM profiles WHERE id = active_id;
    ASSERT new_hh IS NOT NULL AND new_hh <> hh, 'case 5: member still in old household';
    ASSERT new_hh <> outsider_hh, 'case 5: member put in someone else''s household';
    ASSERT (SELECT role FROM profiles WHERE id = active_id) = 'owner',
        'case 5: should own their new household';
    ASSERT (SELECT onboarding_completed FROM profiles WHERE id = active_id) = FALSE,
        'case 5: onboarding should run again';
    SELECT count(*) INTO n FROM categories WHERE household_id = new_hh;
    ASSERT n = 10, format('case 5: expected 10 default categories, got %s', n);
    SELECT count(*) INTO n FROM payment_methods WHERE household_id = new_hh;
    ASSERT n = 3, format('case 5: expected 3 default payment methods, got %s', n);
    SELECT count(*) INTO n FROM transactions WHERE household_id = new_hh;
    ASSERT n = 0, 'case 5: new household should have no transactions';

    -- Decision 2: their transaction stays with the household, still attributed.
    ASSERT (SELECT household_id FROM transactions WHERE id = tx_id) = hh
       AND (SELECT user_id      FROM transactions WHERE id = tx_id) = active_id,
        'case 5: transaction moved or lost its author';
    ASSERT EXISTS (SELECT 1 FROM auth.users WHERE id = active_id),
        'case 5: account was deleted';

    -- ---------- Case 6: removing them again → P0002 (no longer in household) ----------
    BEGIN
        PERFORM remove_household_member(active_id);
        RAISE EXCEPTION 'case 6: second removal did not raise';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;
    ASSERT (SELECT household_id FROM profiles WHERE id = active_id) = new_hh,
        'case 6: second call moved them again';

    -- ---------- Case 7: remove PENDING member → auth user deleted, no household ----------
    SELECT count(*) INTO n_before FROM households;
    PERFORM remove_household_member(pending_id);
    ASSERT NOT EXISTS (SELECT 1 FROM auth.users WHERE id = pending_id),
        'case 7: unconfirmed user not deleted';
    ASSERT NOT EXISTS (SELECT 1 FROM profiles WHERE id = pending_id),
        'case 7: unconfirmed profile not deleted';
    SELECT count(*) INTO n FROM households;
    ASSERT n = n_before, 'case 7: a household was created for an unconfirmed user';
    ASSERT EXISTS (SELECT 1 FROM household_invites
                   WHERE household_id = hh AND email = 'pending@test.local'),
        'case 7: accepted invite row should stay as history';

    -- ---------- Cases 8–9 run as the real client role so RLS and grants apply ----------

    -- Case 8: owner can't demote themselves directly (role has no UPDATE grant).
    SET LOCAL ROLE authenticated;
    BEGIN
        UPDATE profiles SET role = 'member' WHERE id = owner_id;
        RAISE EXCEPTION 'case 8: role was writable from the client';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RESET ROLE;

    -- Case 9: the removed member can no longer see the old household's data,
    -- and can see their new household's defaults. Must be last.
    PERFORM set_config('request.jwt.claims', json_build_object('sub', active_id)::text, true);
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO n FROM transactions WHERE household_id = hh;
    ASSERT n = 0, format('case 9: removed member still sees %s old transactions', n);
    SELECT count(*) INTO n FROM profiles WHERE household_id = hh;
    ASSERT n = 0, 'case 9: removed member still sees old household members';
    SELECT count(*) INTO n FROM categories;
    ASSERT n = 10, format('case 9: expected to see 10 own categories, got %s', n);
    RESET ROLE;

    RAISE NOTICE 'All remove_household_member() cases passed';
END $$;

ROLLBACK;
