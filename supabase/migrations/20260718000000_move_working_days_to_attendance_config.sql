-- Move working_days from firms to attendance_configuration
ALTER TABLE attendance_configuration
  ADD COLUMN IF NOT EXISTS working_days JSONB NOT NULL DEFAULT '[
    {"selected":true,"day_name":"monday","from":"10:00","to":"18:00"},
    {"selected":true,"day_name":"tuesday","from":"10:00","to":"18:00"},
    {"selected":true,"day_name":"wednesday","from":"10:00","to":"18:00"},
    {"selected":true,"day_name":"thursday","from":"10:00","to":"18:00"},
    {"selected":true,"day_name":"friday","from":"10:00","to":"18:00"},
    {"selected":true,"day_name":"saturday","from":"10:00","to":"18:00"},
    {"selected":false,"day_name":"sunday","from":"10:00","to":"18:00"}
  ]'::jsonb;

ALTER TABLE firms DROP COLUMN IF EXISTS working_days;
