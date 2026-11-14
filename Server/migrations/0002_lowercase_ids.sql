-- Budgy's own IDs are UUIDs, which the app wrote in uppercase and the server generated in lowercase.
-- Store them all in lowercase so the same row always has the same ID. (Plaid's IDs are
-- case-sensitive and are left as they are.)

UPDATE categories SET id = lower(id);
UPDATE accounts SET id = lower(id);
UPDATE recurring_items SET id = lower(id), destination_account_id = lower(destination_account_id), category_id = lower(category_id);
UPDATE goals SET id = lower(id);
UPDATE pay_schedules SET id = lower(id), last_savings_transfer_paycheck_id = lower(last_savings_transfer_paycheck_id);
UPDATE merchant_rules SET category_id = lower(category_id);
UPDATE balance_snapshots SET id = lower(id), account_id = lower(account_id);
UPDATE transactions SET id = lower(id), account_id = lower(account_id), category_id = lower(category_id),
  recurring_item_id = lower(recurring_item_id);
