# Python: writes the trial edit and the two compile commands (JSON input)
import json,os
S=os.getcwd(); W="/home/cubrid/dev/cubrid-worktree/cbrd-29394"
p=S+"/src9543/src/parser/"
s=open(p+"semantic_check.c").read()
o="	(void) parser_walk_tree (parser, node->info.query.q.select.list, pt_find_op_type_pre, arg, NULL, NULL);\n\n	if (arg[1])		/* an assignment was found */"
assert s.count(o)==1
n=o.replace("NULL, NULL);\n","NULL, NULL);\n	(void) parser_walk_tree (parser, node->info.query.order_by, pt_find_op_type_pre, arg, NULL, NULL);\n",1)
open(p+"sc_fix.c","w").write(s.replace(o,n)); open(p+"sc_ctl.c","w").write(s)
for e in json.load(open(W+"/build_preset_release/compile_commands.json")):
  if e["file"].endswith("parser/semantic_check.c") and "-DSA_MODE" in e["command"]:
    c=e["command"]; c=c[:c.rindex(" -o ")] if " -o " in c else c
    c=c.replace(W+"/src",S+"/src9543/src")
    with open("cc.sh","w") as f:
      f.write("cd "+W+"/build_preset_release\n")
      for k in("fix","ctl"): f.write(f"{c} -o {S}/fix/{k}.o -c {p}sc_{k}.c && {c.split()[0]} -shared -o {S}/fix/{k}.so {S}/fix/{k}.o &\n")
      f.write("wait\n")
    break
