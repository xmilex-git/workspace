prepare q from 'select count(*) from t where k = 1000 and i > index_cardinality (''u'', ''u_i'', ?) using index none';
execute q using 0;
deallocate prepare q;
