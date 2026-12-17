-- NULL keeps the default (no automatic switch) for players with a starting weapon.
-- Without a starting weapon, the server's clientprefs setting still applies.
SET @sql := (
  SELECT IF(
    COUNT(*) = 0,
    'ALTER TABLE `RPG` ADD COLUMN `PICKUP_SECONDARY` tinyint(4) DEFAULT NULL AFTER `MELEE_DATA`',
    'SELECT 1'
  )
  FROM information_schema.COLUMNS
  WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'RPG' AND COLUMN_NAME = 'PICKUP_SECONDARY'
);
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;
