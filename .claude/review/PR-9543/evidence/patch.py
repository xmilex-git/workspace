# Python: writes the two trial edits as copies of the files
s=open("fix/sc.orig.c").read()
a=s.index("      /* check for session variable assignments */\n      {\n\tint arg[2];"); b=s.index("      node = pt_semantic_type (parser, node, info);",a)
blk=s[a:b]; s=s[:a]+s[b:]
o="      /* check the order by */\n      if (pt_check_order_by (parser, node) != NO_ERROR)"
assert s.count(o)==1; s=s.replace(o,blk+o); open("fix/semantic_check.c","w").write(s)
p=open("fix/ps.orig.c").read()
o="""	      else if (select_stack->next == NULL)
		{
		  info->base_count++;
		}
"""
assert p.count(o)==1
p=p.replace(o,"""	      else if (select_stack->next == NULL)
		{
		  info->base_count++;
		  if (tree->info.function.all_or_distinct == PT_ALL && tree->info.function.function_type != PT_MIN
		      && tree->info.function.function_type != PT_MAX)
		    {
		      info->disable_loose_scan = true;
		    }
		}
"""); open("fix/parser_support.c","w").write(p)
