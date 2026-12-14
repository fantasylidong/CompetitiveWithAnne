-- Add per-admin multi-priority survivor character preferences.
-- SURVIVOR_PREF stores comma-separated character indices (0..7) in priority order, e.g. "5,1,0"; empty disables auto-switch.
-- SURVIVOR_PREF_FORCE controls displacing non-admins or strictly lower-immunity admins (1 = enabled, 0 = empty/bot only).
-- Idempotent: each column is added only when missing.

SET @db := DATABASE();

SET @sql := (
  SELECT IF(
    COUNT(*) = 0,
    'ALTER TABLE `RPG` ADD COLUMN `SURVIVOR_PREF` varchar(32) NOT NULL DEFAULT '''' AFTER `ANNE_GUIDE_PROMPT`',
    'SELECT 1'
  )
  FROM information_schema.COLUMNS
  WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'RPG' AND COLUMN_NAME = 'SURVIVOR_PREF'
);
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;

SET @sql := (
  SELECT IF(
    COUNT(*) = 0,
    'ALTER TABLE `RPG` ADD COLUMN `SURVIVOR_PREF_FORCE` tinyint(4) NOT NULL DEFAULT 1 AFTER `SURVIVOR_PREF`',
    'SELECT 1'
  )
  FROM information_schema.COLUMNS
  WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'RPG' AND COLUMN_NAME = 'SURVIVOR_PREF_FORCE'
);
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;
