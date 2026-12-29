# Blast radius: environments in which chaos experiments are permitted (claude/chaos-engineering.md).
# The scripts refuse all others, and AWS gives the right "chaos" only here. Add a production
# account before its launch (and Apply the stack organization); remove it when customers arrive.
chaos_accounts = ["development", "testing"]
