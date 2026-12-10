-- Rapid Fire: a new kind of assessment. Its own migration because a new enum value cannot be used in the same transaction.
alter type cbt.assessment_type add value if not exists 'rapid_fire';
