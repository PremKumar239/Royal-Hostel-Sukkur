-- Allow deleting a student at any time, including after month close
-- (closed-month triggers currently block CASCADE on fee_records / admission_fees).

CREATE OR REPLACE FUNCTION allow_closed_month_override()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  SELECT coalesce(current_setting('app.bypass_closed_month', true), '') = 'true';
$$;

CREATE OR REPLACE FUNCTION assert_month_open_for_date(p_hostel_id uuid, p_date date)
RETURNS void
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF allow_closed_month_override() THEN
    RETURN;
  END IF;
  IF is_hostel_month_closed(p_hostel_id, date_trunc('month', p_date)::date) THEN
    RAISE EXCEPTION 'This month is closed and cannot be modified.';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION enforce_closed_month_fee_records()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_closed boolean;
BEGIN
  IF allow_closed_month_override() THEN
    IF TG_OP = 'DELETE' THEN
      RETURN OLD;
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF is_hostel_month_closed(OLD.hostel_id, OLD.billing_month) THEN
      RAISE EXCEPTION 'Cannot delete fee records for a closed month.';
    END IF;
    RETURN OLD;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF is_hostel_month_closed(NEW.hostel_id, NEW.billing_month) THEN
      RAISE EXCEPTION 'Cannot add fee records for a closed month.';
    END IF;
    RETURN NEW;
  END IF;

  v_closed := is_hostel_month_closed(OLD.hostel_id, OLD.billing_month);
  IF NOT v_closed THEN
    RETURN NEW;
  END IF;

  IF NEW.billing_month IS DISTINCT FROM OLD.billing_month
     OR NEW.amount IS DISTINCT FROM OLD.amount
     OR NEW.fee_type IS DISTINCT FROM OLD.fee_type
     OR NEW.student_id IS DISTINCT FROM OLD.student_id
     OR NEW.hostel_id IS DISTINCT FROM OLD.hostel_id
     OR NEW.invoice_code IS DISTINCT FROM OLD.invoice_code THEN
    RAISE EXCEPTION 'Closed month fee records can only be updated for payment collection (status, dates, method, notes).';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION delete_student_anytime(p_student_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_hostel uuid;
BEGIN
  SELECT hostel_id INTO v_hostel
  FROM students
  WHERE id = p_student_id;

  IF v_hostel IS NULL THEN
    RAISE EXCEPTION 'Student not found.';
  END IF;

  IF NOT has_hostel_access(v_hostel) THEN
    RAISE EXCEPTION 'Access denied';
  END IF;

  PERFORM set_config('app.bypass_closed_month', 'true', true);
  DELETE FROM students WHERE id = p_student_id;
END;
$$;

GRANT EXECUTE ON FUNCTION delete_student_anytime(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION allow_closed_month_override() TO authenticated;
