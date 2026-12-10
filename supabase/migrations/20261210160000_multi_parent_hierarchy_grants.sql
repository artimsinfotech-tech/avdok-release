-- Fix for 20261210150000_multi_parent_hierarchy: the normalise triggers run
-- as the calling user (SECURITY INVOKER) and call app.normalize_parent_ids,
-- whose EXECUTE had been revoked from PUBLIC, so every employee / designation
-- save from the app failed with "permission denied for function
-- normalize_parent_ids" (42501).
--
-- normalize_parent_ids is a pure, immutable list clean-up (no table access),
-- so it is safe for app users to execute. The check functions stay
-- owner-only: they are SECURITY DEFINER and only ever fired by triggers.

grant execute on function app.normalize_parent_ids(uuid[], uuid)
  to authenticated, service_role;
