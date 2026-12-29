# Environments in which critical situations may be caused on purpose: emulators/, claude/emulators.md.
# The scripts refuse all others, and AWS gives the right "emulation" only here. Add a production
# account before its launch (and Apply the stack organization); remove it when customers arrive.
emulation_accounts = ["development", "testing"]
