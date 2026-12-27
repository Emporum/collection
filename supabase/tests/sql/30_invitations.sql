-- Invitation lifecycle. Tokens are SHA-256 hashes computed outside the database; the DB never sees a raw token.
create function t.h(n int) returns text language sql immutable as $$ select encode(sha256(convert_to('raw-token-' || n, 'UTF8')), 'hex') $$;
grant execute on function t.h(int) to authenticated, anon, service_role;

set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare sp uuid; inv jsonb; inv2 jsonb; begin
  sp := create_salesperson('Nina New'); perform t.put('SPN', sp::text);
  perform t.err(format('select create_invitation(%L, ''not-an-email'', %L)', sp, t.h(1)), 'INVALID_EMAIL', 'invalid email rejected');
  perform t.err(format('select create_invitation(%L, ''nina@a.test'', ''abc'')', sp), 'INVALID_TOKEN', 'malformed token hash rejected');
  perform t.err(format('select create_invitation(%L, ''ownera@a.test'', %L)', sp, t.h(1)), 'EMAIL_IN_USE', 'an existing owner account cannot be invited as a salesperson');
  perform t.err(format('select create_invitation(%L, ''S1@A.test'', %L)', sp, t.h(1)), 'EMAIL_IN_USE', 'email of an existing salesperson account is refused (case-insensitive)');
  inv := create_invitation(sp, '  Nina@A.Test ', t.h(1));
  perform t.ok(inv->>'email' = 'nina@a.test' and (inv->>'expires_at')::timestamptz between now() + interval '6 days 23 hours' and now() + interval '7 days 1 hour', 'email normalized; expiry is 7 days');
  perform t.ok((t.stored_hash((inv->>'invitation_id')::uuid) = t.h(1)), 'only the hash is stored');
  -- another salesperson cannot be invited to the same pending email
  perform t.err(format('select create_invitation(%L, ''nina@a.test'', %L)', 'a3000000-0000-0000-0000-000000000002', t.h(9)), 'ALREADY_HAS_ACCOUNT', 'a salesperson who already has an account cannot be invited again');
  -- resend
  inv2 := create_invitation(sp, 'nina@a.test', t.h(2));
  perform t.ok((inv2->>'resent')::boolean, 'resend flagged');
  perform t.ok((select status from salesperson_invitations where id = t.inv(t.h(1))) = 'revoked' and (select status from salesperson_invitations where id = t.inv(t.h(2))) = 'pending', 'resend revokes the previous token, preserves it as history');
  perform t.ok((select count(*) from salesperson_invitations where salesperson_id = sp) = 2, 'invitation history preserved');
  perform t.err(format('select create_invitation(%L, ''nina@a.test'', %L)', 'b3000000-0000-0000-0000-000000000001', t.h(3)), 'SALESPERSON_NOT_FOUND', 'cannot invite another business''s salesperson');
end $$;
-- A second salesperson record to test email collisions
do $$ declare sp2 uuid; begin
  sp2 := create_salesperson('Other Person'); perform t.put('SPO', sp2::text);
  perform t.err(format('select create_invitation(%L, ''nina@a.test'', %L)', sp2, t.h(4)), 'EMAIL_IN_USE', 'same email cannot have two pending invitations');
end $$;
select t.claim('b1000000-0000-0000-0000-000000000001');
do $$ declare spb uuid; begin spb := create_salesperson('Bob NoAccount');
  perform t.err(format('select create_invitation(%L, ''nina@a.test'', %L)', spb, t.h(5)), 'EMAIL_IN_USE', 'one email cannot belong to two businesses (pending elsewhere)'); end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select create_invitation(%L, ''x@a.test'', %L)', t.get('SPN'), t.h(6)), 'NOT_AUTHORIZED', 'salesperson cannot invite');
  perform t.err(format('select revoke_invitation(%L)', gen_random_uuid()), 'NOT_AUTHORIZED', 'salesperson cannot revoke invitations');
end $$;
reset role;

-- Client roles cannot touch the acceptance functions.
set role authenticated;
do $$ begin
  perform t.err(format('select accept_invitation(%L, gen_random_uuid(), gen_random_uuid())', t.h(2)), 'permission denied', 'authenticated cannot call accept_invitation');
  perform t.err(format('select claim_invitation(%L)', t.h(2)), 'permission denied', 'authenticated cannot call claim_invitation');
  perform t.err(format('select invitation_lookup(%L)', t.h(2)), 'permission denied', 'authenticated cannot call invitation_lookup');
end $$;
reset role; set role anon;
do $$ begin
  perform t.err(format('select accept_invitation(%L, gen_random_uuid(), gen_random_uuid())', t.h(2)), 'permission denied', 'anon cannot call accept_invitation');
  perform t.err(format('select claim_invitation(%L)', t.h(2)), 'permission denied', 'anon cannot call claim_invitation');
  perform t.err(format('select invitation_lookup(%L)', t.h(2)), 'permission denied', 'anon cannot call invitation_lookup');
end $$;
reset role;

-- Server-side acceptance (service role).
set role service_role;
do $$ declare r jsonb; ghost uuid := gen_random_uuid(); begin
  perform t.ok((invitation_lookup(t.h(1))->>'code') = 'REVOKED', 'old (resent) link is dead');
  perform t.ok((invitation_lookup(t.h(2))->>'valid')::boolean, 'new link is valid');
  perform t.ok((invitation_lookup(t.h(777))->>'code') = 'INVALID', 'unknown token is invalid');
  perform t.err(format('select accept_invitation(%L, %L, %L)', t.h(1), ghost, ghost), 'INVITATION_REVOKED', 'revoked invitation cannot be accepted');
  perform t.ok((claim_invitation(t.h(1))->>'code') = 'REVOKED', 'revoked invitation cannot be claimed');
end $$;
reset role;
-- Simulate Supabase Auth creating users (done by the server with the service-role key).
-- Users created by the invitation flow carry app_metadata.collection_invitation = <invitation id>.
insert into auth.users(id, email, raw_app_meta_data) values
  ('c0000000-0000-0000-0000-000000000001', 'wrong@a.test', jsonb_build_object('collection_invitation', (select id::text from salesperson_invitations where id = t.inv(t.h(2))))),
  ('c0000000-0000-0000-0000-000000000002', 'nina@a.test', jsonb_build_object('collection_invitation', (select id::text from salesperson_invitations where id = t.inv(t.h(2)))));
set role service_role;
do $$ declare r jsonb; c jsonb; n uuid; begin
  c := claim_invitation(t.h(2)); perform t.ok((c->>'ok')::boolean, 'valid invitation can be claimed'); n := (c->>'nonce')::uuid;
  perform t.err(format('select accept_invitation(%L, %L, %L)', t.h(2), 'c0000000-0000-0000-0000-000000000001', n), 'EMAIL_MISMATCH', 'wrong email cannot accept');
  perform t.err(format('select accept_invitation(%L, %L, %L)', t.h(2), 'a2000000-0000-0000-0000-000000000001', n), 'EMAIL_MISMATCH', 'an existing user with a different email cannot take the invitation');
  r := accept_invitation(t.h(2), 'c0000000-0000-0000-0000-000000000002', n);
  perform t.ok((r->>'ok')::boolean, 'valid acceptance succeeds');
  perform t.err(format('select accept_invitation(%L, %L, %L)', t.h(2), 'c0000000-0000-0000-0000-000000000002', n), 'INVITATION_ALREADY_ACCEPTED', 'an invitation can be accepted only once');
  perform t.ok((invitation_lookup(t.h(2))->>'code') = 'ACCEPTED', 'accepted link no longer valid');
end $$;
reset role;
do $$ begin
  perform t.ok((select role = 'salesperson' and salesperson_id = t.get('SPN')::uuid and business_id = 'a0000000-0000-0000-0000-000000000001' and active from profiles where user_id = 'c0000000-0000-0000-0000-000000000002'), 'profile created server-side with the right role, business, salesperson');
  perform t.ok(exists (select 1 from audit_logs where action = 'invitation_accepted' and user_id = 'c0000000-0000-0000-0000-000000000002' and actor_role = 'salesperson'), 'acceptance audited with the new user as actor');
end $$;
set role authenticated;
select t.claim('c0000000-0000-0000-0000-000000000002');
do $$ begin
  perform t.ok((whoami()->>'role') = 'salesperson' and (whoami()->>'active')::boolean, 'new salesperson authenticates into the salesperson role');
  perform t.ok((select count(*) from sp_my_bills()) = 0, 'new salesperson has no assigned bills yet');
end $$;
reset role;

-- Expiry
set role authenticated; select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin perform create_invitation(t.get('SPO')::uuid, 'other@a.test', t.h(10)); end $$;
reset role;
update salesperson_invitations set expires_at = now() - interval '1 minute' where id = t.inv(t.h(10));
set role service_role;
do $$ declare r jsonb; begin
  perform t.ok((invitation_lookup(t.h(10))->>'code') = 'EXPIRED', 'expired invitation shows as expired');
  r := accept_invitation(t.h(10), gen_random_uuid(), gen_random_uuid());
  perform t.ok(not (r->>'ok')::boolean and r->>'code' = 'INVITATION_EXPIRED', 'expired invitation cannot be accepted');
end $$;
reset role;
do $$ begin perform t.ok((select status from salesperson_invitations where id = t.inv(t.h(10))) = 'expired', 'expiry recorded');
  perform t.ok(exists (select 1 from audit_logs where action = 'invitation_expired' and actor_role = 'system'), 'expiry audited'); end $$;
-- Re-invite after expiry works and the expired row stays as history
set role authenticated; select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform create_invitation(t.get('SPO')::uuid, 'other@a.test', t.h(11));
  perform t.ok((select count(*) from salesperson_invitations where salesperson_id = t.get('SPO')::uuid) = 2, 'new invitation after expiry; old one preserved');
  -- revoke, then deactivate-revokes
  perform revoke_invitation((select id from salesperson_invitations where id = t.inv(t.h(11))), 'changed my mind');
  perform t.err(format('select revoke_invitation(%L)', (select id from salesperson_invitations where id = t.inv(t.h(11)))), 'INVITATION_NOT_PENDING', 'cannot revoke twice');
  perform create_invitation(t.get('SPO')::uuid, 'other@a.test', t.h(12));
  perform deactivate_salesperson(t.get('SPO')::uuid, 'no longer needed');
  perform t.ok((select status from salesperson_invitations where id = t.inv(t.h(12))) = 'revoked', 'deactivation revokes the pending invitation');
  perform t.err(format('select create_invitation(%L, ''other@a.test'', %L)', t.get('SPO'), t.h(13)), 'SALESPERSON_INACTIVE', 'cannot invite a deactivated salesperson');
end $$;
reset role; set role service_role;
do $$ begin perform t.err(format('select accept_invitation(%L, gen_random_uuid(), gen_random_uuid())', t.h(12)), 'INVITATION_REVOKED', 'deactivated salesperson''s invitation cannot be accepted'); end $$;
reset role;

-- find_auth_user: server-only helper used to finish a half-completed acceptance safely
set role authenticated;
do $$ begin perform t.err($q$select find_auth_user('ownera@a.test')$q$, 'permission denied', 'authenticated cannot call find_auth_user'); end $$;
reset role; set role anon;
do $$ begin perform t.err($q$select find_auth_user('ownera@a.test')$q$, 'permission denied', 'anon cannot call find_auth_user'); end $$;
reset role; set role service_role;
do $$ begin
  perform t.ok((find_auth_user('OwnerA@a.test')->>'has_profile')::boolean, 'existing account with a role is flagged has_profile (the page refuses to touch it)');
  perform t.ok(find_auth_user('nobody@nowhere.test') = 'null'::jsonb, 'unknown email -> null');
end $$;
reset role;
insert into auth.users(id, email) values ('c0000000-0000-0000-0000-0000000000a1', 'orphan@a.test');
set role service_role;
do $$ begin perform t.ok(not (find_auth_user('orphan@a.test')->>'has_profile')::boolean, 'orphan Auth user (failed earlier acceptance) has no profile and can be reused'); end $$;
reset role;
