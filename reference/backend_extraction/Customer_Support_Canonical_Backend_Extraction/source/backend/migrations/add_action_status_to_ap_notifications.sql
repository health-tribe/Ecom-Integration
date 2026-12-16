-- Add action_status column to ap_notifications
-- Tracks accept/reject state for actionable notifications (challenges, invites, requests)
-- Values: NULL (non-actionable), 'PENDING', 'ACCEPTED', 'DECLINED'

ALTER TABLE ap_notifications
ADD COLUMN IF NOT EXISTS action_status TEXT DEFAULT NULL;

-- Set existing challenge/invite/request notifications to PENDING if not yet actioned
UPDATE ap_notifications
SET action_status = 'PENDING'
WHERE notification_type IN ('CHALLENGE_INVITE', 'ACTIVITY_INVITE', 'FRIEND_REQUEST')
  AND action_status IS NULL;
