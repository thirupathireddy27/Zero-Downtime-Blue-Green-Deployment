-- Expand phase: Add phone_number and profile_picture_url as NULL-able columns to the users table.
ALTER TABLE users ADD COLUMN IF NOT EXISTS phone_number VARCHAR(50) DEFAULT NULL;
ALTER TABLE users ADD COLUMN IF NOT EXISTS profile_picture_url VARCHAR(255) DEFAULT NULL;
