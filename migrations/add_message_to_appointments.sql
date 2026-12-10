-- Optional message shown in the appointment confirmation / rescheduled emails.
ALTER TABLE appointments ADD COLUMN IF NOT EXISTS message TEXT;
