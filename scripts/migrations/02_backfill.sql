-- Backfill phase: Populate any NULL values in the new columns with a default value.
UPDATE users SET phone_number = '000-000-0000' WHERE phone_number IS NULL;
UPDATE users SET profile_picture_url = 'https://example.com/default-avatar.png' WHERE profile_picture_url IS NULL;
