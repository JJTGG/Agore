-- SEC-16: guard against concurrent signup attestation requests overwriting
-- an already recorded age-assurance record. Age transitions are derived
-- from the stored transition date. Administrative age correction requires
-- a separate, explicitly reviewed workflow; this migration adds none.
CREATE FUNCTION private.agore_preserve_age_assurance()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog
AS $function$
BEGIN
  IF coalesce(OLD.raw_app_meta_data, '{}'::jsonb) ? 'agore_age_assurance'
     AND OLD.raw_app_meta_data->'agore_age_assurance'
       IS DISTINCT FROM NEW.raw_app_meta_data->'agore_age_assurance'
  THEN
    RAISE EXCEPTION 'AGORE_AGE_ASSURANCE_IMMUTABLE' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$function$;
REVOKE ALL ON FUNCTION private.agore_preserve_age_assurance() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER agore_preserve_age_assurance BEFORE UPDATE OF raw_app_meta_data ON auth.users
FOR EACH ROW EXECUTE FUNCTION private.agore_preserve_age_assurance();
