-- Ko-fi email auto-link: a finished, unclaimed Ko-fi row whose donor_email matches a
-- confirmed auth.users.email is attributed automatically, so the grant trigger fires.

-- Insert path: fill user_id BEFORE the AFTER grant trigger runs in the same statement.
CREATE OR REPLACE FUNCTION public.auto_link_kofi_payment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.user_id IS NULL
     AND NEW.provider = 'kofi'
     AND NEW.status = 'finished'
     AND NEW.donor_email IS NOT NULL THEN
    SELECT u.id INTO NEW.user_id
    FROM auth.users u
    WHERE lower(u.email) = lower(NEW.donor_email)
      AND u.email_confirmed_at IS NOT NULL
    LIMIT 1;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS supporter_payments_auto_link_kofi ON public.supporter_payments;
CREATE TRIGGER supporter_payments_auto_link_kofi
  BEFORE INSERT ON public.supporter_payments
  FOR EACH ROW EXECUTE FUNCTION public.auto_link_kofi_payment();

-- Confirmation path: confirming an email later claims rows already recorded unclaimed.
-- Idempotent via user_id IS NULL; the grant trigger then grants in the same transaction.
CREATE OR REPLACE FUNCTION public.link_kofi_payments_on_email_confirm()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.email_confirmed_at IS NOT NULL AND NEW.email IS NOT NULL THEN
    UPDATE public.supporter_payments
    SET user_id = NEW.id
    WHERE provider = 'kofi'
      AND status = 'finished'
      AND user_id IS NULL
      AND donor_email IS NOT NULL
      AND lower(donor_email) = lower(NEW.email);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS auth_users_link_kofi_payments ON auth.users;
CREATE TRIGGER auth_users_link_kofi_payments
  AFTER INSERT OR UPDATE OF email, email_confirmed_at ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.link_kofi_payments_on_email_confirm();

-- One-time backfill for rows and confirmed emails that already exist.
UPDATE public.supporter_payments sp
SET user_id = u.id
FROM auth.users u
WHERE sp.provider = 'kofi'
  AND sp.status = 'finished'
  AND sp.user_id IS NULL
  AND sp.donor_email IS NOT NULL
  AND lower(sp.donor_email) = lower(u.email)
  AND u.email_confirmed_at IS NOT NULL;

-- Hardening: trigger functions must not be RPC-executable (triggers fire regardless of EXECUTE).
REVOKE ALL ON FUNCTION public.auto_link_kofi_payment() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.link_kofi_payments_on_email_confirm() FROM PUBLIC, anon, authenticated;
