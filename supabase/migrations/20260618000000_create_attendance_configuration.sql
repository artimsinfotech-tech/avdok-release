CREATE TABLE IF NOT EXISTS attendance_configuration (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ,
  row_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  firm_id UUID REFERENCES firms(id),
  self_service_attendance BOOLEAN NOT NULL DEFAULT FALSE,
  set_checkin_time BOOLEAN NOT NULL DEFAULT FALSE,
  checkin_time TIME,
  set_checkout_time BOOLEAN NOT NULL DEFAULT FALSE,
  checkout_time TIME,
  need_location BOOLEAN NOT NULL DEFAULT FALSE,
  firm_location_lat_lon JSONB,
  max_distance_allowed INTEGER DEFAULT 100,
  use_qr BOOLEAN NOT NULL DEFAULT FALSE,
  otp_attendance BOOLEAN NOT NULL DEFAULT FALSE,
  otp_recepent_type TEXT,
  custom_users_for_otp UUID[],
  otp_validity_duration INTEGER DEFAULT 5,
  field_attendance BOOLEAN NOT NULL DEFAULT FALSE,
  eligable_user_for_field UUID[]
);

ALTER TABLE attendance_configuration ENABLE ROW LEVEL SECURITY;

CREATE POLICY "All"
  ON attendance_configuration FOR ALL
  USING (true);
