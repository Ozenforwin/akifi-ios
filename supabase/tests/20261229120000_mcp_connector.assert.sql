-- Dry run: begin; <migration>; <this file>; rollback;
do $$
declare
    v_user uuid := gen_random_uuid();
    v_plain jsonb;
    v_out jsonb;
begin
    -- An ordinary sign-in is returned as it came.
    v_plain := jsonb_build_object('user_id', v_user, 'authentication_method', 'password',
        'claims', jsonb_build_object('sub', v_user, 'role', 'authenticated', 'email', 'a@b.c'));
    if public.oauth_token_hook(v_plain) is distinct from v_plain then
        raise exception 'ASSERT FAILED: the hook changed an ordinary token';
    end if;

    -- A connector's token names nobody and has no usable role.
    v_out := public.oauth_token_hook(v_plain || jsonb_build_object('client_id', gen_random_uuid())) -> 'claims';
    if v_out ->> 'role' <> 'mcp_client' or v_out ->> 'sub' = v_user::text
       or v_out ->> 'mcp_user' <> v_user::text or v_out ->> 'email' <> '' then
        raise exception 'ASSERT FAILED: connector claims %', v_out;
    end if;
    -- The same when the id is only among the claims.
    v_out := public.oauth_token_hook(jsonb_set(v_plain, '{claims,client_id}', '"x"')) -> 'claims';
    if v_out ->> 'role' <> 'mcp_client' then raise exception 'ASSERT FAILED: client_id in claims ignored'; end if;

    if pg_has_role('authenticator', 'mcp_client', 'member') then
        raise exception 'ASSERT FAILED: PostgREST can assume mcp_client';
    end if;
    if has_function_privilege('authenticated', 'public.mcp_quota_take(uuid,integer,integer)', 'execute')
       or has_function_privilege('authenticated', 'public.oauth_token_hook(jsonb)', 'execute')
       or has_table_privilege('authenticated', 'public.mcp_usage', 'select') then
        raise exception 'ASSERT FAILED: clients can reach connector internals';
    end if;

    insert into auth.users (id, email) values (v_user, v_user || '@assert.local');
    if not public.mcp_quota_take(v_user, 2, 3) or not public.mcp_quota_take(v_user, 2, 3) then
        raise exception 'ASSERT FAILED: calls inside the limit refused';
    end if;
    if public.mcp_quota_take(v_user, 2, 3) then raise exception 'ASSERT FAILED: minute limit'; end if;
    update public.mcp_usage set minute = minute - interval '1 minute' where user_id = v_user;
    if not public.mcp_quota_take(v_user, 2, 3) then raise exception 'ASSERT FAILED: new minute refused'; end if;
    if public.mcp_quota_take(v_user, 9, 3) then raise exception 'ASSERT FAILED: day limit'; end if;
end $$;
