set trace on;
prepare q from 'select /*+ no_parallel */ count(*) from big where k < 9 and n > ? * (1.0 / 3)';
execute q using 150; show trace; execute q using 150; show trace;
prepare q from 'select /*+ no_parallel */ count(*) from big where k < 9 and n > ? - 1.0 / 3';
execute q using 50; show trace;
prepare q from 'select /*+ no_parallel */ count(*) from big where k < 9 and n > ? / 3.0';
execute q using 150; show trace;
prepare q from 'select /*+ no_parallel */ count(*) from big where k < 9 and n > ? * 1.5';
execute q using 50; show trace;
