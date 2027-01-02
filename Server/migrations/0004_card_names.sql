-- What the person calls a credit card for short, and which card they said it is. NULL: never set.
ALTER TABLE accounts ADD COLUMN short_name TEXT;
ALTER TABLE accounts ADD COLUMN card_key TEXT;
