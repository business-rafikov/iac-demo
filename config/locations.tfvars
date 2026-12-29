# From which locations customers are served. Written by scripts/locations.py: claude/locations.md.
# open: production cells to which visitors are sent. A cell is built before it is opened.
# still_served_by: countries whose customers have not moved to their own cell yet.
locations = {
  open            = ["eu", "us", "au"]
  still_served_by = {}
}
