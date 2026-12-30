-- Statement and due dates for credit cards (Plaid Liabilities, billed monthly per bank once used).
-- card_details: '' (no credit card seen) | 'available' (could be turned on) | 'on' | 'unsupported'.
ALTER TABLE plaid_items ADD COLUMN card_details TEXT NOT NULL DEFAULT '';
ALTER TABLE plaid_items ADD COLUMN card_details_at INTEGER; -- last time the dates were asked for
