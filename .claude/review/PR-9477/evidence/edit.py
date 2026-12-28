# Python: one exact multi-line replacement with a uniqueness check
p='/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9477/fix/fix.c'
s=open(p,encoding='utf-8').read()
old='''  for (i = 0; i < classrepr->n_indexes && classrepr->indexes[i].type != BTREE_FOREIGN_KEY; i++)
    {
      ;
    }
  num_found = classrepr->n_indexes - i;
  heap_classrepr_free_and_init (classrepr, &classrepr_cacheindex);
  if (num_found == 0)
'''
new='''  bool has_fk = false, key_assigned = false;
  for (i = 0; i < classrepr->n_indexes; i++)
    {
      index = &classrepr->indexes[i];
      has_fk = has_fk || index->type == BTREE_FOREIGN_KEY;
      if (index->type == BTREE_FOREIGN_KEY || index->type == BTREE_PRIMARY_KEY)
	{
	  key_assigned = key_assigned || locator_index_has_attr (index, att_id, n_att_id);
	}
    }
  heap_classrepr_free_and_init (classrepr, &classrepr_cacheindex);
  if (!has_fk || !key_assigned)
'''
assert s.count(old)==1
open(p,'w',encoding='utf-8').write(s.replace(old,new))
