SET LOCAL lock_timeout = '5s';
-- A closed sheet's record_count is its records with rev >= 1 (SDD 10.3.8). Corrections made after closing, and every mark on a manual
-- sheet, were not counted before; since then they only add to what is there. This counts once from the records. Changes nothing any
-- release relies on, and touches only the sheets that are wrong.
UPDATE attendance_sessions s SET record_count = r.n
  FROM (SELECT x.id, COUNT(ar.user_id) AS n
          FROM attendance_sessions x LEFT JOIN attendance_records ar ON ar.attendance_id = x.id AND ar.rev >= 1
         WHERE x.status = 'closed' GROUP BY x.id) r
 WHERE r.id = s.id AND s.status = 'closed' AND s.record_count IS DISTINCT FROM r.n;
