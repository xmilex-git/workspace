SET SYSTEM PARAMETERS 'plan_cache_bind_sensitivity=yes';
PREPARE s FROM 'SELECT COUNT(*) FROM u WHERE k = ? AND pad LIKE ''%x%''';
EXECUTE s USING 4000;
