-- Make everyone who already signed up with an invite a friend of the person who invited them.
-- New sign-ups do this automatically. Run this ONCE: running it again would bring back
-- any of these friendships that somebody has since removed.
-- A friendship is stored once, with the smaller id first, and works in both directions.
INSERT OR IGNORE INTO friendships(user_a, user_b, created_at)
SELECT MIN(i.created_by, i.used_by), MAX(i.created_by, i.used_by), COALESCE(i.used_at, i.created_at)
FROM invites i
JOIN users inviter ON inviter.id = i.created_by -- skips deleted accounts
JOIN users invited ON invited.id = i.used_by
WHERE i.created_by <> i.used_by;
